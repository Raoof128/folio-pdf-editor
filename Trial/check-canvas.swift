// From the checkout, run Trial/check-canvas.sh. All windows stay offscreen.
import AppKit
import FolioCore
import FolioObjects
import PDFKit
import SwiftUI

private struct CheckFailure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

private enum Selection: Equatable {
    case content(Int), markup(String)
}

@MainActor
private final class CanvasModel: ObservableObject {
    @Published var document: PDFDocument
    @Published var page = 0
    @Published var zoom: CanvasZoom = .fit
    @Published var selection: Selection?
    let elements: [PDFElement]
    let markups: [MarkupObject]

    init(_ bytes: Data, inspect: Bool = false) throws {
        guard let pdf = PDFDocument(data: bytes) else { throw CheckFailure("Fixture PDF could not open") }
        document = pdf
        elements = inspect ? try PDFObjects.inspect(bytes, page: 0) : []
        markups = inspect ? try MarkupObjects.inspect(bytes, pageIndex: 0) : []
    }
}

private struct CanvasHost: View {
    @ObservedObject var model: CanvasModel

    var body: some View {
        let contentID: Int? = if case .content(let id) = model.selection { id } else { nil }
        let markupID: String? = if case .markup(let id) = model.selection { id } else { nil }
        PDFCanvas(document: model.document, pageIndex: $model.page, zoom: $model.zoom,
                  elements: model.elements, selectedElementID: contentID,
                  selectedMarkupBounds: model.markups.first { $0.id == markupID }?.bounds,
                  selectElement: { model.selection = $0.map(Selection.content) },
                  markupObjects: model.markups, selectedMarkupID: markupID,
                  selectMarkup: { model.selection = .markup($0) })
    }
}

@MainActor
private func findPageView(in view: NSView) -> NSView? {
    if view.accessibilityIdentifier() == "document.page" { return view }
    return view.subviews.lazy.compactMap { findPageView(in: $0) }.first
}

@MainActor
private func settle(_ view: NSView) {
    view.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
    view.layoutSubtreeIfNeeded()
}

@MainActor
private func withCanvas(_ model: CanvasModel, perform: (NSView, NSScrollView) throws -> Void) throws {
    let frame = CGRect(x: -9000, y: -9000, width: 390, height: 360)
    let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.isExcludedFromWindowsMenu = true
    let host = NSHostingView(rootView: CanvasHost(model: model))
    window.contentView = host
    window.setFrameOrigin(frame.origin)
    window.orderBack(nil)
    defer { window.orderOut(nil) }
    settle(host)
    guard let view = findPageView(in: host), let scroll = view.enclosingScrollView else {
        throw CheckFailure("The hosted PDF page or its native scroll view was missing")
    }
    try perform(view, scroll)
}

@MainActor
private func click(_ point: CGPoint, in view: NSView, modifiers: NSEvent.ModifierFlags = []) throws {
    guard let window = view.window,
          let event = NSEvent.mouseEvent(with: .leftMouseDown, location: view.convert(point, to: nil),
                                         modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber,
                                         context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else {
        throw CheckFailure("Could not create a window-local mouse event")
    }
    view.mouseDown(with: event)
    settle(view)
}

@MainActor
private func checkOverlap(_ source: Data, rotation: Int) throws {
    guard let authored = PDFDocument(data: source), let page = authored.page(at: 0) else {
        throw CheckFailure("Could not load annotation-02.pdf")
    }
    page.setBounds(page.bounds(for: .mediaBox).insetBy(dx: 9, dy: 13), for: .cropBox)
    page.rotation = rotation
    guard let bytes = authored.dataRepresentation() else { throw CheckFailure("Could not serialize the rotated fixture") }
    let model = try CanvasModel(bytes, inspect: true)
    guard let quartz = model.document.page(at: 0)?.pageRef, quartz.rotationAngle == rotation,
          quartz.getBoxRect(.cropBox).origin != .zero,
          let highlight = model.markups.first(where: { $0.label == "Highlight" }),
          let text = model.elements.first(where: { $0.text?.contains("Review this paragraph") == true }) else {
        throw CheckFailure("The rotated fixture needs an offset crop and a highlight over its original text")
    }
    let overlap = highlight.bounds.intersection(text.bounds)
    guard !overlap.isEmpty else { throw CheckFailure("The highlight and text no longer overlap") }
    try withCanvas(model) { view, _ in
        // Quartz supplies an independent reference for the drawn point on the page.
        let drawing = quartz.getDrawingTransform(.cropBox, rect: view.bounds, rotate: 0, preserveAspectRatio: true)
        let location = CGPoint(x: overlap.midX, y: overlap.midY).applying(drawing)
        try click(location, in: view)
        guard model.selection == .markup(highlight.id) else { throw CheckFailure("Click missed the highlight at \(rotation)°") }
        try click(location, in: view, modifiers: [.option])
        guard model.selection == .content(text.id) else { throw CheckFailure("Option-click missed the text at \(rotation)°") }
        try click(location, in: view, modifiers: [.option])
        guard model.selection == .markup(highlight.id) else { throw CheckFailure("Overlap cycle did not wrap at \(rotation)°") }
        guard let window = view.window, window.firstResponder === view,
              let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                         windowNumber: window.windowNumber, context: nil, characters: "\u{f700}",
                                         charactersIgnoringModifiers: "\u{f700}", isARepeat: false, keyCode: 126) else {
            throw CheckFailure("The clicked page did not receive keyboard focus")
        }
        window.firstResponder?.keyDown(with: key)
        settle(view)
        guard model.selection == .content(text.id),
              let next = view.accessibilityCustomActions()?.first(where: { $0.name == "Select next element" }),
              next.handler?() == true else { throw CheckFailure("Keyboard or accessibility traversal failed") }
        settle(view)
        guard model.selection == .markup(highlight.id), view.accessibilityLabel()?.contains(highlight.label) == true else {
            throw CheckFailure("The next-element action did not expose the selected highlight")
        }
    }
    print("Passed highlight and text selection at \(rotation)° with an offset crop")
}

@MainActor
private func checkScrolling() throws {
    let model = try CanvasModel(SampleQuote.standard.pdfData())
    model.zoom = .enlarged
    let edit = try SampleQuote.standard.correcting(description: "Design review", amount: "1425")
    guard let revised = PDFDocument(data: try edit.pdfData()) else { throw CheckFailure("Could not open the edited sample") }
    try withCanvas(model) { view, scroll in
        let clip = scroll.contentView
        guard scroll.scrollerStyle == .legacy, let content = scroll.documentView,
              content.bounds.width > clip.bounds.width + 85,
              content.bounds.height > clip.bounds.height + 250 else {
            throw CheckFailure("The enlarged fixture must overflow in both directions with visible scrollbars")
        }
        clip.scroll(to: CGPoint(x: 85, y: 250))
        scroll.reflectScrolledClipView(clip)
        settle(view)
        let origin = clip.bounds.origin
        guard origin.x > 50 && origin.y > 100 else { throw CheckFailure("The initial scroll did not reach the sample interior") }
        model.document = revised
        settle(view)
        guard abs(clip.bounds.minX - origin.x) < 1 && abs(clip.bounds.minY - origin.y) < 1 else {
            throw CheckFailure("A same-page revision reset the scroll position")
        }
        model.page = 1
        settle(view)
        let top = content.isFlipped ? content.bounds.minY : content.bounds.maxY - clip.bounds.height
        guard view.accessibilityLabel()?.hasPrefix("Page 2 of ") == true,
              abs(clip.bounds.minX - content.bounds.minX) < 2 && abs(clip.bounds.minY - top) < 2 else {
            throw CheckFailure("Navigating to the next page did not reset to its top leading edge")
        }
        model.zoom = .fitWidth
        settle(view)
        guard abs(content.bounds.width - clip.bounds.width) < 2,
              view.bounds.width >= clip.bounds.width * 0.8 else {
            throw CheckFailure("Fit Width missed the width available between the native scrollbars")
        }
    }
    print("Passed same-page scroll preservation, new-page positioning, and Fit Width with legacy scrollbars")
}

@main @MainActor
private enum CheckCanvas {
    static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        do {
            let fixture = URL(fileURLWithPath: "Trial/Fixtures/annotation-02.pdf")
            let bytes = try Data(contentsOf: fixture)
            for rotation in [0, 90, 180, 270] { try checkOverlap(bytes, rotation: rotation) }
            try checkScrolling()
        } catch {
            FileHandle.standardError.write(Data("Canvas regression failed: \(error)\n".utf8))
            exit(1)
        }
    }
}
