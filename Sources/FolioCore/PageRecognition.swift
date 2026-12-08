import CoreGraphics
import CoreText
import Foundation
import Vision

public enum RecognitionError: LocalizedError {
    case page, empty, limit

    public var errorDescription: String? {
        switch self {
        case .page: return "This page could not be prepared for text recognition."
        case .empty: return "No printed text was recognized on this page."
        case .limit: return "A text copy can contain up to 48,000 bytes of reviewed text."
        }
    }
}

public enum PageRecognition {
    /// Render a bounded image using the page's displayed crop and rotation, entirely in memory.
    public static func recognize(bytes: Data, page index: Int) throws -> String {
        guard index >= 0, let provider = CGDataProvider(data: bytes as CFData),
              let pdf = CGPDFDocument(provider), index < pdf.numberOfPages,
              let page = pdf.page(at: index + 1) else { throw RecognitionError.page }
        let crop = page.getBoxRect(.cropBox)
        let sideways = page.rotationAngle % 180 != 0
        let size = sideways ? CGSize(width: crop.height, height: crop.width) : crop.size
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
            throw RecognitionError.page
        }
        let scale = min(3, 2400 / max(size.width, size.height))
        let width = max(1, Int(ceil(size.width * scale)))
        let height = max(1, Int(ceil(size.height * scale)))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw RecognitionError.page
        }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(rect)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: rect, rotate: 0,
                                                      preserveAspectRatio: true))
        context.drawPDFPage(page)
        guard let image = context.makeImage() else { throw RecognitionError.page }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        let strings = request.results?.compactMap { $0.topCandidates(1).first?.string } ?? []
        let text = strings.joined(separator: "\n")
        guard !text.isEmpty else { throw RecognitionError.empty }
        guard text.utf8.count <= 48_000 else { throw RecognitionError.limit }
        return text
    }

    public static func validateTextCopy(_ text: String) throws {
        guard text.utf8.prefix(48_001).count <= 48_000 else { throw RecognitionError.limit }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw RecognitionError.empty }
    }

    /// Reflow reviewed words into a new PDF with real text. No background scan or hidden OCR layer.
    public static func textCopy(_ text: String) throws -> Data {
        try validateTextCopy(text)
        let content = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String):
                CTFontCreateWithName("Helvetica" as CFString, 13, nil)
        ])
        let framesetter = CTFramesetterCreateWithAttributedString(content)
        let path = CGPath(rect: CGRect(x: 46, y: 46, width: 503, height: 750), transform: nil)
        var media = CGRect(x: 0, y: 0, width: 595, height: 842)
        let output = NSMutableData()
        guard let writer = CGDataConsumer(data: output as CFMutableData),
              let context = CGContext(consumer: writer, mediaBox: &media, nil) else { throw RecognitionError.page }
        var index = 0
        while index < content.length {
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: index, length: 0), path, nil)
            let length = CTFrameGetVisibleStringRange(frame).length
            guard length > 0 else { throw RecognitionError.page }
            context.beginPDFPage(nil)
            context.textMatrix = .identity
            CTFrameDraw(frame, context)
            context.endPDFPage()
            index += length
        }
        context.closePDF()
        return output as Data
    }
}
