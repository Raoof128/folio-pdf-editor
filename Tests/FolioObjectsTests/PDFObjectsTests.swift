import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import XCTest
@testable import FolioObjects

final class PDFObjectsTests: XCTestCase {
    func testChangesRealContentAndRejectsStaleSelection() throws {
        let source = makeFixture()
        let original = try XCTUnwrap(try PDFObjects.inspect(source, page: 0).first { $0.text == "Original text" })
        XCTAssertTrue(original.canReplaceText)
        let revised = try PDFObjects.apply(.replaceText("Updated text"), to: original, in: source)
        XCTAssertEqual(try PDFObjects.inspect(revised, page: 0).first { $0.id == original.id }?.text, "Updated text")
        let result = try XCTUnwrap(PDFDocument(data: revised))
        XCTAssertTrue(try XCTUnwrap(result.page(at: 0)?.string).contains("Updated text"))
        XCTAssertFalse(try XCTUnwrap(result.page(at: 0)?.string).contains("Original text"))
        XCTAssertEqual(try pagePixels(source, 2), try pagePixels(revised, 2))
        XCTAssertThrowsError(try PDFObjects.apply(.replaceText("Again"), to: original, in: revised))
        XCTAssertThrowsError(try PDFObjects.apply(.replaceText("漢"), to: original, in: source))
        XCTAssertThrowsError(try PDFObjects.apply(.replaceText(String(repeating: "W", count: 500)), to: original, in: source))
    }

    func testDistantTableCellsKeepSyntheticSpacingOutOfTheirText() throws {
        let source = makeFixture(firstLine: "BT /F1 12 Tf 20 300 Td (Item 01) Tj 190 0 Td (25.00) Tj ET")
        let cells = try PDFObjects.inspect(source, page: 0).filter { $0.kind == .text }
        XCTAssertEqual(cells.compactMap(\.text), ["Item 01","25.00"])
        let candidate = try PDFObjects.apply(.replaceText("Item 02"), to: try XCTUnwrap(cells.first), in: source)
        let result = try PDFObjects.inspect(candidate, page: 0).filter { $0.kind == .text }
        XCTAssertEqual(result.compactMap(\.text), ["Item 02","25.00"])
    }

    func testTransformsEachSupportedObjectAndKeepsOtherPage() throws {
        let source = makeFixture()
        let elements = try PDFObjects.inspect(source, page: 0)
        for kind: PDFElementKind in [.text,.image,.path,.group] {
            let element = try XCTUnwrap(elements.first { $0.kind == kind })
            XCTAssertTrue(element.canTransform, kind.rawValue)
            let revised = try PDFObjects.apply(.transform(dx: 5, dy: 3, scale: 1.2), to: element, in: source)
            let moved = try XCTUnwrap(try PDFObjects.inspect(revised, page: 0).first { $0.id == element.id })
            XCTAssertEqual(moved.bounds.minX, element.bounds.minX + 5, accuracy: 0.25)
            XCTAssertEqual(moved.bounds.height, element.bounds.height * 1.2, accuracy: 0.25)
            XCTAssertEqual(try pagePixels(source, 2), try pagePixels(revised, 2))
        }
    }

    func testReplaceSharedImageAndFillOriginalPath() throws {
        let source = makeFixture()
        let elements = try PDFObjects.inspect(source, page: 0)
        let image = try XCTUnwrap(elements.first { $0.kind == .image })
        XCTAssertTrue(image.canReplaceImage)
        let replaced = try PDFObjects.apply(.replaceImage(try png()), to: image, in: source)
        XCTAssertNotEqual(try pagePixels(source, 1), try pagePixels(replaced, 1))
        XCTAssertEqual(try pagePixels(source, 2), try pagePixels(replaced, 2))
        XCTAssertThrowsError(try PDFObjects.apply(.replaceImage(Data("bad".utf8)), to: image, in: source))
        let path = try XCTUnwrap(elements.first { $0.kind == .path })
        XCTAssertTrue(path.canSetFillColor)
        let recolored = try PDFObjects.apply(.fillColor(red: 0, green: 140, blue: 170), to: path, in: source)
        XCTAssertNotEqual(try pagePixels(source, 1), try pagePixels(recolored, 1))
        XCTAssertEqual(try pagePixels(source, 2), try pagePixels(recolored, 2))
    }

    func testSignedAndFormBearingDocumentsAreReadOnly() throws {
        let fields = "/AcroForm << /Fields [11 0 R] >>"
        let signature = "<< /FT /Sig /T (Approval) /V << /Type /Sig /ByteRange [0 1 2 1] /Contents <00> >> >>"
        let signed = makeFixture(catalogExtra: fields, extra: signature)
        let form = makeFixture(catalogExtra: fields, extra: "<< /FT /Tx /T (Name) >>")
        XCTAssertThrowsError(try PDFObjects.inspect(signed, page: 0))
        XCTAssertThrowsError(try PDFObjects.normalizedCopy(signed))
        XCTAssertFalse(PDFObjects.allowsTextReconstruction(signed))
        XCTAssertThrowsError(try PDFObjects.inspect(form, page: 0))
        let normalized = try PDFObjects.normalizedCopy(form)
        XCTAssertEqual(try pagePixels(normalized, 1), try pagePixels(form, 1))
        XCTAssertTrue(PDFObjects.allowsTextReconstruction(form))
    }

    func testTaggedDocumentsAllowTextCopyAndEncryptedDocumentsStayReadOnly() throws {
        let tagged = makeFixture(catalogExtra: "/MarkInfo << /Marked true >> /StructTreeRoot << /Type /StructTreeRoot /K [] >>")
        XCTAssertThrowsError(try PDFObjects.inspect(tagged, page: 0))
        XCTAssertTrue(PDFObjects.allowsTextReconstruction(tagged))
        let original = try XCTUnwrap(PDFDocument(data: makeFixture()))
        let encrypted = try XCTUnwrap(original.dataRepresentation(options: [PDFDocumentWriteOption.ownerPasswordOption: "synthetic-owner",
                                                                             PDFDocumentWriteOption.userPasswordOption: "synthetic-reader"]))
        XCTAssertFalse(PDFObjects.allowsTextReconstruction(encrypted))
        XCTAssertThrowsError(try PDFObjects.normalizedCopy(encrypted))
        XCTAssertThrowsError(try PDFObjects.inspect(encrypted, page: 0))
    }

    // A hand-authored two-page PDF with one image XObject used on both pages,
    // a path, a form XObject and ordinary selectable Helvetica text.
    private func makeFixture(catalogExtra: String = "", extra: String = "",
                             firstLine: String = "BT /F1 14 Tf 30 290 Td (Original text) Tj ET") -> Data {
        func stream(_ content: String, _ dictionary: String = "") -> String {
            "<< \(dictionary) /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream"
        }
        let resources = "/Resources << /Font << /F1 5 0 R >> /XObject << /Im 7 0 R /Gr 10 0 R >> >>"
        let page = "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 360 360] \(resources) /Contents "
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R \(catalogExtra) >>",
            "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>",
            page + "6 0 R >>", page + "8 0 R >>", "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
            stream(firstLine + "\n0.7 0 0 rg 30 190 40 40 re f\nq 32 0 0 24 30 80 cm /Im Do Q\nq 1 0 0 1 140 100 cm /Gr Do Q"),
            stream("ff0000>", "/Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /ASCIIHexDecode"),
            stream("BT /F1 14 Tf 30 290 Td (Untouched) Tj ET\nq 32 0 0 24 30 80 cm /Im Do Q"),
            "null",
            stream("0 0 1 rg 0 0 20 24 re f", "/Type /XObject /Subtype /Form /BBox [0 0 30 30] /Resources << >>"),
        ] + (extra.isEmpty ? [] : [extra])
        var data = Data("%PDF-1.7\n".utf8)
        var offsets = [0]
        for (index, object) in objects.enumerated() {
            offsets.append(data.count)
            data.append(Data("\(index + 1) 0 obj\n\(object)\nendobj\n".utf8))
        }
        let xref = data.count
        data.append(Data("xref\n0 \(offsets.count)\n0000000000 65535 f \n".utf8))
        for offset in offsets.dropFirst() {
            data.append(Data(String(format: "%010d 00000 n \n", offset).utf8))
        }
        data.append(Data("trailer\n<< /Size \(offsets.count) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF".utf8))
        return data
    }

    private func pagePixels(_ data: Data, _ number: Int) throws -> Data {
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let doc = try XCTUnwrap(CGPDFDocument(provider))
        let page = try XCTUnwrap(doc.page(at: number))
        let cg = try XCTUnwrap(CGContext(data: nil, width: 360, height: 360, bitsPerComponent: 8, bytesPerRow: 1440,
                                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        cg.setFillColor(gray: 1, alpha: 1)
        cg.fill(CGRect(x: 0, y: 0, width: 360, height: 360))
        cg.drawPDFPage(page)
        return Data(bytes: try XCTUnwrap(cg.data), count: 360*1440)
    }

    private func png() throws -> Data {
        let cg = try XCTUnwrap(CGContext(data: nil, width: 8, height: 6, bitsPerComponent: 8, bytesPerRow: 32,
                                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        cg.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
        cg.fill(CGRect(x: 0,y: 0,width: 8,height: 6))
        let image = try XCTUnwrap(cg.makeImage())
        let data = NSMutableData()
        let target = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(target, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(target))
        return data as Data
    }
}
