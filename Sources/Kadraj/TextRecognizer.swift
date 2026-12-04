import CoreGraphics
import Vision

/// Görüntüdeki yazıyı (Türkçe + İngilizce) ve QR/barkodları cihaz üzerinde, Vision ile tanır.
enum TextRecognizer {
    struct Result {
        var text: String
        var codes: [String]
    }

    static func recognize(_ image: CGImage) async -> Result {
        await Task.detached(priority: .userInitiated) {
            let textRequest = VNRecognizeTextRequest()
            textRequest.recognitionLevel = .accurate
            textRequest.usesLanguageCorrection = true
            let supported = (try? textRequest.supportedRecognitionLanguages()) ?? []
            // Uygulama dili + Türkçe + İngilizce (Vision'ın desteklediği kadarı)
            var wanted: [String] = []
            for code in [Localization.current.visionCode, "tr-TR", "en-US"] where supported.contains(code) && !wanted.contains(code) {
                wanted.append(code)
            }
            if !wanted.isEmpty { textRequest.recognitionLanguages = wanted }

            let codeRequest = VNDetectBarcodesRequest()

            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            try? handler.perform([textRequest, codeRequest])

            let observations = textRequest.results ?? []
            let text = orderedLines(observations).joined(separator: "\n")
            var codes: [String] = []
            for payload in (codeRequest.results ?? []).compactMap(\.payloadStringValue) where !codes.contains(payload) {
                codes.append(payload)
            }
            return Result(text: text, codes: codes)
        }.value
    }

    /// Satırları yukarıdan aşağıya, aynı satırdakileri soldan sağa sıralar.
    /// Vision koordinatlarında y aşağıdan yukarı artar.
    private static func orderedLines(_ observations: [VNRecognizedTextObservation]) -> [String] {
        let items = observations.compactMap { obs -> (CGRect, String)? in
            guard let s = obs.topCandidates(1).first?.string else { return nil }
            return (obs.boundingBox, s)
        }
        let sorted = items.sorted { a, b in
            let tolerance = min(a.0.height, b.0.height) * 0.5
            if abs(a.0.midY - b.0.midY) > tolerance { return a.0.midY > b.0.midY }
            return a.0.minX < b.0.minX
        }
        // Aynı satırdaki parçaları boşlukla birleştir.
        var lines: [(CGRect, String)] = []
        for item in sorted {
            if let last = lines.last, abs(last.0.midY - item.0.midY) < min(last.0.height, item.0.height) * 0.5 {
                lines[lines.count - 1] = (last.0.union(item.0), last.1 + " " + item.1)
            } else {
                lines.append(item)
            }
        }
        return lines.map(\.1)
    }
}
