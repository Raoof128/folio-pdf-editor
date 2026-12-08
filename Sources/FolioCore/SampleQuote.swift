import Foundation

/// The source of the bundled quotation. Changes always produce a new value.
public struct SampleQuote: Equatable, Sendable {
    public static let title = "Harbour House quotation"
    public static let number = "Q-0264"
    /// The editable row of the generated first page, in PDF points.
    public static var editableRowBounds: CGRect { QuoteRenderer.editableRowBounds }
    public static let standard = SampleQuote(
        itemDescription: "Design development",
        amountCents: 185_000
    )

    public let itemDescription: String
    public let amountCents: Int

    static let consultationCents = 35_000
    static let drawingsCents = 90_000
    public var subtotalCents: Int { Self.consultationCents + amountCents + Self.drawingsCents }
    /// Australian GST on the whole quotation, rounded to the nearest cent, half up.
    public var taxCents: Int { (subtotalCents + 5) / 10 }
    public var totalCents: Int { subtotalCents + taxCents }
    public var amountText: String { Self.decimalString(amountCents) }

    private init(itemDescription: String, amountCents: Int) {
        self.itemDescription = itemDescription
        self.amountCents = amountCents
    }

    public func correcting(description: String, amount: String) throws -> SampleQuote {
        // Bound bytes before normalization, grapheme counting or font measurement.
        guard description.utf8.prefix(257).count <= 256,
              description.unicodeScalars.allSatisfy({ scalar in
                  !CharacterSet.controlCharacters.contains(scalar)
                      && !CharacterSet.illegalCharacters.contains(scalar)
                      && !CharacterSet.newlines.contains(scalar)
              }) else { throw SampleQuoteError.description }

        let cleaned = description.trimmingCharacters(in: .whitespaces)
            .precomposedStringWithCanonicalMapping
        guard !cleaned.isEmpty, cleaned.count <= 48,
              QuoteRenderer.descriptionFits(cleaned) else { throw SampleQuoteError.description }

        guard amount.utf8.prefix(25).count <= 24 else { throw SampleQuoteError.amount }
        let input = amount.trimmingCharacters(in: .whitespaces)
        let parts = input.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), (1...5).contains(parts[0].count),
              parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }),
              let dollars = Int(parts[0]) else { throw SampleQuoteError.amount }
        var fraction = 0
        if parts.count == 2 {
            guard parts[1].count <= 2, let digits = Int(parts[1]) else {
                throw SampleQuoteError.amount
            }
            fraction = parts[1].count == 1 ? digits * 10 : digits
        }
        return SampleQuote(itemDescription: cleaned, amountCents: dollars * 100 + fraction)
    }

    public func pdfData() throws -> Data {
        try QuoteRenderer.render(self)
    }

    public static func currency(_ cents: Int) -> String {
        let magnitude = cents.magnitude
        let dollars = String(magnitude / 100)
        var grouped = ""
        for (index, digit) in dollars.enumerated() {
            if index > 0, (dollars.count - index).isMultiple(of: 3) { grouped += "," }
            grouped.append(digit)
        }
        let fraction = magnitude % 100
        return "\(cents < 0 ? "-" : "")$\(grouped).\(fraction < 10 ? "0" : "")\(fraction)"
    }

    private static func decimalString(_ cents: Int) -> String {
        let fraction = cents % 100
        return "\(cents / 100).\(fraction < 10 ? "0" : "")\(fraction)"
    }
}

public enum SampleQuoteError: LocalizedError {
    case description
    case amount
    case rendering

    public var errorDescription: String? {
        switch self {
        case .description:
            "Use a single line of up to 48 characters that fits the quotation."
        case .amount:
            "Enter an amount from 0 to 99999.99, using digits and up to two decimal places."
        case .rendering:
            "The sample quotation could not be rendered. Try opening the sample again."
        }
    }
}
