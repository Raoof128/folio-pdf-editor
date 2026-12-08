import Darwin
import Foundation
import PDFKit

public enum PDFFileError: LocalizedError {
    case invalid, encrypted, limit, exists

    public var errorDescription: String? {
        switch self {
        case .invalid: return "Choose a readable PDF document with at least one page."
        case .encrypted: return "Encrypted PDFs are outside this trial."
        case .limit: return "This trial accepts PDFs up to 24 MiB and 250 pages, with page edges up to 4,000 points."
        case .exists: return "Choose a new filename. A file already exists at this destination."
        }
    }
}

public struct PDFSnapshot {
    public let bytes: Data
    public let document: PDFDocument

    public init(bytes: Data) throws {
        guard bytes.count <= PDFFile.byteLimit else { throw PDFFileError.limit }
        guard bytes.prefix(1024).range(of: Data("%PDF-".utf8)) != nil,
              let pdf = PDFDocument(data: bytes) else { throw PDFFileError.invalid }
        guard !pdf.isEncrypted, !pdf.isLocked else { throw PDFFileError.encrypted }
        guard pdf.pageCount > 0 else { throw PDFFileError.invalid }
        guard pdf.pageCount <= 250 else { throw PDFFileError.limit }
        for i in 0..<pdf.pageCount {
            guard let page = pdf.page(at: i) else { throw PDFFileError.invalid }
            let box = page.bounds(for: .cropBox)
            guard box.origin.x.isFinite, box.origin.y.isFinite,
                  (1...4000).contains(box.width), (1...4000).contains(box.height) else {
                throw PDFFileError.limit
            }
        }
        self.bytes = bytes
        document = pdf
    }
}

public enum PDFFile {
    public static let byteLimit = 24 * 1024 * 1024

    public static func open(_ url: URL) throws -> PDFDocument {
        try load(url).document
    }

    public static func load(_ url: URL) throws -> PDFSnapshot {
        try PDFSnapshot(bytes: readBytes(url))
    }

    public static func readBytes(_ url: URL) throws -> Data {
        guard url.isFileURL else { throw PDFFileError.invalid }
        // Check the opened descriptor so a path change cannot bypass the size/type checks.
        let fd = Darwin.open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            throw PDFFileError.invalid
        }
        guard info.st_size <= byteLimit else { throw PDFFileError.limit }
        var bytes = Data()
        while let chunk = try file.read(upToCount: min(262_144, byteLimit + 1 - bytes.count)), !chunk.isEmpty {
            bytes.append(chunk)
            guard bytes.count <= byteLimit else { throw PDFFileError.limit }
        }
        return bytes
    }

    public static func exportNew(_ data: Data, to destination: URL, expectedPages: Int? = nil) throws {
        guard destination.isFileURL else { throw PDFFileError.invalid }
        let manager = FileManager.default
        let staging = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                      appropriateFor: destination, create: true)
        defer { try? manager.removeItem(at: staging) }
        let candidate = staging.appendingPathComponent("Candidate.pdf")
        try data.write(to: candidate)
        let reopened = try load(candidate)
        guard expectedPages.map({ reopened.document.pageCount == $0 }) ?? true,
              reopened.bytes == data else { throw PDFFileError.invalid }
        // Same-volume exclusive rename publishes the verified file and never replaces a collision.
        guard renamex_np(candidate.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            if errno == EEXIST { throw PDFFileError.exists }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}
