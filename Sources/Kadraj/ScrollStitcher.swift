import CoreGraphics
import Foundation

/// Aşağı kaydırılan bir alanın ardışık karelerini tek uzun görüntüde birleştirir.
///
/// 1. İki kare arasında değişen sütunlar bulunur; en geniş değişen bant kayan içeriktir.
///    Sabit kenar çubukları ve dar kaydırma çubukları böylece dışarıda kalır.
/// 2. Bu bantta her satırın özeti (imza) çıkarılır ve önceki kareyle en iyi örtüşen
///    kayma miktarı aranır. Üstte/altta sabit kalan şeritler (başlık, mesaj kutusu)
///    karşılaştırmaya katılmaz.
/// 3. Yalnızca yeni görünen satırlar eklenir. Çıktı, içerik bandı ve onun iki yanındaki
///    düz renkli boşluklardan oluşur.
final class ScrollStitcher {
    enum Step {
        case first
        case unchanged
        case appended(Int)
        /// Örtüşme bulunamadı (çok hızlı kaydırma ya da sayfa değişti).
        case lost
    }

    private struct Frame {
        var image: CGImage
        var pixels: [UInt32]
    }

    private let ignoreRightColumns: Int
    private var width = 0
    private var height = 0
    private var previous: Frame?
    private var previousRows: [UInt64] = []
    private var previousFeatures: [[Float]] = []
    private var previousInformative: [Bool] = []
    private var last: CGImage?

    // Kilitlendikten sonra sabit kalan ayarlar
    private var locked = false
    private var matchColumns = 0..<0
    private var outputColumns = 0..<0
    private var header = 0
    private var footer = 0
    private var chunks: [CGImage] = []
    /// Son karşılaştırmada değişen sütunlar.
    private var changedColumns: [Bool] = []

    /// Birleştirilmiş görüntünün şu anki yüksekliği (piksel).
    private(set) var stitchedHeight = 0
    /// Tanı için son kararın kısa açıklaması.
    private(set) var lastNote = ""

    /// - Parameter ignoreRightColumns: Sağ kenarda yok sayılacak piksel sütunu (kaydırma çubuğu).
    init(ignoreRightColumns: Int) {
        self.ignoreRightColumns = ignoreRightColumns
    }

    func add(_ image: CGImage) -> Step {
        guard let pixels = Self.render(image) else { return .unchanged }
        let frame = Frame(image: image, pixels: pixels)

        guard let prev = previous else {
            previous = frame
            last = image
            width = image.width
            height = image.height
            stitchedHeight = height
            lastNote = "ilk kare"
            return .first
        }
        guard image.width == width, image.height == height else { return .unchanged }
        if pixels == prev.pixels {
            lastNote = "değişmedi"
            return .unchanged
        }

        var columns = matchColumns
        if !locked {
            guard let found = contentColumns(prev.pixels, pixels) else {
                previous = frame
                lastNote = "kayan içerik bandı yok"
                return .unchanged
            }
            columns = found
            (previousRows, previousInformative) = signature(prev.pixels, columns: columns)
            previousFeatures = features(prev.pixels, columns: columns)
        }
        let (rows, informative) = signature(pixels, columns: columns)
        let rowFeatures = features(pixels, columns: columns)

        var top = header, bottom = footer
        if !locked {
            top = 0
            while top < height / 3, previousRows[top] == rows[top] { top += 1 }
            bottom = 0
            while bottom < height / 3, previousRows[height - 1 - bottom] == rows[height - 1 - bottom] { bottom += 1 }
        }

        guard let shift = bestShift(previous: previousRows, current: rows, informative: informative,
                                    top: top, bottom: bottom)
                ?? tolerantShift(previous: previousFeatures, current: rowFeatures, top: top, bottom: bottom) else {
            lastNote = "örtüşme yok (sütun \(columns.lowerBound)-\(columns.upperBound), üst \(top), alt \(bottom))"
            return .lost
        }
        if shift == 0 {
            // İçerik yerinde değişti (animasyon, imleç üstü vurgusu…); yeni kareyi esas al.
            previous = frame
            if locked { (previousRows, previousInformative, previousFeatures) = (rows, informative, rowFeatures) }
            lastNote = "yerinde değişim"
            return .unchanged
        }

        if !locked {
            locked = true
            matchColumns = columns
            outputColumns = expandOutput(columns, in: prev.pixels, rows: top..<(height - bottom))
            header = top
            footer = bottom
            if let topPart = prev.image.cropping(to: CGRect(x: outputColumns.lowerBound, y: 0,
                                                            width: outputColumns.count, height: height - footer)) {
                chunks = [topPart]
                stitchedHeight = height
            }
        }
        let newRows = CGRect(x: outputColumns.lowerBound, y: height - footer - shift,
                             width: outputColumns.count, height: shift)
        if let piece = image.cropping(to: newRows) {
            chunks.append(piece)
        }
        previous = frame
        previousRows = rows
        previousInformative = informative
        previousFeatures = rowFeatures
        last = image
        stitchedHeight += shift
        lastNote = "+\(shift) px (\(lastMethod))"
        return .appended(shift)
    }

    // MARK: Sütunlar

    /// İki kare arasında değişen sütunlardan en geniş bitişik bandı bulur.
    /// Aralarındaki küçük boşluklar birleştirilir; dar bantlar (kaydırma çubuğu, imleç) atılır.
    private func contentColumns(_ a: [UInt32], _ b: [UInt32]) -> Range<Int>? {
        let usable = max(1, width - ignoreRightColumns)
        var changed = [Bool](repeating: false, count: width)
        a.withUnsafeBufferPointer { pa in
            b.withUnsafeBufferPointer { pb in
                for y in 0..<height {
                    let base = y * width
                    for x in 0..<usable where !changed[x] && pa[base + x] != pb[base + x] {
                        changed[x] = true
                    }
                }
            }
        }
        changedColumns = changed
        // Bitişik bantlar
        var runs: [Range<Int>] = []
        var x = 0
        while x < usable {
            if changed[x] {
                let start = x
                while x < usable, changed[x] { x += 1 }
                runs.append(start..<x)
            } else {
                x += 1
            }
        }
        // Küçük boşlukları birleştir (yazı satırları arasındaki sütun boşlukları)
        let mergeGap = max(16, width / 50)
        var merged: [Range<Int>] = []
        for r in runs {
            if let lastRun = merged.last, r.lowerBound - lastRun.upperBound <= mergeGap {
                merged[merged.count - 1] = lastRun.lowerBound..<r.upperBound
            } else {
                merged.append(r)
            }
        }
        guard let widest = merged.max(by: { $0.count < $1.count }), widest.count >= max(40, width / 10) else {
            return nil
        }
        return widest
    }

    /// Çıktı sütunları: içerik bandından dışa doğru, değişen ya da (kayan satırlarda) tek renk
    /// olan sütunlar eklenir. Sabit ve içi dolu sütunlarda (kenar çubuğu) durulur.
    private func expandOutput(_ range: Range<Int>, in pixels: [UInt32], rows: Range<Int>) -> Range<Int> {
        guard !rows.isEmpty else { return range }
        /// Sütun tek renkse o renk, değilse nil.
        func plainColor(_ x: Int) -> UInt32? {
            let v = pixels[rows.lowerBound * width + x]
            for y in rows where pixels[y * width + x] != v { return nil }
            return v
        }
        /// Bir yöne genişlet: değişen sütunlar her zaman alınır; tek renk sütunlar, renk
        /// değişene kadar (ör. içerik arka planından kenar çubuğu rengine geçişte) alınır.
        func expand(from start: Int, step: Int) -> Int {
            var x = start
            var marginColor: UInt32?
            while x + step >= 0, x + step < width {
                let next = x + step
                if next < changedColumns.count, changedColumns[next] {
                    marginColor = nil
                } else if let c = plainColor(next), marginColor == nil || marginColor == c {
                    marginColor = c
                } else {
                    break
                }
                x = next
            }
            return x
        }
        let lo = expand(from: range.lowerBound, step: -1)
        let hi = expand(from: range.upperBound - 1, step: 1) + 1
        return lo..<hi
    }

    // MARK: Satırlar

    /// Kaymayı bulan yöntem (tanı için).
    private var lastMethod = ""

    /// Satır oylaması: önceki karenin `y + d` satırı yeni karenin `y` satırına birebir eşitse
    /// `d` bir oy alır; en çok oyu alan kayma kazanır. Video, animasyon gibi değişen satırlar
    /// oy vermez, böylece sonucu bozmaz.
    private func bestShift(previous p: [UInt64], current c: [UInt64], informative: [Bool],
                           top: Int, bottom: Int) -> Int? {
        let scrollable = height - top - bottom
        let minOverlap = max(8, scrollable / 8)
        guard scrollable > minOverlap else { return nil }

        // Önceki karedeki her satır imzasının konumları
        var positions: [UInt64: [Int]] = [:]
        for y in top..<(height - bottom) { positions[p[y], default: []].append(y) }

        var votes = [Int](repeating: 0, count: scrollable - minOverlap + 1)
        var considered = 0
        for y in top..<(height - bottom) where informative[y] {
            guard let list = positions[c[y]] else { considered += 1; continue }
            considered += 1
            // Çok sık tekrarlanan satırlar (ör. tablo çizgileri) belirsizdir, oy vermesin.
            guard list.count <= 4 else { continue }
            for py in list {
                let d = py - y
                if d >= 0, d < votes.count, y < height - bottom - d { votes[d] += 1 }
            }
        }
        guard considered >= 6, let best = votes.indices.max(by: { votes[$0] < votes[$1] }) else { return nil }
        let bestVotes = votes[best]
        let runnerUp = votes.indices.filter { abs($0 - best) > 2 }.map { votes[$0] }.max() ?? 0
        let overlapRows = max(1, min(considered, height - bottom - best - top))
        guard bestVotes >= 12,
              Double(bestVotes) >= Double(overlapRows) * 0.25,
              Double(bestVotes) >= Double(runnerUp) * 1.3 + 2 else { return nil }
        lastMethod = "oylama \(bestVotes)/\(considered)"
        return best
    }

    /// Toleranslı eşleştirme: satırlar bulanıklaştırılmış gri tonlu özetlerle karşılaştırılır
    /// (küçük renk/kenar farkları, oynayan video karesi vb. tolerans içinde kalır).
    private func tolerantShift(previous p: [[Float]], current c: [[Float]], top: Int, bottom: Int) -> Int? {
        let scrollable = height - top - bottom
        let minOverlap = max(16, scrollable / 6)
        guard scrollable > minOverlap, !p.isEmpty, p.count == c.count else { return nil }
        let bins = c[0].count

        /// Satır farklarının alt %30'luk dilimi: alanın bir kısmı (ör. oynayan video) tamamen
        /// değişse bile, kalan satırlar eşleşiyorsa kayma bulunur.
        var diffs = [Float]()
        diffs.reserveCapacity(height / 2 + 1)
        func cost(_ d: Int) -> Float {
            diffs.removeAll(keepingCapacity: true)
            var y = top
            let end = height - bottom - d
            while y < end {
                let a = p[y + d], b = c[y]
                var rowDiff: Float = 0
                for i in 0..<bins { rowDiff += abs(a[i] - b[i]) }
                diffs.append(rowDiff / Float(bins))
                y += 2
            }
            guard diffs.count >= 8 else { return .infinity }
            diffs.sort()
            // Alt %30'un ortalaması
            let k = max(4, diffs.count * 3 / 10)
            var total: Float = 0
            for i in 0..<k { total += diffs[i] }
            return total / Float(k)
        }

        let maxShift = scrollable - minOverlap
        var costs = [Float](repeating: .infinity, count: maxShift + 1)
        for d in 0...maxShift { costs[d] = cost(d) }
        guard let best = costs.indices.min(by: { costs[$0] < costs[$1] }) else { return nil }
        let bestCost = costs[best]
        let sorted = costs.sorted()
        let median = sorted[sorted.count / 2]
        // Belirgin bir en iyi olmalı: hem mutlak olarak küçük hem de tipik farktan çok düşük.
        guard bestCost <= 10, bestCost < median * 0.5 || best == 0 && bestCost <= 2 else { return nil }
        lastMethod = String(format: "toleranslı fark %.1f (orta %.1f)", bestCost, median)
        return best
    }

    /// Verilen sütunlarda her satırın özeti ve satırın tek renk olup olmadığı.
    private func signature(_ pixels: [UInt32], columns: Range<Int>) -> ([UInt64], [Bool]) {
        var rows = [UInt64](repeating: 0, count: height)
        var informative = [Bool](repeating: false, count: height)
        pixels.withUnsafeBufferPointer { px in
            for y in 0..<height {
                let base = y * width
                var hash: UInt64 = 0xcbf2_9ce4_8422_2325
                let firstPixel = px[base + columns.lowerBound]
                var varied = false
                for x in columns {
                    let v = px[base + x]
                    if v != firstPixel { varied = true }
                    hash = (hash ^ UInt64(v)) &* 0x0000_0100_0000_01b3
                }
                rows[y] = hash
                informative[y] = varied
            }
        }
        return (rows, informative)
    }

    /// Her satırın, verilen sütunlarda 48 parçaya bölünmüş gri ton ortalamaları.
    private func features(_ pixels: [UInt32], columns: Range<Int>, bins: Int = 48) -> [[Float]] {
        let count = columns.count
        guard count >= bins else { return [] }
        var out = [[Float]](repeating: [Float](repeating: 0, count: bins), count: height)
        pixels.withUnsafeBufferPointer { px in
            for y in 0..<height {
                let base = y * width + columns.lowerBound
                var row = [Float](repeating: 0, count: bins)
                for b in 0..<bins {
                    let x0 = b * count / bins, x1 = (b + 1) * count / bins
                    var sum: Float = 0
                    var x = x0
                    while x < x1 {
                        let v = px[base + x]  // BGRA (little endian ARGB)
                        let r = Float((v >> 16) & 0xff), g = Float((v >> 8) & 0xff), bl = Float(v & 0xff)
                        sum += 0.299 * r + 0.587 * g + 0.114 * bl
                        x += 2
                    }
                    row[b] = sum / Float(max(1, (x1 - x0 + 1) / 2))
                }
                out[y] = row
            }
        }
        return out
    }

    /// Kareyi bilinen bir piksel düzenine çizer (bellekte 0. satır en üst satırdır).
    private static func render(_ image: CGImage) -> [UInt32]? {
        let w = image.width, h = image.height
        guard w > 0, h > 0 else { return nil }
        var data = [UInt32](repeating: 0, count: w * h)
        let ok = data.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(
                data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? data : nil
    }

    // MARK: Sonuç

    /// Tüm parçaları alt alta dizip tek görüntü üretir.
    func result() -> CGImage? {
        guard let first = previous?.image ?? last else { return nil }
        guard locked, let last else { return first }
        var pieces = chunks
        if footer > 0, let foot = last.cropping(to: CGRect(x: outputColumns.lowerBound, y: height - footer,
                                                          width: outputColumns.count, height: footer)) {
            pieces.append(foot)
        }
        let outWidth = outputColumns.count
        let total = pieces.reduce(0) { $0 + $1.height }
        guard let ctx = CGContext(
            data: nil, width: outWidth, height: total, bitsPerComponent: 8, bytesPerRow: 0,
            space: last.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return last }
        var offset = 0
        for piece in pieces {
            // CGContext sol-alt başlangıçlı: üstten aşağı dizmek için y'yi ters çevir.
            ctx.draw(piece, in: CGRect(x: 0, y: total - offset - piece.height, width: outWidth, height: piece.height))
            offset += piece.height
        }
        return ctx.makeImage()
    }
}
