import CFolioPDF
import CoreGraphics
import CryptoKit
import Foundation

public enum PDFElementKind: String, Sendable {
    case text, image, path, group, shading, unknown
}

public struct PDFElement: Identifiable, Equatable, Sendable {
    public let id: Int
    public let page: Int
    public let kind: PDFElementKind
    public let bounds: CGRect
    public let text: String?
    public let fontName: String?
    public let canReplaceText: Bool
    public let canTransform: Bool
    public let canReplaceImage: Bool
    public let fillRGB: [UInt8]?
    public var canSetFillColor: Bool { fillRGB != nil }
    fileprivate let revision: Data
}

public enum PDFObjectEdit: Sendable {
    case replaceText(String)
    case transform(dx: CGFloat, dy: CGFloat, scale: CGFloat)
    case replaceImage(Data)
    case fillColor(red: UInt8, green: UInt8, blue: UInt8)
}

struct ObjectEditError: LocalizedError {
    let reason: String
    init(_ reason: String) { self.reason = reason }
    var errorDescription: String? { reason }
}

public enum PDFObjects {
    private static let lock = NSLock()
    static let dataLimit = 64 * 1024 * 1024

    public static func inspect(_ data: Data, page: Int) throws -> [PDFElement] {
        try lock.withLock {
            try withPage(data, index: page) { context in
                try context.elements(revision: Data(SHA256.hash(data: data)))
            }
        }
    }

    /// Eligibility for a separately labelled text-only reconstruction. A
    /// structural editing refusal never grants permission to copy protected text.
    public static func allowsTextReconstruction(_ data: Data) -> Bool {
        lock.withLock {
            (try? withDocument(data) { table, doc in
                table.pointee.FPDF_GetDocUserPermissions(doc) & 0x10 != 0
            }) == true
        }
    }

    /// Reserialize a markup writer's in-memory candidate without regenerating
    /// its page contents. The caller owns source eligibility and verification
    /// of every field, widget, annotation and appearance it intended to change.
    public static func normalizedCopy(_ data: Data) throws -> Data {
        try lock.withLock {
            try withPage(data, index: 0, allowAcroForm: true) { original in
                let result = try original.saved()
                try withPage(result, index: 0, allowAcroForm: true) { reopened in
                    guard reopened.pageCount == original.pageCount,
                          reopened.api.FPDF_GetFormType(reopened.document)
                            == original.api.FPDF_GetFormType(original.document) else { throw verificationError }
                }
                return result
            }
        }
    }

    /// The markup layer checks the field's revision, permissions, layout and final appearance.
    package static func fillingTextField(in data: Data, page: Int, annotation: Int, value: String) throws -> Data {
        try lock.withLock {
            try withPage(data, index: page, allowAcroForm: true) { original in
                guard let index = Int32(exactly: annotation), index >= 0 else { throw verificationError }
                let text = Array(value.utf16) + [0]
                guard folio_pdf_set_text_field(original.table, original.document, original.page,
                                              Int32(page), index, text) != 0 else {
                    throw ObjectEditError("The PDF engine could not update this text field.")
                }
                return try original.saved()
            }
        }
    }

    public static func apply(_ change: PDFObjectEdit, to element: PDFElement, in data: Data) throws -> Data {
        try lock.withLock {
            guard !data.isEmpty, data.count <= dataLimit,
                  Data(SHA256.hash(data: data)) == element.revision else {
                throw ObjectEditError("The document has changed. Select the element again.")
            }
            return try withPage(data, index: element.page) { original in
                let before = try original.elements(revision: element.revision)
                guard before.first(where: { $0.id == element.id }) == element,
                      let object = original.api.FPDFPage_GetObject(original.page, Int32(element.id)) else {
                    throw ObjectEditError("The selected element is no longer available.")
                }
                let expected = try original.edit(change, object: object, element: element)
                guard original.api.FPDFPage_GenerateContent(original.page) != 0 else {
                    throw ObjectEditError("The edited content stream could not be generated.")
                }
                let bytes = try original.saved()
                try withPage(bytes, index: element.page) { result in
                    guard result.pageCount == original.pageCount else { throw verificationError }
                    let after = try result.elements(revision: Data())
                    guard before.map(\.id) == after.map(\.id),
                          let updated = after.first(where: { $0.id == element.id }),
                          updated.kind == element.kind, updated.fontName == element.fontName,
                          let reopened = result.api.FPDFPage_GetObject(result.page, Int32(updated.id)) else {
                        throw verificationError
                    }
                    switch change {
                    case .transform:
                        guard element.text == updated.text else { throw verificationError }
                    case .replaceImage, .fillColor:
                        guard element.bounds.near(updated.bounds) else { throw verificationError }
                    case .replaceText: break
                    }
                    for (left, right) in zip(before, after) where left.id != element.id {
                        guard left.kind == right.kind, left.text == right.text,
                              left.fontName == right.fontName, left.bounds.near(right.bounds) else {
                            throw verificationError
                        }
                    }
                    try expected.verify(updated, handle: reopened, context: result)
                }
                return bytes
            }
        }
    }

    static var verificationError: ObjectEditError {
        ObjectEditError("Reopening the edited PDF did not confirm the change and surrounding objects.")
    }

    private static func withDocument<T>(_ data: Data,
                                        _ body: (UnsafePointer<FolioPDFiumAPI>, FPDF_DOCUMENT) throws -> T) throws -> T {
        guard !data.isEmpty, data.count <= dataLimit else {
            throw ObjectEditError("Object editing supports PDFs up to 64 MiB.")
        }
        // Only the raw SwiftPM executable may resolve the checked-in development
        // library. An app bundle can never resolve code from a checkout or the current directory.
        let bundle = Bundle.main
        let library = bundle.bundleURL.pathExtension == "app"
            ? bundle.bundleURL.appendingPathComponent("Contents/Frameworks/libpdfium.dylib")
            : URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Vendor/PDFium/lib/libpdfium.dylib")
        guard let table = folio_pdf_api(library.path) else {
            throw ObjectEditError("The bundled Apple silicon PDFium engine could not be loaded.")
        }
        let api = table.pointee
        return try data.withUnsafeBytes { bytes in
            guard let document = api.FPDF_LoadMemDocument64(bytes.baseAddress, bytes.count, nil) else {
                throw ObjectEditError("The engine cannot open this PDF for editing. It may be encrypted or damaged.")
            }
            defer { api.FPDF_CloseDocument(document) }
            guard api.FPDF_GetSecurityHandlerRevision(document) == -1 else {
                throw ObjectEditError("Encrypted documents are read-only.")
            }
            guard api.FPDF_GetSignatureCount(document) == 0 else {
                throw ObjectEditError("Signed documents are read-only.")
            }
            // Certification and usage-rights signatures can be anchored directly
            // from the catalogue instead of a normal interactive signature widget.
            guard let provider = CGDataProvider(data: data as CFData),
                  let parsed = CGPDFDocument(provider), !parsed.isEncrypted,
                  let catalog = parsed.catalog else {
                throw ObjectEditError("The document protection settings could not be verified.")
            }
            var permissions: CGPDFObjectRef?
            guard !CGPDFDictionaryGetObject(catalog, "Perms", &permissions) else {
                throw ObjectEditError("Documents carrying certification or usage rights are read-only.")
            }
            return try body(table, document)
        }
    }

    private static func withPage<T>(_ data: Data, index: Int, allowAcroForm: Bool = false,
                                    _ body: (ObjectPage) throws -> T) throws -> T {
        try withDocument(data) { table, document in
            let api = table.pointee
            let formType = api.FPDF_GetFormType(document)
            guard (formType == FORMTYPE_NONE || (allowAcroForm && formType == FORMTYPE_ACRO_FORM)),
                  api.FPDFDoc_GetJavaScriptActionCount(document) == 0,
                  api.FPDFDoc_GetAttachmentCount(document) == 0,
                  api.FPDFCatalog_IsTagged(document) == 0 else {
                throw ObjectEditError("Forms, tagged documents, attachments and document scripts are read-only in this trial.")
            }
            let total = Int(api.FPDF_GetPageCount(document))
            guard (1...2000).contains(total), (0..<total).contains(index),
                  let page = api.FPDF_LoadPage(document, Int32(index)) else {
                throw ObjectEditError("The page is unavailable or exceeds the trial limits.")
            }
            defer { api.FPDF_ClosePage(page) }
            guard (0...2000).contains(api.FPDFPage_CountObjects(page)) else {
                throw ObjectEditError("This page exceeds the 2,000-object editing limit.")
            }
            return try body(ObjectPage(table: table, document: document, page: page, pageIndex: index,
                                       pageCount: total, bytes: data))
        }
    }
}

struct ObjectPage {
    let table: UnsafePointer<FolioPDFiumAPI>
    let document: FPDF_DOCUMENT
    let page: FPDF_PAGE
    let pageIndex: Int
    let pageCount: Int
    let bytes: Data
    var api: FolioPDFiumAPI { table.pointee }

    func elements(revision: Data) throws -> [PDFElement] {
        let textPage = api.FPDFText_LoadPage(page)
        defer { if let textPage { api.FPDFText_ClosePage(textPage) } }
        var result: [PDFElement] = []
        var safeImageResources: Bool?
        let sourceStrings = textPage.map(sourceTextByObject) ?? [:]
        for index in 0..<api.FPDFPage_CountObjects(page) {
            guard let object = api.FPDFPage_GetObject(page, index) else { throw PDFObjects.verificationError }
            let kind: PDFElementKind = switch api.FPDFPageObj_GetType(object) {
            case 1: .text
            case 2: .path
            case 3: .image
            case 4: .shading
            case 5: .group
            default: .unknown
            }
            guard let bounds = objectBounds(object) else {
                throw ObjectEditError("The page contains an object with unsupported coordinates.")
            }
            var active: Int32 = 0
            let visible = api.FPDFPageObj_GetIsActive(object, &active) != 0 && active != 0
            let clip = api.FPDFPageObj_GetClipPath(object)
            let clipped = clip.map { api.FPDFClipPath_CountPaths($0) > 0 } ?? false
            let marked = api.FPDFPageObj_CountMarks(object) != 0
            let editable = visible && !marked && !clipped && [.text,.image,.path,.group].contains(kind)
            var text: String?
            var font: String?
            var simpleText = false
            if kind == .text {
                text = sourceStrings[object]
                if let handle = api.FPDFTextObj_GetFont(object) {
                    let size = api.FPDFFont_GetBaseFontName(handle, nil, 0)
                    if (2...300).contains(size) {
                        var buffer = [CChar](repeating: 0, count: size)
                        if api.FPDFFont_GetBaseFontName(handle, &buffer, size) == size {
                            font = String(decoding: buffer.dropLast().map { UInt8(bitPattern: $0) }, as: UTF8.self)
                        }
                    }
                }
                simpleText = api.FPDFTextObj_GetTextRenderMode(object) == FPDF_TEXTRENDERMODE_FILL
                    && text?.isEmpty == false && font?.isEmpty == false
            }
            var fillMode: Int32 = 0, stroke: Int32 = 0
            let solidFill = kind == .path && api.FPDFPath_GetDrawMode(object, &fillMode, &stroke) != 0
                && fillMode != 0
            let fillRGB = editable && solidFill ? fill(object)?.prefix(3).map { UInt8(clamping: $0) } : nil
            var image = FPDF_IMAGEOBJ_METADATA()
            let plainImage = kind == .image && api.FPDFImageObj_GetImageMetadata(object, page, &image) != 0
                && ((image.colorspace == FPDF_COLORSPACE_DEVICEGRAY && image.bits_per_pixel == 8)
                    || ([FPDF_COLORSPACE_DEVICERGB, FPDF_COLORSPACE_DEVICECMYK]
                        .contains(image.colorspace) && image.bits_per_pixel >= 24))
                && api.FPDFPageObj_HasTransparency(object) == 0
            if plainImage && safeImageResources == nil {
                safeImageResources = Self.plainImageResources(in: bytes, pageIndex: pageIndex)
            }
            result.append(PDFElement(id: Int(index), page: pageIndex, kind: kind, bounds: bounds, text: text,
                                     fontName: font, canReplaceText: editable && simpleText, canTransform: editable,
                                     canReplaceImage: editable && plainImage && safeImageResources == true, fillRGB: fillRGB,
                                     revision: revision))
        }
        return result
    }

    /// The text-page extractor invents spaces between distant columns. Query
    /// actual characters and their object association so editing one table
    /// cell never materializes synthetic whitespace into its content stream.
    private func sourceTextByObject(_ textPage: FPDF_TEXTPAGE) -> [FPDF_PAGEOBJECT: String] {
        let count = api.FPDFText_CountChars(textPage)
        guard (0...200_000).contains(count) else { return [:] }
        var strings: [FPDF_PAGEOBJECT: String] = [:]
        var oversized = Set<FPDF_PAGEOBJECT>()
        for index in 0..<count {
            guard api.FPDFText_IsGenerated(textPage, index) == 0,
                  let object = api.FPDFText_GetTextObject(textPage, index),
                  !oversized.contains(object),
                  let scalar = Unicode.Scalar(api.FPDFText_GetUnicode(textPage, index)), scalar.value != 0 else { continue }
            strings[object, default: ""].unicodeScalars.append(scalar)
            if let text = strings[object], text.utf8.count > 8192 {
                oversized.insert(object)
                strings.removeValue(forKey: object)
            }
        }
        return strings
    }

    func objectBounds(_ object: FPDF_PAGEOBJECT) -> CGRect? {
        var l: Float = 0, b: Float = 0, r: Float = 0, t: Float = 0
        guard api.FPDFPageObj_GetBounds(object, &l, &b, &r, &t) != 0,
              [l,b,r,t].allSatisfy({ $0.isFinite && abs($0) < 1_000_000 }), r >= l, t >= b else { return nil }
        return CGRect(x: CGFloat(l), y: CGFloat(b), width: CGFloat(r-l), height: CGFloat(t-b))
    }

    func fill(_ object: FPDF_PAGEOBJECT) -> [UInt32]? {
        var r: UInt32 = 0, g: UInt32 = 0, b: UInt32 = 0, a: UInt32 = 0
        return api.FPDFPageObj_GetFillColor(object, &r, &g, &b, &a) == 0 ? nil : [r,g,b,a]
    }

    func saved() throws -> Data {
        var buffer: UnsafeMutablePointer<UInt8>?
        var count = 0
        guard folio_pdf_save(table, document, PDFObjects.dataLimit, &buffer, &count) != 0,
              let buffer else { throw ObjectEditError("The edited PDF exceeds the export limit or could not be saved.") }
        return Data(bytesNoCopy: buffer, count: count, deallocator: .free)
    }
}

extension CGRect {
    func near(_ other: CGRect) -> Bool {
        abs(minX - other.minX) < 0.25 && abs(minY - other.minY) < 0.25
            && abs(maxX - other.maxX) < 0.25 && abs(maxY - other.maxY) < 0.25
    }
}
