import CFolioPDF
import CoreGraphics
import Foundation

enum ExpectedEdit {
    case text(String, String?)
    case transform(CGRect)
    case fill([UInt32])
    case image(FS_MATRIX, Int, Int, Data)

    func verify(_ result: PDFElement, handle: FPDF_PAGEOBJECT, context: ObjectPage) throws {
        let valid: Bool
        switch self {
        case let .text(text, font):
            valid = result.kind == .text && result.text == text && result.fontName == font
        case let .transform(bounds):
            valid = result.bounds.near(bounds)
        case let .fill(rgba):
            valid = context.fill(handle) == rgba
        case let .image(original, width, height, digest):
            var actual = FS_MATRIX()
            var w: UInt32 = 0, h: UInt32 = 0
            guard context.api.FPDFPageObj_GetMatrix(handle, &actual) != 0,
                  context.api.FPDFImageObj_GetImagePixelSize(handle, &w, &h) != 0,
                  w == width, h == height,
                  let bitmap = context.api.FPDFImageObj_GetBitmap(handle) else {
                throw PDFObjects.verificationError
            }
            defer { context.api.FPDFBitmap_Destroy(bitmap) }
            let matrixMatches = zip([actual.a,actual.b,actual.c,actual.d,actual.e,actual.f],
                                    [original.a,original.b,original.c,original.d,original.e,original.f])
                .allSatisfy { abs($0 - $1) < 0.001 }
            valid = matrixMatches && context.pixelDigest(bitmap, width: width, height: height) == digest
        }
        if !valid { throw PDFObjects.verificationError }
    }
}

extension ObjectPage {
    func edit(_ edit: PDFObjectEdit, object: FPDF_PAGEOBJECT, element: PDFElement) throws -> ExpectedEdit {
        switch edit {
        case let .replaceText(value):
            guard element.canReplaceText, !value.isEmpty, value.utf8.count <= 512,
                  value.utf8.allSatisfy({ (32...126).contains($0) }),
                  !value.trimmingCharacters(in: .whitespaces).isEmpty else {
                throw ObjectEditError("Use a single line of printable English text, up to 512 characters.")
            }
            // Standard Latin fonts map ASCII directly. For other fonts, only
            // reuse characters already proven to exist in that exact page font.
            let baseFonts = ["Helvetica", "Helvetica-Bold", "Helvetica-Oblique", "Helvetica-BoldOblique",
                             "Times-Roman", "Times-Bold", "Times-Italic", "Times-BoldItalic",
                             "Courier", "Courier-Bold", "Courier-Oblique", "Courier-BoldOblique"]
            let font = element.fontName ?? ""
            let standard = baseFonts.contains(font)
            if !standard, !knownCharacters(for: object).isSuperset(of: value.utf16) {
                throw ObjectEditError("The original font has no verified mapping for one or more characters.")
            }
            var text = Array(value.utf16) + [0]
            guard api.FPDFText_SetText(object, &text) != 0 else {
                throw ObjectEditError("The original font could not encode this replacement.")
            }
            guard let updated = objectBounds(object), fitsPage(updated) else {
                throw ObjectEditError("The replacement would extend past the visible page.")
            }
            return .text(value, element.fontName)
        case let .transform(dx, dy, scale):
            guard element.canTransform, dx.isFinite, dy.isFinite, scale.isFinite,
                  abs(dx) <= 10_000, abs(dy) <= 10_000, (0.1...10).contains(scale) else {
                throw ObjectEditError("Use a scale between 10% and 1000% and a finite page offset.")
            }
            let box = element.bounds
            let expected = CGRect(x: box.minX + dx, y: box.minY + dy,
                                  width: box.width * scale, height: box.height * scale)
            guard fitsPage(expected) else { throw ObjectEditError("The element must stay within the page.") }
            var transform = FS_MATRIX(a: Float(scale), b: 0, c: 0, d: Float(scale),
                                      e: Float(dx + (1 - scale) * box.minX),
                                      f: Float(dy + (1 - scale) * box.minY))
            guard api.FPDFPageObj_TransformF(object, &transform) != 0 else {
                throw ObjectEditError("This element cannot be transformed.")
            }
            return .transform(expected)
        case let .fillColor(r, g, b):
            guard element.canSetFillColor, let alpha = fill(object)?.last else {
                throw ObjectEditError("This path has no editable solid fill.")
            }
            guard api.FPDFPageObj_SetFillColor(object, UInt32(r), UInt32(g), UInt32(b), alpha) != 0 else {
                throw ObjectEditError("The path fill could not be applied.")
            }
            return .fill([UInt32(r),UInt32(g),UInt32(b),alpha])
        case let .replaceImage(data):
            guard element.canReplaceImage else { throw ObjectEditError("This image has an unsupported mask or graphics state.") }
            return try replaceImage(data, original: object, index: element.id)
        }
    }

    private func fitsPage(_ bounds: CGRect) -> Bool {
        var box = FS_RECTF()
        guard api.FPDF_GetPageBoundingBox(page, &box) != 0 else { return false }
        return bounds.minX >= CGFloat(box.left) - 0.1 && bounds.minY >= CGFloat(box.bottom) - 0.1
            && bounds.maxX <= CGFloat(box.right) + 0.1 && bounds.maxY <= CGFloat(box.top) + 0.1
    }

    private func knownCharacters(for object: FPDF_PAGEOBJECT) -> Set<UInt16> {
        guard let font = api.FPDFTextObj_GetFont(object), let textPage = api.FPDFText_LoadPage(page) else { return [] }
        defer { api.FPDFText_ClosePage(textPage) }
        var known = Set<UInt16>()
        var budget = 1_048_576
        for index in 0..<api.FPDFPage_CountObjects(page) {
            guard let other = api.FPDFPage_GetObject(page, index), api.FPDFPageObj_GetType(other) == 1,
                  api.FPDFTextObj_GetFont(other) == font else { continue }
            let length = api.FPDFTextObj_GetText(other, textPage, nil, 0)
            guard length >= 2, length <= 8194, length.isMultiple(of: 2), length <= budget else { continue }
            budget -= Int(length)
            var chars = [UInt16](repeating: 0, count: Int(length / 2))
            if api.FPDFTextObj_GetText(other, textPage, &chars, length) == length { known.formUnion(chars.dropLast()) }
        }
        return known
    }
}
