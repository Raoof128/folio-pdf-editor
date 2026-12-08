import CoreGraphics
import CoreText
import Foundation

/// Vector artwork and live text for the app-authored sample. The renderer never
/// receives an imported document or a destination URL.
enum QuoteRenderer {
    private static let size = CGSize(width: 595, height: 842)
    private static let left: CGFloat = 48
    private static let right: CGFloat = 547
    private static let descriptionSize: CGFloat = 14
    private static let descriptionWidth: CGFloat = 322
    private static let tableTop: CGFloat = 379
    private static let rowHeight: CGFloat = 44

    /// Bounds in the first page's bottom-left PDF coordinate space.
    static var editableRowBounds: CGRect {
        CGRect(x: left, y: size.height - tableTop - 2 * rowHeight,
               width: right - left, height: rowHeight)
    }

    private enum Ink {
        case text, secondary, green, line, light, white

        var color: CGColor {
            switch self {
            case .text: CGColor(srgbRed: 0.11, green: 0.16, blue: 0.15, alpha: 1)
            case .secondary: CGColor(srgbRed: 0.32, green: 0.37, blue: 0.36, alpha: 1)
            case .green: CGColor(srgbRed: 0.08, green: 0.35, blue: 0.31, alpha: 1)
            case .line: CGColor(srgbRed: 0.78, green: 0.82, blue: 0.80, alpha: 1)
            case .light: CGColor(srgbRed: 0.92, green: 0.95, blue: 0.93, alpha: 1)
            case .white: CGColor(gray: 1, alpha: 1)
            }
        }
    }

    private enum Face: String {
        case title = "Baskerville"
        case italic = "Baskerville-Italic"
        case body = "HelveticaNeue"
        case medium = "HelveticaNeue-Medium"
    }

    private static func line(
        _ string: String, size: CGFloat, face: Face = .body, ink: Ink = .text,
        tracking: CGFloat = 0
    ) -> CTLine {
        let attributes: [NSAttributedString.Key: Any] = [
            .init(kCTFontAttributeName as String): CTFontCreateWithName(face.rawValue as CFString, size, nil),
            .init(kCTForegroundColorAttributeName as String): ink.color,
            .init(kCTKernAttributeName as String): tracking,
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
    }

    static func descriptionFits(_ string: String) -> Bool {
        CTLineGetTypographicBounds(line(string, size: descriptionSize), nil, nil, nil) <= descriptionWidth
    }

    static func render(_ quote: SampleQuote) throws -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        let metadata = [
            kCGPDFContextTitle as String: SampleQuote.title,
            kCGPDFContextAuthor as String: "Fieldwork Studio (Folio sample)",
            kCGPDFContextCreator as String: "Folio",
        ] as CFDictionary
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, metadata) else {
            throw SampleQuoteError.rendering
        }
        let sheet = Sheet(context: context)
        for (index, section) in ["Quotation", "Scope of work", "Terms"].enumerated() {
            context.beginPDFPage(nil)
            sheet.header()
            switch index {
            case 0: sheet.quotation(quote)
            case 1: sheet.scope()
            default: sheet.terms()
            }
            sheet.footer(section: section, page: index + 1)
            context.endPDFPage()
        }
        context.closePDF()
        guard data.length > 0 else { throw SampleQuoteError.rendering }
        return data as Data
    }

    private struct Sheet {
        let context: CGContext

        // Layout uses top-down baseline coordinates. Keep the PDF text matrix
        // upright so selection and copying work in other viewers.
        func text(
            _ string: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat = 13,
            face: Face = .body, ink: Ink = .text, tracking: CGFloat = 0, trailing: Bool = false
        ) {
            let line = QuoteRenderer.line(string, size: size, face: face, ink: ink, tracking: tracking)
            let width = trailing ? CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) : 0
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: x - width, y: QuoteRenderer.size.height - y)
            CTLineDraw(line, context)
        }

        func label(_ string: String, _ x: CGFloat, _ y: CGFloat, trailing: Bool = false) {
            text(string, x, y, 9, face: .medium, ink: .green, tracking: 0.4, trailing: trailing)
        }

        func stroke(_ from: CGPoint, _ to: CGPoint, ink: Ink = .line, width: CGFloat = 0.7) {
            context.setStrokeColor(ink.color)
            context.setLineWidth(width)
            context.move(to: CGPoint(x: from.x, y: QuoteRenderer.size.height - from.y))
            context.addLine(to: CGPoint(x: to.x, y: QuoteRenderer.size.height - to.y))
            context.strokePath()
        }

        func rule(_ y: CGFloat, from: CGFloat = left, to: CGFloat = right) {
            stroke(CGPoint(x: from, y: y), CGPoint(x: to, y: y))
        }

        func fill(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ ink: Ink) {
            context.setFillColor(ink.color)
            context.fill(CGRect(x: x, y: QuoteRenderer.size.height - y - height, width: width, height: height))
        }

        func header() {
            fill(0, 0, QuoteRenderer.size.width, QuoteRenderer.size.height, .white)
            // The studio mark is three folded sheets drawn with two strokes each.
            for index in 0..<3 {
                let y = CGFloat(54 + index * 5)
                stroke(.init(x: left, y: y), .init(x: left + 9, y: y - 5), ink: .green, width: 1.8)
                stroke(.init(x: left + 9, y: y - 5), .init(x: left + 18, y: y), ink: .green, width: 1.8)
            }
            text("Fieldwork Studio", left + 28, 63, 17, face: .medium)
            text(SampleQuote.number, right, 61, 11, face: .medium, ink: .secondary, tracking: 1, trailing: true)
            rule(84)
        }

        func heading(_ title: String, subtitle: String) {
            text(title, left - 2, 163, 49, face: .title)
            text(subtitle, left, 194, 15, ink: .secondary)
        }

        func quotation(_ quote: SampleQuote) {
            heading("Design quotation", subtitle: "Harbour House  /  Interior study")
            label("PREPARED FOR", left, 257)
            text("Harbour House", left, 282, 16, face: .medium)
            text("Residential project team", left, 302, 12, ink: .secondary)
            label("ISSUED", 342, 257)
            text("08 December 2026", 342, 282, 15)
            text("Valid until 07 January 2027", 342, 302, 12, ink: .secondary)

            label("SERVICE", left, 365)
            label("AMOUNT  /  AUD", right, 365, trailing: true)
            rule(tableTop)
            let rows = [
                ("Site consultation", SampleQuote.consultationCents),
                (quote.itemDescription, quote.amountCents),
                ("Drawing package", SampleQuote.drawingsCents),
            ]
            for (index, item) in rows.enumerated() {
                let bottom = tableTop + CGFloat(index + 1) * rowHeight
                let baseline = bottom - 14
                text(item.0, left, baseline, descriptionSize)
                text(SampleQuote.currency(item.1), right, baseline, 14, trailing: true)
                rule(bottom)
            }
            text("Subtotal", 320, 552, 12, ink: .secondary)
            text(SampleQuote.currency(quote.subtotalCents), right, 552, 13, trailing: true)
            text("GST (10%)", 320, 578, 12, ink: .secondary)
            text(SampleQuote.currency(quote.taxCents), right, 578, 13, trailing: true)
            fill(left, 602, right - left, 66, .light)
            text("Quotation total", left + 17, 641, 17, face: .medium, ink: .green)
            text(SampleQuote.currency(quote.totalCents), right - 17, 645, 28, face: .title, ink: .green, trailing: true)
            text("Scope of work and terms follow on pages 2–3.", left, 711, 13, face: .italic, ink: .secondary)
        }

        func paragraph(_ lines: [String], y: CGFloat) {
            for (index, value) in lines.enumerated() {
                text(value, left, y + CGFloat(index * 20), 13, ink: .secondary)
            }
        }

        func section(_ title: String, lines: [String], y: CGFloat) {
            rule(y)
            text(title, left, y + 35, 25, face: .title)
            paragraph(lines, y: y + 64)
        }

        func scope() {
            heading("Scope of work", subtitle: "Harbour House  /  Deliverables")
            section("Site consultation", lines: [
                "A site visit to document existing conditions, measure the principal",
                "rooms and agree a brief with the residential project team.",
            ], y: 242)
            section("Design study", lines: [
                "A coordinated interior proposal with a room layout, material palette",
                "and one consolidated round of client feedback.",
            ], y: 377)
            section("Drawing package", lines: [
                "A PDF set of the agreed layout, key interior elevations and a finish",
                "schedule for the client’s review.",
            ], y: 512)
        }

        func terms() {
            heading("Project terms", subtitle: "Harbour House  /  Commercial details")
            section("Validity and acceptance", lines: [
                "This quotation is valid for 30 days from issue. Written acceptance",
                "confirms the services and fees listed on the first page.",
            ], y: 242)
            section("Payment schedule", lines: [
                "The engagement is invoiced in two equal instalments. The first is",
                "due at commencement and the balance on delivery of the final set.",
            ], y: 377)
            section("Additional work", lines: [
                "Changes beyond the agreed scope require a separate quotation",
                "and written approval before work begins.",
            ], y: 512)
            text("Fieldwork Studio", left, 704, 21, face: .italic, ink: .green)
        }

        func footer(section: String, page: Int) {
            rule(775)
            text("Harbour House  /  " + section, left, 800, 10, ink: .secondary)
            text("\(page)  /  3", right, 800, 10, face: .medium, ink: .secondary, trailing: true)
        }
    }
}
