import AppKit
import FolioCore
import FolioIO
import FolioObjects
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

typealias ImportedElement = PDFElement

/// Each request opens independent input bytes. Serialize work across document windows.
private actor ObjectWorker {
    static let shared = ObjectWorker()

    func inspect(_ bytes: Data, page: Int) throws -> [PDFElement] {
        try Task.checkCancellation()
        return try PDFObjects.inspect(bytes, page: page)
    }

    func allowsTextCopy(_ bytes: Data) -> Bool {
        PDFObjects.allowsTextReconstruction(bytes)
    }

    func inspectMarkup(_ bytes: Data, page: Int) throws -> [MarkupObject] {
        try Task.checkCancellation()
        return try MarkupObjects.inspect(bytes, pageIndex: page)
    }

    func changeMarkup(_ value: String, element: MarkupObject, bytes: Data) throws -> Data {
        try Task.checkCancellation()
        return try MarkupObjects.apply(value, to: element, in: bytes)
    }

    func apply(_ change: PDFObjectEdit, to element: PDFElement, bytes: Data) throws -> Data {
        try Task.checkCancellation()
        return try PDFObjects.apply(change, to: element, in: bytes)
    }
}

@MainActor
final class ImportedWorkspace: ObservableObject {
    @Published private(set) var elements: [PDFElement] = []
    @Published private(set) var markupObjects: [MarkupObject] = []
    @Published private(set) var markupUnavailableReason: String?
    @Published var selectedID: Int? {
        didSet { if selectedID != nil, selectedMarkupID != nil { selectedMarkupID = nil } }
    }
    @Published var selectedMarkupID: String? {
        didSet { if selectedMarkupID != nil, selectedID != nil { selectedID = nil } }
    }
    var selectedMarkupBounds: CGRect? {
        markupObjects.first(where: { $0.id == selectedMarkupID })?.bounds
    }
    private var allowsReconstruction: Bool?
    @Published private(set) var unavailableReason: String?
    @Published private(set) var inspecting = false
    private enum Job {
        case edit, recognition(page: Int)
    }
    @Published private var activeJob: Job?
    var applying: Bool { activeJob != nil }
    var progressLabel: String? {
        switch activeJob {
        case .edit: "Applying change…"
        case .recognition(let page): "Recognizing page \(page + 1)…"
        case nil: inspecting ? "Reading page…" : nil
        }
    }
    private(set) var ocrReviewPageNumber: Int?
    @Published var ocrReview: String? {
        didSet { if ocrReview == nil { ocrReviewPageNumber = nil } }
    }
    @Published var message: String?
    var isBusy: Bool { inspecting || applying }
    var offersTextRecognition: Bool { allowsReconstruction == true && snapshot.document.allowsCopying }
    var canRecognizeText: Bool { !isBusy && offersTextRecognition }
    private(set) var hasWorkingRevision = false
    private(set) var snapshot: PDFSnapshot
    private weak var host: Workspace?
    private(set) var pageIndex = -1
    private var inspection: Task<Void, Never>?
    private var job: Task<Void, Never>?
    private var inspectionID = UUID()
    private var revisionID = UUID()

    init(snapshot: PDFSnapshot, host: Workspace) {
        self.snapshot = snapshot
        self.host = host
    }

    func close() {
        inspection?.cancel()
        job?.cancel()
        host = nil
    }

    func showPage(_ page: Int, selecting id: Int? = nil, markupIndex: Int? = nil, refresh: Bool = false) {
        guard page != pageIndex || refresh else { return }
        if page != pageIndex {
            pageIndex = page
            selectedID = nil
            selectedMarkupID = nil
            elements = []
            markupObjects = []
            elementDrafts = [:]
            annotationDrafts = [:]
        }
        unavailableReason = nil
        markupUnavailableReason = nil
        inspection?.cancel()
        let token = UUID()
        inspectionID = token
        inspecting = true
        let bytes = snapshot.bytes
        let cachedPermission = allowsReconstruction
        inspection = Task { [weak self] in
            var objects: [PDFElement] = []
            var markups: [MarkupObject] = []
            var objectError: String?
            var markupError: String?
            do { objects = try await ObjectWorker.shared.inspect(bytes, page: page) }
            catch { objectError = error.localizedDescription }
            do { markups = try await ObjectWorker.shared.inspectMarkup(bytes, page: page) }
            catch { markupError = error.localizedDescription }
            guard !Task.isCancelled else { return }
            let permission: Bool
            if let cachedPermission { permission = cachedPermission }
            else { permission = await ObjectWorker.shared.allowsTextCopy(bytes) }
            guard let self, self.inspectionID == token, !Task.isCancelled else { return }
            self.elements = objects
            self.markupObjects = markups
            self.allowsReconstruction = permission
            self.markupUnavailableReason = markupError
            self.unavailableReason = markups.contains(where: \.writable) ? nil : objectError
            self.selectedID = objects.first(where: { $0.id == id })?.id
            self.selectedMarkupID = markups.first(where: { $0.annotationIndex == markupIndex })?.id
            self.inspecting = false
        }
    }

    func replaceText(_ text: String) { apply(.replaceText(text), named: "Replace text") }
    func transform(dx: Double, dy: Double, scale: Double) {
        apply(.transform(dx: dx, dy: dy, scale: scale), named: "Transform element")
    }
    func setFillColor(red: UInt8, green: UInt8, blue: UInt8) {
        apply(.fillColor(red: red, green: green, blue: blue), named: "Change fill")
    }
    func chooseReplacementImage() {
        guard let window = host?.owner?.windowControllers.first?.window,
              let selection = selectedID, !isBusy else { return }
        let token = revisionID
        let sheetPage = pageIndex
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.prompt = "Replace image"
        panel.beginSheetModal(for: window) { [weak self] result in
            guard result == .OK, let url = panel.url, let self, self.revisionID == token,
                  self.pageIndex == sheetPage, self.selectedID == selection else { return }
            do { self.apply(.replaceImage(try PDFFile.readBytes(url)), named: "Replace image") }
            catch { self.message = error.localizedDescription }
        }
    }

    private func apply(_ change: PDFObjectEdit, named name: String) {
        guard !isBusy, let selectedID,
              let element = elements.first(where: { $0.id == selectedID }),
              unavailableReason == nil else { return }
        runEdit(named: name, page: element.page, objectID: selectedID, markupIndex: nil) { source in
            try await ObjectWorker.shared.apply(change, to: element, bytes: source)
        }
    }

    func changeMarkup(_ value: String) {
        guard !isBusy, let selectedMarkupID, let element = markupObjects.first(where: { $0.id == selectedMarkupID }),
              element.writable, value != element.value else { return }
        runEdit(named: "Edit " + element.label, page: element.pageIndex, objectID: nil,
                markupIndex: element.annotationIndex) { source in
            try await ObjectWorker.shared.changeMarkup(value, element: element, bytes: source)
        }
    }

    private func runEdit(named name: String, page: Int, objectID: Int?, markupIndex: Int?,
                         operation: @escaping @Sendable (Data) async throws -> Data) {
        let token = revisionID
        let source = snapshot
        activeJob = .edit
        job = Task { [weak self] in
            do {
                let candidate = try await operation(source.bytes)
                guard let self, !Task.isCancelled, self.revisionID == token, self.host != nil else { return }
                let next = try PDFSnapshot(bytes: candidate)
                guard next.document.pageCount == source.document.pageCount else { throw PDFFileError.invalid }
                self.activeJob = nil
                self.install(next, at: page, selecting: objectID, markupIndex: markupIndex, named: name,
                             displaying: self.pageIndex)
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.activeJob = nil
                self.message = error.localizedDescription
            }
        }
    }

    private func install(_ next: PDFSnapshot, at page: Int, selecting id: Int?, markupIndex: Int?, named name: String,
                         displaying visiblePage: Int? = nil) {
        guard let host, let owner = host.owner else { return }
        job?.cancel()
        activeJob = nil
        let previous = snapshot
        owner.detachForEditing()
        hasWorkingRevision = true
        if let undo = owner.undoManager {
            let bytesPerRevision = max(1, max(previous.bytes.count, next.bytes.count))
            let budgetedLevels = max(1, 48 * 1024 * 1024 / bytesPerRevision)
            undo.levelsOfUndo = min(undo.levelsOfUndo, budgetedLevels)
        }
        owner.undoManager?.registerUndo(withTarget: self) { target in
            target.install(previous, at: page, selecting: id, markupIndex: markupIndex, named: name)
        }
        owner.undoManager?.setActionName(name)
        revisionID = UUID()
        allowsReconstruction = nil
        snapshot = next
        host.pdf = next.document
        let destination = visiblePage ?? page
        let selection = destination == page ? id : selectedID
        let annotation = destination == page ? markupIndex :
            markupObjects.first(where: { $0.id == selectedMarkupID })?.annotationIndex
        elementDrafts = [:]
        annotationDrafts = [:]
        host.page = destination
        if owner.undoManager?.isUndoing == true { host.status = "Edit undone" }
        else if owner.undoManager?.isRedoing == true { host.status = "Edit redone" }
        else { host.status = "Edit applied" }
        showPage(destination, selecting: selection, markupIndex: annotation, refresh: true)
    }

    func recognizeText() {
        guard canRecognizeText else { return }
        let token = revisionID
        let page = pageIndex
        activeJob = .recognition(page: page)
        let bytes = snapshot.bytes
        job = Task { [weak self] in
            do {
                let text = try await Task.detached(priority: .userInitiated) {
                    try PageRecognition.recognize(bytes: bytes, page: page)
                }.value
                guard let self, !Task.isCancelled else { return }
                self.activeJob = nil
                guard self.revisionID == token else { return }
                self.ocrReviewPageNumber = page + 1
                self.ocrReview = text
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.activeJob = nil
                self.message = error.localizedDescription
            }
        }
    }

    func makeTextCopy(_ text: String) throws {
        guard ocrReview != nil, let pageNumber = ocrReviewPageNumber else { throw RecognitionError.page }
        let copy = try PDFSnapshot(bytes: PageRecognition.textCopy(text))
        let name = URL(fileURLWithPath: host?.filename ?? "Document").deletingPathExtension().lastPathComponent
        FolioDocument.openCopy(copy, name: name + " – Page \(pageNumber) text.pdf")
        ocrReview = nil
    }

    // Keep unapplied controls when browsing other objects on the same page or
    // closing the inspector. A new page/revision starts from its own PDF data.
    private var elementDrafts: [Int: ElementDraft] = [:]
    private var annotationDrafts: [String: AnnotationDraft] = [:]

    func draft(for element: PDFElement) -> ElementDraft {
        if let draft = elementDrafts[element.id], draft.source == element { return draft }
        let draft = ElementDraft(element: element)
        elementDrafts[element.id] = draft
        return draft
    }

    func draft(for annotation: MarkupObject) -> AnnotationDraft {
        if let draft = annotationDrafts[annotation.id] { return draft }
        let draft = AnnotationDraft(value: annotation.value)
        annotationDrafts[annotation.id] = draft
        return draft
    }
}
