import CFolioPDF
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

extension ObjectPage {
    static func plainImageResources(in data: Data, pageIndex: Int) -> Bool {
        guard let provider = CGDataProvider(data: data as CFData), let doc = CGPDFDocument(provider),
              let page = doc.page(at: pageIndex + 1), var node = page.dictionary else { return false }
        var resources: CGPDFDictionaryRef?
        // Resources may be inherited from an ancestor in the PDF page tree.
        for _ in 0..<32 {
            if CGPDFDictionaryGetDictionary(node, "Resources", &resources) { break }
            var parent: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(node, "Parent", &parent), let parent else { return false }
            node = parent
        }
        var objects: CGPDFDictionaryRef?
        guard let resources, CGPDFDictionaryGetDictionary(resources, "XObject", &objects), let objects,
              CGPDFDictionaryGetCount(objects) <= 2048 else { return false }
        var safe = true, foundImage = false
        CGPDFDictionaryApplyBlock(objects, { _, item, _ in
            var stream: CGPDFStreamRef?
            guard CGPDFObjectGetValue(item, .stream, &stream), let stream,
                  let dict = CGPDFStreamGetDictionary(stream) else { return true }
            var name: UnsafePointer<CChar>?
            guard CGPDFDictionaryGetName(dict, "Subtype", &name), let name,
                  String(cString: name) == "Image" else { return true }
            foundImage = true
            var entry: CGPDFObjectRef?, stencil: CGPDFBoolean = 0, embeddedMask: CGPDFInteger = 0
            if CGPDFDictionaryGetObject(dict, "SMask", &entry) || CGPDFDictionaryGetObject(dict, "Mask", &entry)
                || (CGPDFDictionaryGetBoolean(dict, "ImageMask", &stencil) && stencil != 0)
                || (CGPDFDictionaryGetInteger(dict, "SMaskInData", &embeddedMask) && embeddedMask != 0) {
                safe = false
                return false
            }
            return true
        }, nil)
        return foundImage && safe
    }

    func replaceImage(_ data: Data, original: FPDF_PAGEOBJECT, index: Int) throws -> ExpectedEdit {
        let invalid = ObjectEditError("Choose one opaque JPEG or PNG, up to 16 MiB and 8 megapixels.")
        guard !data.isEmpty, data.count <= 16 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) == 1,
              let type = CGImageSourceGetType(source) as? String,
              [UTType.png.identifier, UTType.jpeg.identifier].contains(type),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = properties[kCGImagePropertyPixelWidth] as? Int,
              let h = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...8192).contains(w), (1...8192).contains(h), w * h <= 8_000_000 else { throw invalid }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(w, h)
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw invalid }
        let width = cgImage.width, height = cgImage.height
        guard width > 0, height > 0, width <= 8192, height <= 8192, width * height <= 8_000_000,
              let bitmap = api.FPDFBitmap_CreateEx(Int32(width), Int32(height), FPDFBitmap_BGRx, nil, 0) else {
            throw invalid
        }
        defer { api.FPDFBitmap_Destroy(bitmap) }
        let stride = Int(api.FPDFBitmap_GetStride(bitmap))
        guard let storage = api.FPDFBitmap_GetBuffer(bitmap), stride >= width * 4,
              let color = CGColorSpace(name: CGColorSpace.sRGB),
              let draw = CGContext(data: storage, width: width, height: height, bitsPerComponent: 8,
                                   bytesPerRow: stride, space: color,
                                   bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue
                                     | CGImageAlphaInfo.premultipliedFirst.rawValue) else { throw invalid }
        draw.setBlendMode(.copy)
        draw.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        draw.flush()
        let pixels = storage.assumingMemoryBound(to: UInt8.self)
        for y in 0..<height {
            for x in 0..<width where pixels[y * stride + x * 4 + 3] != 255 { throw invalid }
        }
        guard let digest = pixelDigest(bitmap, width: width, height: height) else { throw invalid }
        var matrix = FS_MATRIX()
        guard api.FPDFPageObj_GetMatrix(original, &matrix) != 0,
              let replacement = api.FPDFPageObj_NewImageObj(document) else { throw PDFObjects.verificationError }
        var owned = true
        defer { if owned { api.FPDFPageObj_Destroy(replacement) } }
        guard api.FPDFImageObj_SetBitmap(nil, 0, replacement, bitmap) != 0,
              api.FPDFPageObj_SetMatrix(replacement, &matrix) != 0,
              api.FPDFPage_RemoveObject(page, original) != 0 else { throw PDFObjects.verificationError }
        api.FPDFPageObj_Destroy(original)
        // Insert a fresh image in this slot. Mutating a cached image resource
        // can otherwise change the other uses of a shared XObject.
        owned = false
        guard api.FPDFPage_InsertObjectAtIndex(page, replacement, index) != 0 else {
            throw PDFObjects.verificationError
        }
        return .image(matrix, width, height, digest)
    }

    func pixelDigest(_ bitmap: FPDF_BITMAP, width: Int, height: Int) -> Data? {
        let format = api.FPDFBitmap_GetFormat(bitmap)
        let components: Int
        switch format {
        case FPDFBitmap_BGR: components = 3
        case FPDFBitmap_BGRx, FPDFBitmap_BGRA: components = 4
        default: return nil
        }
        let stride = Int(api.FPDFBitmap_GetStride(bitmap))
        guard stride >= width * components, let raw = api.FPDFBitmap_GetBuffer(bitmap) else { return nil }
        let base = raw.assumingMemoryBound(to: UInt8.self)
        var digest = SHA256()
        var row = Data(count: width * 3)
        for y in 0..<height {
            row.withUnsafeMutableBytes { bytes in
                let dest = bytes.bindMemory(to: UInt8.self)
                let src = base + y * stride
                for x in 0..<width {
                    dest[3*x] = src[components*x]
                    dest[3*x + 1] = src[components*x + 1]
                    dest[3*x + 2] = src[components*x + 2]
                }
            }
            digest.update(data: row)
        }
        return Data(digest.finalize())
    }
}
