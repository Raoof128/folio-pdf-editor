// Run Trial/run-check.sh objects OUTPUT_JSON from the checkout, using a new report path.
import CoreGraphics
import CryptoKit
import FolioObjects
import Foundation
import PDFKit

struct FailedCheck: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

func digest(_ bytes: Data) -> String {
    SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
}

struct PageRaster {
    let bytes: Data
    let width: Int
    let height: Int
    let transform: CGAffineTransform

    init(_ document: CGPDFDocument, page index: Int) throws {
        guard let page = document.page(at: index + 1) else { throw FailedCheck("Quartz could not open the requested page.") }
        let rotated = (page.rotationAngle / 90) % 2 != 0
        let box = page.getBoxRect(.cropBox)
        let size = rotated ? CGSize(width: box.height, height: box.width) : box.size
        let scale = 650 / max(size.width, size.height)
        width = max(1, Int((size.width * scale).rounded()))
        height = max(1, Int((size.height * scale).rounded()))
        let dest = CGRect(x: 0,y: 0,width: width,height: height)
        transform = page.getDrawingTransform(.cropBox, rect: dest, rotate: 0, preserveAspectRatio: false)
        guard let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                 bytesPerRow: 4*width, space: CGColorSpaceCreateDeviceRGB(),
                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw FailedCheck("Quartz raster allocation failed.") }
        cg.setFillColor(gray: 1, alpha: 1)
        cg.fill(dest)
        cg.concatenate(transform)
        cg.drawPDFPage(page)
        guard let pixels = cg.data else { throw FailedCheck("Quartz returned no pixels.") }
        bytes = Data(bytes: pixels, count: 4*width*height)
    }

    func difference(from original: PageRaster, in region: CGRect) throws -> (inside: Int, outside: Int) {
        guard original.width == width, original.height == height else { throw FailedCheck("Page dimensions changed.") }
        let device = region.applying(transform)
        let target = CGRect(x: device.minX, y: CGFloat(height) - device.maxY, width: device.width,
                            height: device.height).insetBy(dx: -4, dy: -4)
        var inside = 0, outside = 0
        bytes.withUnsafeBytes { next in original.bytes.withUnsafeBytes { prev in
            let lhs = next.bindMemory(to: UInt8.self), rhs = prev.bindMemory(to: UInt8.self)
            for y in 0..<height {
                for x in 0..<width {
                    let i = (y * width + x) * 4
                    if abs(Int(lhs[i]) - Int(rhs[i])) > 4 || abs(Int(lhs[i+1]) - Int(rhs[i+1])) > 4
                        || abs(Int(lhs[i+2]) - Int(rhs[i+2])) > 4 {
                        if target.contains(CGPoint(x: x, y: y)) { inside += 1 } else { outside += 1 }
                    }
                }
            }
        } }
        return (inside,outside)
    }
}

struct CaseResult: Codable {
    let fixture: String
    var sourceSHA256: String?
    var candidateSHA256: String?
    var status = "not attempted"
    var operation: String?
    var targetKind: String?
    var objectIndex: Int?
    var pageOneObjects: [String:Int]?
    var changedTargetPixels: Int?
    var changedSurroundingPixels: Int?
    var identicalOtherPages: Int?
    var reason: String?
}
struct Report: Codable {
    let engine: String
    let system: String
    let method: String
    let totals: [String:Int]
    let cases: [CaseResult]
}

func fixtureEdit(_ family: String, _ items: [PDFElement]) throws -> (PDFElement,PDFObjectEdit,String) {
    let item: PDFElement?
    let edit: PDFObjectEdit
    let name: String
    switch family {
    case "alpha":
        item = items.first { $0.canSetFillColor }
        edit = .fillColor(red: 210, green: 42, blue: 70); name = "change filled vector color"
    case "raster", "mixed":
        item = items.first { $0.kind == .image && $0.canTransform }
        edit = .transform(dx: 12, dy: 6, scale: 1); name = "move existing raster image"
    case "xobject":
        item = items.first { $0.kind == .group && $0.canTransform }
        edit = .transform(dx: 12, dy: 6, scale: 1); name = "move form XObject instance"
    case "font", "cjk":
        item = items.last { $0.kind == .text && $0.canTransform }
        edit = .transform(dx: 12, dy: 6, scale: 1); name = "move existing language sample"
    case "quote", "columns", "table", "rotation", "outline":
        let values = ["quote": ("Total AUD","Total AUD 72.50"), "columns": ("Delivery note","Delivery date"),
                      "table": ("Item 01","Item 99"), "rotation": ("Orientation anchor","Orientation study"),
                      "outline": ("Section 1","Section A")]
        let (original, next) = values[family]!
        item = items.first { $0.canReplaceText && $0.text?.contains(original) == true }
        edit = .replaceText(next); name = "replace existing text"
    default:
        item = items.first { $0.canReplaceText }
        edit = .replaceText("Trial revision"); name = "replace document heading"
    }
    guard let item else { throw FailedCheck("The fixture has no eligible target for: " + name) }
    return (item,edit,name)
}

func inspect(_ file: URL) -> CaseResult {
    let stem = file.deletingPathExtension().lastPathComponent
    var record = CaseResult(fixture: stem)
    do {
        let data = try Data(contentsOf: file)
        record.sourceSHA256 = digest(data)
        record.status = "declined"
        let elements = try PDFObjects.inspect(data, page: 0)
        record.pageOneObjects = Dictionary(grouping: elements, by: { $0.kind.rawValue }).mapValues(\.count)
        let (object, edit, name) = try fixtureEdit(String(stem.split(separator: "-")[0]), elements)
        record.operation = name; record.targetKind = object.kind.rawValue; record.objectIndex = object.id
        let result = try PDFObjects.apply(edit, to: object, in: data)
        record.candidateSHA256 = digest(result)
        record.status = "verification failed"
        guard let provider = CGDataProvider(data: result as CFData), let output = CGPDFDocument(provider),
              let inputProvider = CGDataProvider(data: data as CFData), let input = CGPDFDocument(inputProvider),
              output.numberOfPages == input.numberOfPages,
              let revised = try PDFObjects.inspect(result, page: 0).first(where: { $0.id == object.id }) else {
            throw FailedCheck("The independent reopen or page count check failed.")
        }
        let originalPDF = PDFDocument(data: data), resultPDF = PDFDocument(data: result)
        guard let originalPDF, let resultPDF else { throw FailedCheck("PDFKit reopen failed.") }
        guard originalPDF.outlineRoot?.numberOfChildren == resultPDF.outlineRoot?.numberOfChildren else {
            throw FailedCheck("Outline count changed.")
        }
        if case let .replaceText(text) = edit {
            let after = resultPDF.page(at: 0)?.string ?? ""
            guard after.contains(text), let previous = object.text,
                  originalPDF.page(at: 0)?.string?.contains(previous) == true,
                  !after.contains(previous) else { throw FailedCheck("The independent text change check failed.") }
        }
        for index in 0..<input.numberOfPages {
            let previous = originalPDF.page(at: index)?.annotations ?? []
            let current = resultPDF.page(at: index)?.annotations ?? []
            guard previous.count == current.count,
                  zip(previous,current).allSatisfy({ $0.type == $1.type && $0.bounds == $1.bounds && $0.contents == $1.contents })
            else { throw FailedCheck("Annotation count, bounds, subtype or content changed.") }
        }
        let originalPage = try PageRaster(input, page: 0), outputPage = try PageRaster(output, page: 0)
        let diff = try outputPage.difference(from: originalPage, in: object.bounds.union(revised.bounds))
        record.changedTargetPixels = diff.inside; record.changedSurroundingPixels = diff.outside
        var identical = 0
        for index in 1..<input.numberOfPages {
            let a = try PageRaster(input, page: index), b = try PageRaster(output, page: index)
            guard a.width == b.width, a.height == b.height, a.bytes == b.bytes else {
                throw FailedCheck("A different page changed in the independent renderer.")
            }
            identical += 1
        }
        record.identicalOtherPages = identical
        guard diff.inside > 0, diff.outside == 0 else {
            throw FailedCheck("The rendered edit must change target pixels and keep surrounding pixels within tolerance.")
        }
        record.status = "verified edit"
    } catch {
        record.reason = error.localizedDescription
    }
    return record
}

do {
    guard CommandLine.arguments.count == 3 else { throw FailedCheck("Usage: check-object-edits FIXTURE_DIRECTORY OUTPUT_JSON") }
    let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension.lowercased() == "pdf" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    let results = files.map(inspect)
    let summary = Dictionary(grouping: results, by: \.status).mapValues(\.count)
    let report = Report(engine: "PDFium chromium/8193 arm64, V8 and XFA disabled",
                        system: ProcessInfo.processInfo.operatingSystemVersionString,
                        method: "One predetermined page-one object edit per eligible synthetic file. PDFium reopens and checks the edited object. PDFKit checks text replacements, annotation summaries and outline counts. Quartz renders every page at 650 pixels on the longest edge. An RGB difference greater than four levels counts as changed. The changed area is the union of the old and new object bounds with four pixels of antialiasing tolerance. Untouched pages must have identical raster bytes. Language samples test movement only. This audit does not test image-only text recognition or language authoring.",
                        totals: summary, cases: results)
    let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
    try encoder.encode(report).write(to: URL(fileURLWithPath: CommandLine.arguments[2]), options: .withoutOverwriting)
    print(summary)
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
