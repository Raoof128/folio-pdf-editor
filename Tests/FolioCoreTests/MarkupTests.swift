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

    @MainActor
    func testEditedFieldPreservesDefaultFlagsAndLengthWhenReopened() async throws {
        let source = twoPageForm()
        let selected = try XCTUnwrap(MarkupObjects.inspect(source, pageIndex: 0).first)
        XCTAssertEqual(selected.value, "abc")
        let saved = try MarkupObjects.apply("Revised", to: selected, in: source)
        let document = try XCTUnwrap(PDFDocument(data: saved))
        let catalog = try XCTUnwrap(document.documentRef?.catalog)
        var form: CGPDFDictionaryRef?
        var fields: CGPDFArrayRef?
        var widget: CGPDFDictionaryRef?
        XCTAssertTrue(CGPDFDictionaryGetDictionary(catalog, "AcroForm", &form))
        XCTAssertTrue(CGPDFDictionaryGetArray(try XCTUnwrap(form), "Fields", &fields))
        XCTAssertTrue(CGPDFArrayGetDictionary(try XCTUnwrap(fields), 0, &widget))
        let dictionary = try XCTUnwrap(widget)
        let page = try XCTUnwrap(document.documentRef?.page(at: 1)?.dictionary)
        var annotations: CGPDFArrayRef?
        var pageWidget: CGPDFDictionaryRef?
        XCTAssertTrue(CGPDFDictionaryGetArray(page, "Annots", &annotations))
        XCTAssertTrue(CGPDFArrayGetDictionary(try XCTUnwrap(annotations), 0, &pageWidget))
        XCTAssertEqual(dictionary, pageWidget, "The field and page must refer to one widget.")
        for (key, expected) in [("V", "Revised"), ("DV", "Template")] {
            var value: CGPDFStringRef?
            XCTAssertTrue(CGPDFDictionaryGetString(dictionary, key, &value), key)
            XCTAssertEqual(CGPDFStringCopyTextString(try XCTUnwrap(value)) as String?, expected, key)
        }
        for (key, expected) in [("Ff", 6), ("MaxLen", 12)] {
            var value: CGPDFInteger = 0
            XCTAssertTrue(CGPDFDictionaryGetInteger(dictionary, key, &value), key)
            XCTAssertEqual(value, expected, key)
        }

        let view = PDFView(frame: CGRect(x: 0, y: 0, width: 200, height: 300))
        view.document = document
        let reset = PDFActionResetForm()
        reset.fields = ["code"]
        view.perform(reset)
        XCTAssertEqual(document.page(at: 0)?.annotations.first?.widgetStringValue, "Template")
    }

    func testClearAndRefillSecondWidgetOnSecondPage() throws {
        var bytes = twoPageForm()
        for newValue in ["", "Replacement"] {
            let fields = try MarkupObjects.inspect(bytes, pageIndex: 1)
            let selected = try XCTUnwrap(fields.first { $0.label == "target" })
            XCTAssertEqual(selected.annotationIndex, 1)
            bytes = try MarkupObjects.apply(newValue, to: selected, in: bytes)
            let firstPage = try MarkupObjects.inspect(bytes, pageIndex: 0)
            let secondPage = try MarkupObjects.inspect(bytes, pageIndex: 1)
            XCTAssertEqual(firstPage.map(\.value), ["abc"])
            XCTAssertEqual(secondPage.map(\.label), ["sibling", "target"])
            XCTAssertEqual(secondPage.map(\.value), ["Keep", newValue])
        }
    }

    private func twoPageForm() -> Data {
        func widget(_ name: String, value: String, page: Int, bottom: Int) -> String {
            "<< /Type /Annot /Subtype /Widget /FT /Tx /T (\(name)) /V (\(value)) /DV (Template) /F 4 /Ff 6 /MaxLen 12 /DA (/Helv 10 Tf 0 g) /Rect [20 \(bottom) 180 \(bottom + 24)] /P \(page) 0 R >>"
        }
        return makePDF([
            "<< /Type /Catalog /Pages 2 0 R /AcroForm 8 0 R >>",
            "<< /Type /Pages /Count 2 /Kids [3 0 R 4 0 R] /MediaBox [0 0 200 300] /Resources << >> >>",
            "<< /Type /Page /Parent 2 0 R /Annots [5 0 R] >>",
            "<< /Type /Page /Parent 2 0 R /Annots [6 0 R 7 0 R] >>",
            widget("code", value: "abc", page: 3, bottom: 40),
            widget("sibling", value: "Keep", page: 4, bottom: 180),
            widget("target", value: "Original", page: 4, bottom: 40),
            "<< /Fields [5 0 R 6 0 R 7 0 R] /DR << /Font << /Helv 9 0 R >> >> /DA (/Helv 10 Tf 0 g) >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>"
        ])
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
