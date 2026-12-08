import AppKit
import PDFKit
import XCTest
@testable import FolioCore

final class MarkupTests: XCTestCase {
    private func fixture(_ name: String) throws -> Data {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return try Data(contentsOf: root.appendingPathComponent("Trial/Fixtures/\(name).pdf"))
    }

    func testPlainFieldChangesLogicalValueAndAppearanceWithoutChangingOriginal() throws {
        let data = try fixture("form-01")
        let field = try XCTUnwrap(MarkupObjects.inspect(data, pageIndex: 0).first)
        XCTAssertEqual(field.kind, .textField)
        XCTAssertEqual(field.label, "contact")
        XCTAssertEqual(field.value, "Trial Studio")
        XCTAssertTrue(field.writable)
        let corrected = try MarkupObjects.apply("Revised Studio", to: field, in: data)
        let restored = try XCTUnwrap(MarkupObjects.inspect(corrected, pageIndex: 0).first)
        XCTAssertEqual(restored.value, "Revised Studio")
        XCTAssertTrue(restored.writable)
        XCTAssertEqual(restored.bounds, field.bounds)
        XCTAssertEqual(data, try fixture("form-01"))
        let before = try XCTUnwrap(PDFDocument(data: data))
        let after = try XCTUnwrap(PDFDocument(data: corrected))
        try assertAppearanceChanged(before, after)
        XCTAssertThrowsError(try MarkupObjects.apply("Wrong revision", to: field, in: corrected))
    }

    func testFreeTextReopensWithNewAppearance() throws {
        let source = makePDF([
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Count 1 /Kids [3 0 R] >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 300] /Resources << /Font << /Helv 5 0 R >> >> /Annots [4 0 R] /Contents 6 0 R >>",
            "<< /Type /Annot /Subtype /FreeText /Rect [20 110 180 170] /DA (/Helv 12 Tf 0 g) /F 4 /Contents (Original) >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
            "<< /Length 3 >>\nstream\nq Q\nendstream"
        ])
        let item = try XCTUnwrap(MarkupObjects.inspect(source, pageIndex: 0).first)
        XCTAssertTrue(item.writable)
        let candidate = try MarkupObjects.apply("Changed wording", to: item, in: source)
        let next = try XCTUnwrap(MarkupObjects.inspect(candidate, pageIndex: 0).first)
        XCTAssertEqual(next.value, "Changed wording")
        try assertAppearanceChanged(XCTUnwrap(PDFDocument(data: source)), XCTUnwrap(PDFDocument(data: candidate)))
    }

    private func assertAppearanceChanged(_ before: PDFDocument, _ after: PDFDocument) throws {
        try withExtendedLifetime((before, after)) {
            let size = CGSize(width: 306, height: 396)
            let initial = try XCTUnwrap(before.page(at: 0)?.thumbnail(of: size, for: .cropBox).tiffRepresentation)
            let result = try XCTUnwrap(after.page(at: 0)?.thumbnail(of: size, for: .cropBox).tiffRepresentation)
            XCTAssertNotEqual(initial, result)
        }
    }

    func testNoteCanBeEditedWithoutChangingSibling() throws {
        let data = try fixture("annotation-04")
        let original = try MarkupObjects.inspect(data, pageIndex: 0)
        XCTAssertEqual(original.count, 2)
        let note = try XCTUnwrap(original.first)
        XCTAssertEqual(note.kind, .note)
        XCTAssertTrue(note.writable)
        let result = try MarkupObjects.apply("Revised review note", to: note, in: data)
        let updated = try MarkupObjects.inspect(result, pageIndex: 0)
        XCTAssertEqual(updated.count, 2)
        XCTAssertEqual(updated[0].value, "Revised review note")
        XCTAssertEqual(updated[1].value, original[1].value)
        XCTAssertEqual(original[0].value, "Synthetic review note")
    }

    func testRestrictedProfilesAndOverlongFieldRefused() throws {
        let form = try fixture("form-01")
        let field = try XCTUnwrap(MarkupObjects.inspect(form, pageIndex: 0).first)
        XCTAssertThrowsError(try MarkupObjects.apply(String(repeating: "W", count: 150), to: field, in: form))
        XCTAssertThrowsError(try MarkupObjects.apply("One\nTwo", to: field, in: form))
        XCTAssertThrowsError(try MarkupObjects.inspect(fixture("locked-01"), pageIndex: 0))
        for (formKey, fieldKey, catalogKey, duplicate) in [
            ("/XFA (external form profile)", "", "", false),
            ("/SigFlags 1", "", "", false),
            ("", "/Ff 1", "", false),
            ("", "/AA << >>", "", false),
            ("", "", "/Perms << >>", false),
            ("", "", "", true)
        ] {
            let profile = simpleForm(formKey: formKey, fieldKey: fieldKey, catalogKey: catalogKey, duplicate: duplicate)
            let descriptor = try XCTUnwrap(MarkupObjects.inspect(profile, pageIndex: 0).first)
            XCTAssertFalse(descriptor.writable, "\(formKey) \(fieldKey) \(catalogKey)")
            XCTAssertThrowsError(try MarkupObjects.apply("replacement", to: descriptor, in: profile))
        }
        let checkbox = try XCTUnwrap(MarkupObjects.inspect(fixture("form-02"), pageIndex: 0).first)
        XCTAssertEqual(checkbox.kind, .other)
        XCTAssertFalse(checkbox.writable)
    }

    // Small synthetic feature flags keep the security checks independent of the PDFKit writer.
    // The dictionaries contain no executable action or private credentials.
    private func simpleForm(formKey: String, fieldKey: String, catalogKey: String, duplicate: Bool) -> Data {
        let fields = duplicate ? "4 0 R 6 0 R" : "4 0 R"
        let widget = "<< /Type /Annot /Subtype /Widget /FT /Tx /T (code) /V (abc) /Rect [20 20 180 46] /P 3 0 R \(fieldKey) >>"
        var entries = [
            "<< /Type /Catalog /Pages 2 0 R /AcroForm 5 0 R \(catalogKey) >>",
            "<< /Type /Pages /Count 1 /Kids [3 0 R] >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 300] /Resources << >> /Annots [\(fields)] >>",
            widget, "<< /Fields [\(fields)] \(formKey) >>"
        ]
        if duplicate { entries.append(widget) }
        return makePDF(entries)
    }

    private func makePDF(_ entries: [String]) -> Data {
        var pdf = Data("%PDF-1.7\n".utf8)
        var offsets = [0]
        for (offset, entry) in entries.enumerated() {
            offsets.append(pdf.count)
            pdf += Data("\(offset + 1) 0 obj\n\(entry)\nendobj\n".utf8)
        }
        let xref = pdf.count
        pdf += Data("xref\n0 \(offsets.count)\n0000000000 65535 f \n".utf8)
        for offset in offsets.dropFirst() {
            pdf += Data(String(format: "%010d 00000 n \n", offset).utf8)
        }
        pdf += Data("trailer\n<< /Size \(offsets.count) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n".utf8)
        return pdf
    }
}
