import AppKit
import FolioCore
import PDFKit
import SwiftUI

enum CanvasZoom: String, CaseIterable {
    case fit = "Fit Page"
    case fitWidth = "Fit Width"
    case actual = "100%"
    case enlarged = "150%"
}

struct PDFCanvas: View {
    let document: PDFDocument
    @Binding var pageIndex: Int
    @Binding var zoom: CanvasZoom
    var editLineItem: (() -> Void)? = nil
    var elements: [ImportedElement] = []
    var selectedElementID: Int? = nil
    var selectedMarkupBounds: CGRect? = nil
    var selectElement: ((Int?) -> Void)? = nil
    var markupObjects: [MarkupObject] = []
    var selectedMarkupID: String?
    var selectMarkup: ((String) -> Void)?

    @State private var scrollViewport: CGSize = .zero
    private let margin: CGFloat = 20

    var body: some View {
        let count = document.pageCount
        let index = min(max(0, pageIndex), max(0, count - 1))
        GeometryReader { geometry in
            let viewport = scrollViewport.width > 0 && scrollViewport.height > 0
                ? CGSize(width: min(geometry.size.width, scrollViewport.width),
                         height: min(geometry.size.height, scrollViewport.height))
                : geometry.size
            if count > 0, let page = document.page(at: index),
               let size = displaySize(for: page, viewport: viewport) {
                ScrollViewReader { scroll in
                    ScrollView([.horizontal, .vertical]) {
                        PageDrawing(page: page, index: index, count: count,
                                    editLineItem: index == 0 ? editLineItem : nil,
                                    elements: elements, selectedID: selectedElementID,
                                    selectElement: selectElement, markupBounds: selectedMarkupBounds,
                                    markupObjects: markupObjects, selectedMarkupID: selectedMarkupID,
                                    selectMarkup: selectMarkup,
                                    reportViewport: { scrollViewport = $0 }) { newIndex in
                            pageIndex = min(max(0, newIndex), count - 1)
                        }
                        .frame(width: size.width, height: size.height)
                        .overlay {
                            Rectangle().strokeBorder(.black.opacity(0.13), lineWidth: 0.5)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                        .shadow(color: .black.opacity(0.16), radius: 3, y: 1)
                        .padding(margin)
                        .frame(minWidth: viewport.width, minHeight: viewport.height)
                        .id("page")
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    // A same-page edit also replaces the PDFKit page object. Keep the reader’s
                    // position through that replacement and reset only on actual navigation.
                    .onChange(of: index) {
                        scroll.scrollTo("page", anchor: .topLeading)
                    }
                }
            } else {
                Text("This page has no displayable area.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(FolioStyle.desk)
        .onChange(of: pageIndex, initial: true) {
            if pageIndex != index { pageIndex = index }
        }
        .onChange(of: count) {
            if pageIndex != index { pageIndex = index }
        }
    }

    private func displaySize(for page: PDFPage, viewport: CGSize) -> CGSize? {
        let box = page.bounds(for: .cropBox).applying(page.transform(for: .cropBox))
        guard box.width.isFinite, box.height.isFinite, box.width > 0, box.height > 0 else {
            return nil
        }
        let scale: CGFloat
        switch zoom {
        case .fit:
            scale = min(max(1, viewport.width - 2 * margin) / box.width,
                        max(1, viewport.height - 2 * margin) / box.height)
        case .fitWidth:
            scale = max(1, viewport.width - 2 * margin) / box.width
        case .actual:
            scale = 1
        case .enlarged:
            scale = 1.5
        }
        // A PDF can claim an enormous physical page. Bound the layout surface at every zoom.
        let boundedScale = min(scale, 16_384 / max(box.width, box.height))
        return CGSize(width: box.width * boundedScale, height: box.height * boundedScale)
    }
}

private struct PageDrawing: NSViewRepresentable {
    let page: PDFPage
    let index: Int
    let count: Int
    let editLineItem: (() -> Void)?
    let elements: [ImportedElement]
    let selectedID: Int?
    let selectElement: ((Int?) -> Void)?
    let markupBounds: CGRect?
    let markupObjects: [MarkupObject]
    let selectedMarkupID: String?
    let selectMarkup: ((String) -> Void)?
    let reportViewport: (CGSize) -> Void
    let selectPage: (Int) -> Void

    func makeNSView(context: Context) -> PassivePageView {
        let view = PassivePageView()
        view.focusRingType = .exterior
        view.clipsToBounds = true
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.staticText)
        view.setAccessibilityRoleDescription("PDF page")
        view.setAccessibilityIdentifier("document.page")
        return view
    }

    func updateNSView(_ view: PassivePageView, context: Context) {
        view.selectPage = selectPage
        view.reportViewport = reportViewport
        view.index = index
        view.count = count
        if view.page !== page {
            view.page = page
            view.needsDisplay = true
            view.needsLayout = true
        }
        view.setSampleEditAction(editLineItem)
        view.updateElements(elements, selectedID: selectedID, markupBounds: markupBounds, select: selectElement,
                            markups: markupObjects, selectedMarkupID: selectedMarkupID, selectMarkup: selectMarkup)
        view.updateAccessibility()
    }
}

/// Draw the page appearance without creating interactive PDF annotations, widgets, or URL handlers.
private final class PassivePageView: NSView {
    var page: PDFPage?
    var index = 0
    var count = 0
    var selectPage: ((Int) -> Void)?
    var reportViewport: ((CGSize) -> Void)?
    private weak var observedClip: NSClipView?
    private var reportedSize: CGSize = .zero
    private var rowTarget: SampleRowTarget?
    private enum TargetID: Hashable {
        case content(Int)
        case markup(String)
    }

    private struct Target {
        let id: TargetID
        let rect: CGRect
        let label: String
    }

    private var elements: [ImportedElement] = []
    private var markups: [MarkupObject] = []
    private var targets: [Target] = []
    private var pageActions: [NSAccessibilityCustomAction] = []
    private var targetPage = -1
    private var selected: TargetID?
    private var selectedBounds: CGRect?
    private var selectElement: ((Int?) -> Void)?
    private var selectMarkup: ((String) -> Void)?

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }
    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        NSBezierPath(rect: bounds).fill()
    }

    func setSampleEditAction(_ action: (() -> Void)?) {
        guard let action else {
            if let rowTarget {
                rowTarget.removeFromSuperview()
                self.rowTarget = nil
            }
            return
        }
        if let rowTarget {
            rowTarget.edit = action
            return
        }
        let target = SampleRowTarget()
        target.edit = action
        target.toolTip = "Double-click to edit line item (⌘E)"
        target.setAccessibilityElement(false)
        addSubview(target)
        rowTarget = target
        needsLayout = true
    }

    override func layout() {
        super.layout()
        observeViewport()
        rowTarget?.frame = viewRect(for: SampleQuote.editableRowBounds)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observeViewport()
    }

    // SwiftUI's proposed size can include space reserved by permanent macOS
    // scrollbars. The native clip rectangle is the usable page-fitting area.
    private func observeViewport() {
        let clip = enclosingScrollView?.contentView
        guard observedClip !== clip else { return }
        if let observedClip {
            NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: observedClip)
        }
        observedClip = clip
        guard let clip else { return }
        clip.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(clipResized),
                                               name: NSView.frameDidChangeNotification, object: clip)
        clipResized()
    }

    @objc private func clipResized() {
        guard let size = observedClip?.bounds.size, size.width > 0, size.height > 0, size != reportedSize else { return }
        reportedSize = size
        DispatchQueue.main.async { [weak self] in
            guard let self, reportedSize == size else { return }
            reportViewport?(size)
        }
    }

    private var pageToView: CGAffineTransform? {
        guard let page else { return nil }
        let transform = page.transform(for: .cropBox)
        let box = page.bounds(for: .cropBox).applying(transform)
        guard box.width.isFinite, box.height.isFinite, box.width > 0, box.height > 0 else { return nil }
        return transform
            .concatenating(.init(translationX: -box.minX, y: -box.minY))
            .concatenating(.init(scaleX: bounds.width / box.width, y: bounds.height / box.height))
    }

    private func viewRect(for pageRect: CGRect) -> CGRect {
        guard let pageToView else { return .zero }
        return pageRect.standardized.applying(pageToView)
    }

    func updateElements(_ objects: [ImportedElement], selectedID: Int?, markupBounds: CGRect?,
                        select: ((Int?) -> Void)?, markups: [MarkupObject],
                        selectedMarkupID: String?, selectMarkup: ((String) -> Void)?) {
        self.selectElement = select
        self.selectMarkup = selectMarkup
        if targetPage != index || elements != objects || self.markups != markups {
            elements = objects
            self.markups = markups
            targetPage = index
            // Page contents are painted first, then annotations over the contents.
            targets = objects.filter { $0.page == index }.map { element in
                let label = element.text.map { String($0.prefix(72)) } ?? element.kind.rawValue.capitalized
                return Target(id: .content(element.id), rect: element.bounds, label: label)
            }
            let annotations = page?.annotations ?? []
            targets += markups.compactMap { item in
                guard item.pageIndex == index, annotations.indices.contains(item.annotationIndex),
                      annotations[item.annotationIndex].shouldDisplay else { return nil }
                return Target(id: .markup(item.id), rect: item.bounds, label: item.label)
            }
        }
        let id = selectedMarkupID.map(TargetID.markup) ?? selectedID.map(TargetID.content)
        let rect = markupBounds ?? targets.first(where: { $0.id == id })?.rect
        if id != selected || rect != selectedBounds {
            selected = id
            selectedBounds = rect
            if let rect, !visibleRect.isEmpty {
                let area = viewRect(for: rect).insetBy(dx: -8, dy: -8)
                if !visibleRect.intersects(area) { scrollToVisible(area) }
            }
            needsDisplay = true
        }
    }

    // AppKit queries the getter when exporting actions to other processes.
    // Calling the inherited setter alone leaves the page's external AX action list empty.
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? { pageActions }

    func updateAccessibility() {
        var label = "Page \(index + 1) of \(count)"
        var help: [String] = []
        var actions: [NSAccessibilityCustomAction] = []
        if let selected, let target = targets.first(where: { $0.id == selected }) {
            label += ", selected \(target.label)"
        }
        if let edit = rowTarget?.edit {
            help.append("Press Command-E to edit the sample line item.")
            actions.append(NSAccessibilityCustomAction(name: "Edit line item") { edit(); return true })
        }
        if !targets.isEmpty {
            help.append("Use the Up and Down arrows to inspect elements. Option-click to cycle through overlapping elements.")
            for (title, step) in [("Select previous element", -1), ("Select next element", 1)] {
                actions.append(NSAccessibilityCustomAction(name: title) { [weak self] in
                    self?.stepSelection(by: step) ?? false
                })
            }
        }
        if count > 1 {
            help.append("Use the Left and Right arrows to change pages.")
            for (title, step) in [("Previous page", -1), ("Next page", 1)] where (0..<count).contains(index + step) {
                actions.append(NSAccessibilityCustomAction(name: title) { [weak self] in
                    guard let self else { return false }
                    selectPage?(index + step)
                    return true
                })
            }
        }
        setAccessibilityLabel(label)
        setAccessibilityHelp(help.joined(separator: " "))
        pageActions = actions
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(bounds.intersection(dirtyRect))
        guard let page else { return }
        let box = page.bounds(for: .cropBox).applying(page.transform(for: .cropBox))
        guard box.width.isFinite, box.height.isFinite, box.width > 0, box.height > 0 else { return }
        context.saveGState()
        context.scaleBy(x: bounds.width / box.width, y: bounds.height / box.height)
        page.draw(with: .cropBox, to: context)
        context.restoreGState()
        if let selectedBounds {
            let rect = viewRect(for: selectedBounds).insetBy(dx: -1, dy: -1)
            context.setStrokeColor(NSColor.white.cgColor)
            context.stroke(rect, width: 3)
            context.setStrokeColor(NSColor.selectedContentBackgroundColor.cgColor)
            context.stroke(rect, width: 1.5)
        }
    }

    override func accessibilityValue() -> Any? {
        guard let page, page.document?.allowsCopying == true else { return nil }
        return page.string
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard let selectElement, let pageToView else { return }
        let point = convert(event.locationInWindow, from: nil)
        let hits = targets.reversed().filter {
            $0.rect.standardized.applying(pageToView).insetBy(dx: -2, dy: -2).contains(point)
        }
        guard !hits.isEmpty else { selectElement(nil); return }
        // Prefer objects at the pointer to nearby bounding boxes. Preserve thin
        // targets in the overlap cycle even when a page-sized object is behind them.
        let exact = hits.filter {
            let box = $0.rect.standardized.applying(pageToView)
            // A hairline path can have a zero-width or zero-height bounding box.
            return box.contains(point) || min(box.width, box.height) <= 1
        }
        if event.modifierFlags.contains(.option) {
            let exactIDs = Set(exact.map(\.id))
            let ordered = exact + hits.filter { !exactIDs.contains($0.id) }
            let next = ordered.firstIndex(where: { $0.id == selected }).map { ($0 + 1) % ordered.count } ?? 0
            activate(ordered[next], reveal: false)
        } else if let first = exact.first ?? hits.first {
            activate(first, reveal: false)
        }
    }

    private func activate(_ target: Target, reveal: Bool) {
        switch target.id {
        case .content(let id): selectElement?(id)
        case .markup(let id): selectMarkup?(id)
        }
        if reveal {
            scrollToVisible(viewRect(for: target.rect).insetBy(dx: -8, dy: -8))
        }
    }

    @discardableResult
    private func stepSelection(by step: Int) -> Bool {
        guard !targets.isEmpty else { return false }
        let next = targets.firstIndex(where: { $0.id == selected }).map { $0 + step }
            ?? (step > 0 ? targets.startIndex : targets.count - 1)
        guard targets.indices.contains(next) else { return false }
        activate(targets[next], reveal: true)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .shift, .control, .option]).isEmpty else {
            super.keyDown(with: event)
            return
        }
        switch event.specialKey {
        case .leftArrow, .pageUp: selectPage?(index - 1)
        case .rightArrow, .pageDown: selectPage?(index + 1)
        case .home: selectPage?(0)
        case .end: selectPage?(max(0, count - 1))
        case .upArrow where selectElement != nil, .downArrow where selectElement != nil:
            if targets.isEmpty { super.keyDown(with: event) }
            else { stepSelection(by: event.specialKey == .downArrow ? 1 : -1) }
        case _ where event.keyCode == 53 && selectElement != nil: // Escape
            selectElement?(nil)
        default: super.keyDown(with: event)
        }
    }
}

/// Exists only over the app-authored sample row. Its bounds track the same
/// page scale as the vector drawing, including inside a zoomed scroll view.
private final class SampleRowTarget: NSView {
    var edit: (() -> Void)?

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(visibleRect, cursor: .pointingHand)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(superview)
        if event.clickCount == 2 { edit?() }
    }
}
