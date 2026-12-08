import AppKit
import Combine
import SwiftUI

/// Keeps toolbar actions attached to the document window that owns them.
@MainActor
final class DocumentWindowController: NSWindowController, NSToolbarDelegate, NSToolbarItemValidation {
    private enum Item {
        static let pages = NSToolbarItem.Identifier("folio.pages")
        static let open = NSToolbarItem.Identifier("folio.open")
        static let undo = NSToolbarItem.Identifier("folio.undo")
        static let redo = NSToolbarItem.Identifier("folio.redo")
        static let inspector = NSToolbarItem.Identifier("folio.inspector")
        static let export = NSToolbarItem.Identifier("folio.export")
    }

    private let model: Workspace
    private var observation: AnyCancellable?

    init(model: Workspace, title: String) {
        self.model = model
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1140, height: 760),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.title = title
        window.minSize = NSSize(width: 780, height: 510)
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.contentView = NSHostingView(rootView: DocumentWorkspace(model: model))

        let toolbar = NSToolbar(identifier: "folio.document")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbarStyle = .unified
        window.toolbar = toolbar
        refreshChrome()
        observation = model.objectWillChange.receive(on: RunLoop.main).sink { [weak self] in
            self?.refreshChrome()
        }
        shouldCascadeWindows = true
        shouldCloseDocument = true
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private func refreshChrome() {
        guard let window else { return }
        if window.subtitle != model.documentKind { window.subtitle = model.documentKind }
        window.toolbar?.validateVisibleItems()
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Item.pages, .flexibleSpace, Item.open, Item.undo, Item.redo, .space, Item.inspector, Item.export]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id)
        let symbol: String
        item.target = self
        switch id {
        case Item.pages:
            symbol = "sidebar.left"
            item.isNavigational = true
            item.label = "Pages"
            item.action = #selector(togglePages)
        case Item.open:
            symbol = "folder"
            item.label = "Open PDF"
            item.toolTip = "Open a PDF (⌘O)"
            item.action = #selector(NSDocumentController.openDocument(_:))
            item.target = NSDocumentController.shared
        case Item.undo, Item.redo:
            let undo = id == Item.undo
            symbol = undo ? "arrow.uturn.backward" : "arrow.uturn.forward"
            item.label = undo ? "Undo" : "Redo"
            item.toolTip = undo ? "Undo (⌘Z)" : "Redo (⇧⌘Z)"
            item.visibilityPriority = .low
            item.target = nil
            item.action = NSSelectorFromString(undo ? "undo:" : "redo:")
        case Item.inspector:
            symbol = "sidebar.right"
            item.label = "Inspector"
            item.action = #selector(toggleInspector)
        case Item.export:
            symbol = "square.and.arrow.up"
            item.label = "Export PDF…"
            item.title = "Export"
            item.toolTip = "Export a PDF copy (⌘S)"
            item.visibilityPriority = .high
            item.action = #selector(exportCopy)
            if #available(macOS 26, *) {
                item.style = .prominent
                item.backgroundTintColor = NSColor(FolioStyle.buttonTint)
            }
        default: return nil
        }
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: item.label)
        item.isBordered = true
        return item
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        switch item.itemIdentifier {
        case Item.pages:
            item.toolTip = model.sidebar ? "Hide pages (⌥⌘1)" : "Show pages (⌥⌘1)"
        case Item.inspector:
            item.toolTip = model.inspector ? "Hide inspector (⌥⌘2)" : "Show inspector (⌥⌘2)"
        case Item.export: return model.canExport && window?.attachedSheet == nil
        default: break
        }
        return window?.attachedSheet == nil
    }

    @objc private func togglePages() { model.sidebar.toggle() }
    @objc private func toggleInspector() { model.inspector.toggle() }
    @objc private func exportCopy() { model.owner?.exportCopy() }
}
