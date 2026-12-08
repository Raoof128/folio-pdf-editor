import AppKit
import CoreGraphics
import CryptoKit
import FolioObjects
import PDFKit

public enum MarkupKind: String, Sendable {
    case note, freeText, textField, other
}

public struct MarkupObject: Identifiable, Equatable, Sendable {
    public let pageIndex: Int
    public let annotationIndex: Int
    public let bounds: CGRect
    public let kind: MarkupKind
    public let label: String
    public let value: String
    public let writable: Bool
    fileprivate let revision: String
    public var id: String { "\(revision):\(pageIndex):\(annotationIndex)" }
}

private enum MarkupError: LocalizedError {
    case invalid, unsupported, stale, invalidValue, verification

    var errorDescription: String? {
        switch self {
        case .invalid: "The annotation structure could not be read within this trial’s limits."
        case .unsupported: "This document or annotation requires a capability outside the trial."
        case .stale: "The document changed. Select the annotation again."
        case .invalidValue: "Use a single line that fits the field, or a note of up to 512 characters."
        case .verification: "The exported copy did not preserve the expected fields and annotations."
        }
    }
}

public enum MarkupObjects {
    public static func inspect(_ data: Data, pageIndex: Int) throws -> [MarkupObject] {
        let source = try MarkupDocument(data)
        return try source.items(on: pageIndex)
    }

    public static func apply(_ value: String, to object: MarkupObject, in data: Data) throws -> Data {
        let source = try MarkupDocument(data)
        guard object.revision == source.revision else { throw MarkupError.stale }
        guard let selected = try source.items(on: object.pageIndex).first(where: { $0 == object }),
              selected.writable,
              let page = source.document.page(at: object.pageIndex) else { throw MarkupError.unsupported }
        let annotation = page.annotations[object.annotationIndex]
        try validate(value, for: annotation, kind: object.kind)
        if value == selected.value { return data }
        let before = try source.inventory()
        let oldAppearance = object.kind == .note ? nil : try appearance(of: annotation)
        let candidate: Data
        if object.kind == .textField {
            // PDFKit on macOS 26 can serialize the field and its page widget as separate
            // objects. Fill the original widget so both references retain their identity.
            candidate = try PDFObjects.fillingTextField(in: data, page: object.pageIndex,
                                                        annotation: object.annotationIndex, value: value)
        } else {
            annotation.contents = value
            guard let serialized = source.document.dataRepresentation() else { throw MarkupError.verification }
            candidate = try PDFObjects.normalizedCopy(serialized)
        }
        let result = try MarkupDocument(candidate)
        guard result.allowed, result.fields.profiles == source.fields.profiles,
              result.geometry == source.geometry else { throw MarkupError.verification }
        let after = try result.inventory()
        guard before.count == after.count else { throw MarkupError.verification }
        for (old, new) in zip(before, after) {
            let target = old.pageIndex == object.pageIndex && old.annotationIndex == object.annotationIndex
            guard old.pageIndex == new.pageIndex, old.annotationIndex == new.annotationIndex,
                  old.kind == new.kind, old.label == new.label, old.bounds == new.bounds,
                  old.writable == new.writable,
                  new.value == (target ? value : old.value) else { throw MarkupError.verification }
        }
        if let oldAppearance {
            guard let revised = result.document.page(at: object.pageIndex)?.annotations[object.annotationIndex],
                  revised.hasAppearanceStream,
                  try appearance(of: revised) != oldAppearance else { throw MarkupError.verification }
        }
        return candidate
    }

    private static func appearance(of annotation: PDFAnnotation) throws -> Data {
        // Restrict raster work to this annotation and cap the bitmap independent of PDF size.
        let bounds = annotation.bounds
        guard bounds.width > 0, bounds.height > 0, bounds.width <= 4000, bounds.height <= 4000,
              bounds.minX.isFinite, bounds.minY.isFinite else { throw MarkupError.verification }
        let scale = min(2, 512 / max(bounds.width, bounds.height))
        let width = max(1, Int(ceil(bounds.width * scale)))
        let height = max(1, Int(ceil(bounds.height * scale)))
        guard let bitmap = CGContext(data: nil, width: width, height: height,
                                     bitsPerComponent: 8, bytesPerRow: width,
                                     space: CGColorSpaceCreateDeviceGray(),
                                     bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let pixels = bitmap.data else { throw MarkupError.verification }
        bitmap.setFillColor(gray: 1, alpha: 1)
        bitmap.fill(CGRect(x: 0, y: 0, width: width, height: height))
        bitmap.scaleBy(x: scale, y: scale)
        bitmap.translateBy(x: -bounds.minX, y: -bounds.minY)
        annotation.draw(with: .cropBox, in: bitmap)
        return Data(bytes: pixels, count: width * height)
    }

    private static func validate(_ value: String, for annotation: PDFAnnotation, kind: MarkupKind) throws {
        guard value.utf8.prefix(2049).count <= 2048, value.count <= 512,
              value.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) &&
                  !CharacterSet.illegalCharacters.contains($0) && !CharacterSet.newlines.contains($0) })
        else { throw MarkupError.invalidValue }
        guard kind != .note else { return }
        // The narrow visual editing profile supports simple left-to-right text and a single line.
        guard value.utf8.allSatisfy({ (32...126).contains($0) }),
              kind != .textField || annotation.maximumLength <= 0 || value.count <= annotation.maximumLength
        else { throw MarkupError.invalidValue }
        let font = annotation.font ?? NSFont.systemFont(ofSize: 12)
        let measured = (value as NSString).size(withAttributes: [.font: font])
        guard measured.width <= annotation.bounds.width - 6,
              measured.height <= annotation.bounds.height else { throw MarkupError.invalidValue }
    }
}

private struct PageGeometry: Equatable {
    let media: CGRect
    let crop: CGRect
    let rotation: Int
    let annotations: Int
}

private struct FieldProfile: Equatable {
    let type: String
    let flags: Int?
    let maxLength: Int?
    let defaultValue: String?
}

private struct FlatFields {
    var profiles: [String: FieldProfile] = [:]
    var entries: Set<CGPDFDictionaryRef> = []
    var supported = true

    init(catalog: CGPDFDictionaryRef) {
        guard object(catalog, "AcroForm") != nil else { return }
        guard let form = dictionary(catalog, "AcroForm"), let fields = array(form, "Fields"),
              CGPDFArrayGetCount(fields) <= 512 else { supported = false; return }
        for index in 0..<CGPDFArrayGetCount(fields) {
            var entry: CGPDFDictionaryRef?
            guard CGPDFArrayGetDictionary(fields, index, &entry), let entry,
                  name(entry, "Subtype") == "Widget", object(entry, "Parent") == nil,
                  object(entry, "Kids") == nil, let fieldName = string(entry, "T"), !fieldName.isEmpty,
                  let type = name(entry, "FT"), profiles[fieldName] == nil,
                  entries.insert(entry).inserted else {
                supported = false
                return
            }
            profiles[fieldName] = FieldProfile(type: type, flags: integer(entry, "Ff"),
                                               maxLength: integer(entry, "MaxLen"),
                                               defaultValue: string(entry, "DV") ?? name(entry, "DV"))
        }
    }
}

private struct MarkupDocument {
    let document: PDFDocument
    let revision: String
    let allowed: Bool
    let fields: FlatFields
    let geometry: [PageGeometry]

    init(_ data: Data) throws {
        guard !data.isEmpty, data.count <= 24 * 1024 * 1024,
              let parsed = PDFDocument(data: data), !parsed.isEncrypted, !parsed.isLocked,
              (1...250).contains(parsed.pageCount), let catalog = parsed.documentRef?.catalog
        else { throw MarkupError.invalid }
        document = parsed
        revision = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        fields = FlatFields(catalog: catalog)
        var scan = PDFSafetyScan()
        var safe = parsed.allowsDocumentChanges && fields.supported && scan.permits(catalog)
        var pageGeometry: [PageGeometry] = []
        var widgetEntries: Set<CGPDFDictionaryRef> = []
        var annotationCount = 0
        for index in 0..<parsed.pageCount {
            guard let page = parsed.page(at: index), let raw = page.pageRef?.dictionary else {
                throw MarkupError.invalid
            }
            let annots = array(raw, "Annots")
            let count = annots.map(CGPDFArrayGetCount) ?? 0
            annotationCount += count
            guard annotationCount <= 512 else { throw MarkupError.invalid }
            let values = page.annotations
            guard count == values.count, object(raw, "Annots") == nil || annots != nil else {
                throw MarkupError.invalid
            }
            if let annots {
                for idx in 0..<count {
                    var annotation: CGPDFDictionaryRef?
                    guard CGPDFArrayGetDictionary(annots, idx, &annotation), let annotation,
                          name(annotation, "Subtype") == values[idx].type else { throw MarkupError.invalid }
                    switch values[idx].type {
                    case "Widget":
                        if !widgetEntries.insert(annotation).inserted || name(annotation, "FT") != "Tx" {
                            safe = false
                        }
                    case "Text", "FreeText": break
                    default: safe = false
                    }
                }
            }
            pageGeometry.append(PageGeometry(media: page.bounds(for: .mediaBox), crop: page.bounds(for: .cropBox),
                                             rotation: page.rotation, annotations: count))
        }
        allowed = safe && widgetEntries == fields.entries
        geometry = pageGeometry
    }

    func inventory() throws -> [MarkupObject] {
        try geometry.indices.flatMap { try items(on: $0) }
    }

    func items(on pageIndex: Int) throws -> [MarkupObject] {
        guard geometry.indices.contains(pageIndex), let page = document.page(at: pageIndex),
              let pageDict = page.pageRef?.dictionary else { throw MarkupError.invalid }
        let annotations = page.annotations
        guard !annotations.isEmpty else { return [] }
        guard let raw = array(pageDict, "Annots") else { throw MarkupError.invalid }
        return try annotations.enumerated().map { index, item in
            var itemDict: CGPDFDictionaryRef?
            guard CGPDFArrayGetDictionary(raw, index, &itemDict), let itemDict,
                  let subtype = name(itemDict, "Subtype") else { throw MarkupError.invalid }
            let flags = integer(itemDict, "F")
            var editable = allowed && flags.map({ $0 & 0x2E3 == 0 }) == true
            // Reject rich text, reply threads and stateful review annotations.
            if ["RC", "IRT", "State", "StateModel"].contains(where: { object(itemDict, $0) != nil }) {
                editable = false
            }
            let kind: MarkupKind
            let label: String
            let value: String
            switch subtype {
            case "Text", "FreeText":
                kind = subtype == "Text" ? .note : .freeText
                label = kind == .note ? "Note" : "Free text"
                value = item.contents ?? ""
                editable = editable && document.allowsCommenting
            case "Widget" where name(itemDict, "FT") == "Tx":
                kind = .textField
                label = item.fieldName ?? "Text field"
                value = item.widgetStringValue ?? ""
                // Only the ordinary Required and NoExport bits are within this profile.
                editable = editable && document.allowsFormFieldEntry && fields.entries.contains(itemDict) &&
                    integer(itemDict, "Ff").map({ $0 & ~6 == 0 }) == true
            default:
                kind = .other
                label = subtype == "Widget" ? (item.fieldName ?? "Form field") : subtype
                value = subtype == "Widget" ? (string(itemDict, "V") ?? name(itemDict, "V") ?? "") : (item.contents ?? "")
                editable = false
            }
            guard value.utf8.count <= 16_384, label.utf8.count <= 1024 else { throw MarkupError.invalid }
            return MarkupObject(pageIndex: pageIndex, annotationIndex: index, bounds: item.bounds,
                                kind: kind, label: label, value: value, writable: editable, revision: revision)
        }
    }
}

private func object(_ dict: CGPDFDictionaryRef, _ key: String) -> CGPDFObjectRef? {
    var result: CGPDFObjectRef?
    return CGPDFDictionaryGetObject(dict, key, &result) ? result : nil
}

private func dictionary(_ dict: CGPDFDictionaryRef, _ key: String) -> CGPDFDictionaryRef? {
    var result: CGPDFDictionaryRef?
    return CGPDFDictionaryGetDictionary(dict, key, &result) ? result : nil
}

private func array(_ dict: CGPDFDictionaryRef, _ key: String) -> CGPDFArrayRef? {
    var result: CGPDFArrayRef?
    return CGPDFDictionaryGetArray(dict, key, &result) ? result : nil
}

private func name(_ dict: CGPDFDictionaryRef, _ key: String) -> String? {
    var result: UnsafePointer<CChar>?
    guard CGPDFDictionaryGetName(dict, key, &result), let result, strnlen(result, 256) < 256 else { return nil }
    return String(validatingCString: result)
}

private func string(_ dict: CGPDFDictionaryRef, _ key: String) -> String? {
    var result: CGPDFStringRef?
    guard CGPDFDictionaryGetString(dict, key, &result), let result, CGPDFStringGetLength(result) <= 4096 else { return nil }
    return CGPDFStringCopyTextString(result) as String?
}

private func integer(_ dict: CGPDFDictionaryRef, _ key: String) -> Int? {
    guard object(dict, key) != nil else { return 0 }
    var result: CGPDFInteger = 0
    return CGPDFDictionaryGetInteger(dict, key, &result) ? result : nil
}

/// Traverse the reachable document graph, including indirect dictionaries and stream dictionaries.
/// Never decompress content. PDF page and annotation parent links naturally contain cycles.
private struct PDFSafetyScan {
    private var dictionaries: Set<CGPDFDictionaryRef> = []
    private var arrays: Set<CGPDFArrayRef> = []
    private var budget = 24_000
    private static let protectedKeys: Set<String> = [
        "XFA", "AA", "A", "OpenAction", "JS", "JavaScript", "CO", "Perms", "ByteRange",
        "SigFlags", "DocMDP", "FieldMDP", "UR3", "DSS", "Encrypt", "Collection", "EmbeddedFiles",
        "AF", "StructTreeRoot", "OCProperties", "OutputIntents", "Outlines", "Names"
    ]

    mutating func permits(_ root: CGPDFDictionaryRef) -> Bool {
        visit(root, depth: 0)
    }

    private mutating func visit(_ dict: CGPDFDictionaryRef, depth: Int) -> Bool {
        guard depth <= 32 else { return false }
        guard dictionaries.insert(dict).inserted else { return true }
        let count = CGPDFDictionaryGetCount(dict)
        guard count <= 512, budget >= count, name(dict, "FT") != "Sig",
              !["Sig", "DocTimeStamp"].contains(name(dict, "Type") ?? "") else { return false }
        budget -= count
        var children: [CGPDFObjectRef] = []
        var safe = true
        CGPDFDictionaryApplyBlock(dict, { key, child, _ in
            guard strnlen(key, 256) < 256, let field = String(validatingCString: key),
                  !Self.protectedKeys.contains(field) else { safe = false; return false }
            children.append(child)
            return true
        }, nil)
        guard safe else { return false }
        for child in children where !visitObject(child, depth: depth + 1) { return false }
        return true
    }

    private mutating func visitObject(_ item: CGPDFObjectRef, depth: Int) -> Bool {
        guard depth <= 32 else { return false }
        switch CGPDFObjectGetType(item) {
        case .dictionary:
            var value: CGPDFDictionaryRef?
            return CGPDFObjectGetValue(item, .dictionary, &value) && value.map { visit($0, depth: depth) } == true
        case .stream:
            var value: CGPDFStreamRef?
            guard CGPDFObjectGetValue(item, .stream, &value), let value, let dict = CGPDFStreamGetDictionary(value)
            else { return false }
            return visit(dict, depth: depth)
        case .array:
            var value: CGPDFArrayRef?
            guard CGPDFObjectGetValue(item, .array, &value), let value else { return false }
            guard arrays.insert(value).inserted else { return true }
            let count = CGPDFArrayGetCount(value)
            guard count <= 4096, budget >= count else { return false }
            budget -= count
            for i in 0..<count {
                var child: CGPDFObjectRef?
                guard CGPDFArrayGetObject(value, i, &child), let child, visitObject(child, depth: depth + 1)
                else { return false }
            }
            return true
        default: return true
        }
    }
}
