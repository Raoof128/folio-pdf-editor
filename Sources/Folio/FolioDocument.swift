import AppKit
import Combine
import FolioCore
import FolioIO
import PDFKit
import os
import SwiftUI
import UniformTypeIdentifiers

struct SampleRevision {
    let quote: SampleQuote
    let bytes: Data
    let document: PDFDocument

    init(_ quote: SampleQuote) throws {
        self.quote = quote
        bytes = try quote.pdfData()
        guard let document = PDFDocument(data: bytes) else { throw SampleQuoteError.rendering }
        self.document = document
    }
}

@MainActor
final class Workspace: ObservableObject {
    @Published private(set) var lastExportURL: URL?
    @Published var pdf: PDFDocument? {
        didSet { if oldValue !== pdf { lastExportURL = nil } }
    }

    func didExport(to url: URL) {
        lastExportURL = url
        status = "Exported " + url.lastPathComponent
        AccessibilityNotification.Announcement(status).post()
    }
    @Published var revision: SampleRevision?
    var quote: SampleQuote? { revision?.quote }
    @Published var filename = SampleQuote.title
    @Published var page = 0 {
        didSet { if page != oldValue { imported?.showPage(page) } }
    }
    private var importedObserver: AnyCancellable?
    @Published var imported: ImportedWorkspace? {
        didSet {
            oldValue?.close()
            importedObserver = imported?.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        }
    }
    var canExport: Bool {
        if revision != nil { return true }
        guard let imported, !imported.applying else { return false }
        return imported.hasWorkingRevision || (!imported.inspecting && imported.unavailableReason == nil)
    }
    var documentKind: String {
        if quote != nil { return "Sample quotation" }
        return imported?.unavailableReason == nil ? "Imported PDF" : "Read-only page"
    }
    @Published var zoom: CanvasZoom = .fit
    @Published var sidebar = true
    @Published var inspector = true
    @Published var editing = false
    @Published var choosingPage = false
    @Published var compactPages = false
    @Published var status = ""
    weak var owner: FolioDocument?

    func correct(description: String, amount: String) throws {
        guard let quote else { throw PDFFileError.invalid }
        let updated = try quote.correcting(description: description, amount: amount)
        guard updated != quote else { return }
        replace(with: try SampleRevision(updated))
    }

    private func replace(with next: SampleRevision) {
        guard let prior = revision else { return }
        owner?.undoManager?.registerUndo(withTarget: self) { target in
            target.replace(with: prior)
        }
        owner?.undoManager?.setActionName("Edit line item")
        pdf = next.document
        revision = next
        page = 0
        status = next.quote == .standard ? "Original sample" : "Sample updated"
    }
}

@objc(FolioDocument)
final class FolioDocument: NSDocument {
    private(set) lazy var workspace = Workspace()
    // AppKit can deliver reads off the main thread. Hand the completed document
    // to the UI without sharing mutable selection or window state.
    nonisolated private let openedSnapshot = OSAllocatedUnfairLock(
        uncheckedState: Optional<(PDFSnapshot, String)>.none
    )
    override class var autosavesInPlace: Bool { false }
    override class var autosavesDrafts: Bool { false }
    override var autosavingFileType: String? { nil }
    override var displayName: String! {
        get { fileURL?.lastPathComponent ?? workspace.filename }
        set { super.displayName = newValue }
    }

    override func read(from url: URL, ofType typeName: String) throws {
        let pdf = try PDFFile.load(url)
        openedSnapshot.withLockUnchecked { $0 = (pdf, url.lastPathComponent) }
        Task { @MainActor in self.displayOpenedSnapshot() }
    }

    private func displayOpenedSnapshot() {
        let pending = openedSnapshot.withLockUnchecked { state in
            defer { state = nil }
            return state
        }
        guard let (snapshot, name) = pending else { return }
        install(snapshot, name: name)
    }

    private func install(_ snapshot: PDFSnapshot, name: String) {
        workspace.revision = nil
        workspace.pdf = snapshot.document
        workspace.filename = name
        workspace.page = 0
        let imported = ImportedWorkspace(snapshot: snapshot, host: workspace)
        workspace.imported = imported
        imported.showPage(0)
        workspace.status = ""
    }

    // The first object edit detaches the working document from the source URL.
    // Subsequent NSDocument close/save operations must ask for a new destination.
    func detachForEditing() {
        guard fileURL != nil else { return }
        fileURL = nil
        windowControllers.forEach { $0.synchronizeWindowTitleWithDocumentName() }
    }

    static func openCopy(_ snapshot: PDFSnapshot, name: String) {
        let doc = FolioDocument()
        doc.fileType = UTType.pdf.identifier
        doc.install(snapshot, name: name)
        NSDocumentController.shared.addDocument(doc)
        doc.makeWindowControllers()
        doc.showWindows()
        doc.updateChangeCount(.changeDone)
        doc.workspace.status = "New text copy"
    }

    override func close() {
        workspace.imported?.close()
        super.close()
    }

    override func makeWindowControllers() {
        workspace.owner = self
        displayOpenedSnapshot()
        if workspace.pdf == nil {
            do {
                let original = try SampleRevision(.standard)
                workspace.revision = original
                workspace.pdf = original.document
                workspace.status = "Original sample"
            } catch {
                workspace.status = error.localizedDescription
            }
        }
        if let bytes = workspace.imported?.snapshot.bytes.count {
            undoManager?.levelsOfUndo = min(20, max(1, 48 * 1024 * 1024 / max(bytes, 1)))
        } else { undoManager?.levelsOfUndo = 20 }
        let controller = DocumentWindowController(model: workspace, title: displayName)
        addWindowController(controller)
    }

    func exportCopy() {
        guard workspace.canExport, let window = windowControllers.first?.window,
              window.attachedSheet == nil else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = workspace.quote != nil ? SampleQuote.number + " - Harbour House.pdf" :
            URL(fileURLWithPath: workspace.filename).deletingPathExtension().lastPathComponent + " – edited.pdf"
        panel.prompt = "Export"
        panel.message = "Choose a new filename for this PDF."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            do { try self.writeCopy(to: url) }
            catch { self.presentError(error) }
        }
    }

    // AppKit may request a save when closing an edited document. Use the same
    // create-only export path for that request and reject every automatic write.
    override func save(to url: URL, ofType typeName: String, for operation: NSDocument.SaveOperationType,
                       completionHandler: @escaping (Error?) -> Void) {
        guard [.saveOperation, .saveAsOperation, .saveToOperation].contains(operation),
              workspace.pdf != nil, fileURL == nil else {
            completionHandler(CocoaError(.fileWriteNoPermission))
            return
        }
        do {
            try writeCopy(to: url)
            completionHandler(nil)
        } catch { completionHandler(error) }
    }

    override func writableTypes(for saveOperation: NSDocument.SaveOperationType) -> [String] {
        fileURL == nil ? [UTType.pdf.identifier] : []
    }

    private func writeCopy(to url: URL) throws {
        guard let bytes = workspace.revision?.bytes ?? workspace.imported?.snapshot.bytes,
              let pages = workspace.pdf?.pageCount, workspace.imported?.applying != true else {
            throw CocoaError(.fileWriteNoPermission)
        }
        try PDFFile.exportNew(bytes, to: url, expectedPages: pages)
        updateChangeCount(.changeCleared)
        workspace.didExport(to: url)
    }
}
