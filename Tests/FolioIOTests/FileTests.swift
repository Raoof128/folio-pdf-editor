import Darwin
import Foundation
import XCTest
import FolioCore
@testable import FolioIO

final class FileTests: XCTestCase {
    func testNewExportReopensAndCollisionPreservesBytes() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("quote.pdf")
        let original = try SampleQuote.standard.pdfData()
        try PDFFile.exportNew(original, to: url)
        XCTAssertEqual(try PDFFile.open(url).pageCount, 3)
        let changed = try SampleQuote.standard.correcting(description: "Changed item", amount: "40.00").pdfData()
        XCTAssertThrowsError(try PDFFile.exportNew(changed, to: url))
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    func testCriticalFixtureImportMatchesIndependentPageCounts() throws {
        struct Baseline: Decodable {
            struct Result: Decodable { let fixture: String; let pages: Int }
            let results: [Result]
        }
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let trial = root.appendingPathComponent("Trial")
        let data = try Data(contentsOf: trial.appendingPathComponent("critical-baseline.json"))
        let cases = try JSONDecoder().decode(Baseline.self, from: data).results
        XCTAssertEqual(cases.count, 16)
        for item in cases {
            let url = trial.appendingPathComponent("Fixtures").appendingPathComponent(item.fixture + ".pdf")
            if item.fixture.hasPrefix("locked-") {
                XCTAssertThrowsError(try PDFFile.open(url)) { error in
                    XCTAssertEqual(error as? PDFFileError, .encrypted)
                }
            } else {
                XCTAssertEqual(try PDFFile.open(url).pageCount, item.pages, item.fixture)
            }
        }
    }

    func testFailedValidationDoesNotPublishACandidate() throws {
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("pdf")
        XCTAssertThrowsError(try PDFFile.exportNew(Data("truncated".utf8), to: destination))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    func testInvalidAndSpecialFilesAreRejected() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("truncated.pdf")
        try Data("A plain text file".utf8).write(to: url)
        XCTAssertThrowsError(try PDFFile.open(url))
        XCTAssertThrowsError(try PDFFile.open(dir))
        let fifo = dir.appendingPathComponent("pipe.pdf")
        XCTAssertEqual(mkfifo(fifo.path, S_IRUSR | S_IWUSR), 0)
        XCTAssertThrowsError(try PDFFile.open(fifo))
        let oversized = try FileHandle(forWritingTo: url)
        try oversized.truncate(atOffset: UInt64(PDFFile.byteLimit + 1))
        try oversized.close()
        XCTAssertThrowsError(try PDFFile.open(url))
    }
}
