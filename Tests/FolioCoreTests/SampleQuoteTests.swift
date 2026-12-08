import CoreGraphics
import Foundation
import PDFKit
import XCTest
@testable import FolioCore

final class SampleQuoteTests: XCTestCase {
    func testCorrectionProducesNewValueAndRoundsGSTToTheCent() throws {
        let original = SampleQuote.standard
        let changed = try original.correcting(description: "  Concept review  ", amount: "100.05")
        XCTAssertEqual(changed.itemDescription, "Concept review")
        XCTAssertEqual(changed.amountCents, 10_005)
        XCTAssertEqual(changed.subtotalCents, 135_005)
        XCTAssertEqual(changed.taxCents, 13_501)
        XCTAssertEqual(changed.totalCents, 148_506)
        XCTAssertEqual(changed.amountText, "100.05")
        XCTAssertEqual(original.amountText, "1850.00")
        XCTAssertEqual(SampleQuote.currency(original.totalCents), "$3,410.00")
    }

    func testAcceptsSupportedAmountBoundsAndFractionalPrecision() throws {
        for (input, cents) in [("0", 0), ("0.5", 50), ("99999.99", 9_999_999)] {
            let changed = try SampleQuote.standard.correcting(description: "Amended service", amount: input)
            XCTAssertEqual(changed.amountCents, cents)
        }
    }

    func testRejectsInvalidAmountsAndDescriptionsBeforeRendering() {
        let quote = SampleQuote.standard
        let amounts = ["-2", "", "12.234", "１２", "1e2", "$12", "12,5", "100000", "1..0", ".4", "1."]
        for amount in amounts {
            XCTAssertThrowsError(try quote.correcting(description: "Consultation", amount: amount), amount)
        }
        let descriptions = ["  ", "line\nbreak", "bidi\u{202E}mark", String(repeating: "a", count: 49),
                            String(repeating: "W", count: 48), String(repeating: "\u{0301}", count: 200)]
        for description in descriptions {
            XCTAssertThrowsError(try quote.correcting(description: description, amount: "0"))
        }
    }

    func testExportContainsThreeSelectablePagesAndReplacesEditedRow() throws {
        let quote = try SampleQuote.standard.correcting(description: "Concept refinement", amount: "1700.50")
        let data = try quote.pdfData()
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertEqual(pdf.pageCount, 3)
        let first = try XCTUnwrap(pdf.page(at: 0)?.string)
        XCTAssertTrue(first.contains("Concept refinement"))
        XCTAssertFalse(first.contains("Design development"))
        XCTAssertTrue(first.contains("$1,700.50"))
        XCTAssertTrue(first.contains("$3,245.55"))
        XCTAssertTrue(try XCTUnwrap(pdf.page(at: 1)?.string).contains("Scope of work"))
        XCTAssertTrue(try XCTUnwrap(pdf.page(at: 2)?.string).contains("Project terms"))
        let media = try XCTUnwrap(pdf.page(at: 0)).bounds(for: .mediaBox)
        XCTAssertEqual(media.size, CGSize(width: 595, height: 842))
    }
}
