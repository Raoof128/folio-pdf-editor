import CoreGraphics
import Foundation
import PDFKit
import XCTest
@testable import FolioCore

final class RecognitionTests: XCTestCase {
    func testReviewAndExportUseTheSameUTF8Limit() throws {
        let atLimit = String(repeating: "é", count: 24_000)
        try PageRecognition.validateTextCopy(atLimit)
        for input in [atLimit + "a", " \t\n"] {
            XCTAssertThrowsError(try PageRecognition.validateTextCopy(input))
            XCTAssertThrowsError(try PageRecognition.textCopy(input))
        }
    }

    func testScannedFixtureHasReviewedTextInFreshSelectableCopy() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Trial/Fixtures/raster-01.pdf"))
        XCTAssertTrue(PDFDocument(data: data)?.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let text = try PageRecognition.recognize(bytes: data, page: 0)
        XCTAssertTrue(text.localizedCaseInsensitiveContains("work"))
        let result = try PageRecognition.textCopy(text + "\nReviewed 470.00")
        let doc = try XCTUnwrap(PDFDocument(data: result))
        XCTAssertTrue(doc.string?.contains("Reviewed 470.00") == true)
        XCTAssertNotEqual(data, result)
    }
}
