import CoreGraphics
import Foundation
import Vision

/// Görüntüdeki hassas bilgileri (e-posta, telefon, kart numarası, IBAN, IP adresi) bulur.
///
/// Yazı cihaz üzerinde Vision ile okunur; eşleşen her parçanın görüntüdeki tam yeri döner.
/// Yanlış alarmı azaltmak için kart numarası Luhn, IBAN mod-97 ile doğrulanır.
enum SensitiveDetector {
    enum Kind: String {
        case email, phone, card, iban, ip
    }

    struct Match {
        var kind: Kind
        var text: String
        /// Görüntü pikseli, sol-üst başlangıçlı.
        var rect: CGRect
    }

    static func detect(in image: CGImage) async -> [Match] {
        await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false  // numaralar "düzeltilmesin"
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            try? handler.perform([request])

            let w = CGFloat(image.width), h = CGFloat(image.height)
            var matches: [Match] = []
            for observation in request.results ?? [] {
                guard let candidate = observation.topCandidates(1).first else { continue }
                for (kind, range) in find(in: candidate.string) {
                    guard let box = try? candidate.boundingBox(for: range)?.boundingBox else { continue }
                    // Vision: normalize, sol-alt başlangıçlı → piksel, sol-üst başlangıçlı; biraz pay
                    let rect = CGRect(x: box.minX * w, y: (1 - box.maxY) * h, width: box.width * w, height: box.height * h)
                        .insetBy(dx: -h * 0.002 - 2, dy: -h * 0.002 - 2)
                    matches.append(Match(kind: kind, text: String(candidate.string[range]), rect: rect.integral))
                }
            }
            return matches
        }.value
    }

    // MARK: Metin eşleştirme

    private static let patterns: [(Kind, NSRegularExpression)] = [
        (.iban, try! NSRegularExpression(pattern: #"\b[A-Z]{2}\d{2}(?:[ ]?[A-Z0-9]{4}){2,7}(?:[ ]?[A-Z0-9]{1,4})?\b"#)),
        (.email, try! NSRegularExpression(pattern: #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#)),
        (.card, try! NSRegularExpression(pattern: #"\b(?:\d[ \-]?){12,18}\d\b"#)),
        (.ip, try! NSRegularExpression(pattern: #"\b(?:\d{1,3}\.){3}\d{1,3}\b"#)),
        (.phone, try! NSRegularExpression(pattern: #"\+?\(?\d[\d ()\-.]{8,}\d"#)),
    ]

    /// Bir metindeki hassas parçalar. Öncelik sırasıyla aranır; çakışan sonraki eşleşmeler atlanır.
    static func find(in text: String) -> [(Kind, Range<String.Index>)] {
        var results: [(Kind, Range<String.Index>)] = []
        let ns = text as NSString
        for (kind, regex) in patterns {
            for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                guard let range = Range(m.range, in: text) else { continue }
                if results.contains(where: { $0.1.overlaps(range) }) { continue }
                let value = String(text[range])
                guard isValid(value, kind: kind) else { continue }
                results.append((kind, range))
            }
        }
        return results
    }

    private static func isValid(_ value: String, kind: Kind) -> Bool {
        let digits = value.filter(\.isNumber)
        switch kind {
        case .email: return true
        case .card: return (13...19).contains(digits.count) && luhn(digits)
        case .iban: return ibanValid(value)
        case .ip: return value.split(separator: ".").allSatisfy { (Int($0) ?? 999) <= 255 }
        case .phone: return (10...15).contains(digits.count)
        }
    }

    static func luhn(_ digits: String) -> Bool {
        var sum = 0
        for (i, ch) in digits.reversed().enumerated() {
            guard var d = ch.wholeNumberValue else { return false }
            if i % 2 == 1 { d *= 2; if d > 9 { d -= 9 } }
            sum += d
        }
        return sum % 10 == 0
    }

    /// ISO 13616 IBAN doğrulaması: ilk 4 karakter sona alınır, harfler sayıya çevrilir, mod 97 = 1.
    static func ibanValid(_ value: String) -> Bool {
        let s = value.replacingOccurrences(of: " ", with: "").uppercased()
        guard (15...34).contains(s.count) else { return false }
        let rearranged = s.dropFirst(4) + s.prefix(4)
        var remainder = 0
        for ch in rearranged {
            let chunk: String
            if let d = ch.wholeNumberValue { chunk = String(d) }
            else if let a = ch.asciiValue, (65...90).contains(a) { chunk = String(Int(a) - 55) }
            else { return false }
            for c in chunk { remainder = (remainder * 10 + c.wholeNumberValue!) % 97 }
        }
        return remainder == 1
    }
}
