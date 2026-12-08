import AppKit
import FolioCore
import FolioObjects

@main
@MainActor
enum FolioApp {
    static func main() {
        if CommandLine.arguments.dropFirst().contains("--check-engine") {
            do {
                let bytes = try SampleQuote.standard.pdfData()
                let objects = try PDFObjects.inspect(bytes, page: 0)
                guard objects.contains(where: { $0.kind == .text }) else {
                    throw SampleQuoteError.rendering
                }
                print("Bundled PDF engine opened the sample and found text objects.")
                return
            } catch {
                FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                exit(1)
            }
        }
        let application = NSApplication.shared
        let delegate = AppDelegate()
        // Install the controller before AppKit asks for its shared instance.
        let controller = TrialDocuments()
        application.setActivationPolicy(.regular)
        application.delegate = delegate
        application.mainMenu = delegate.makeMenu()
        withExtendedLifetime((delegate, controller)) { application.run() }
    }
}

final class TrialDocuments: NSDocumentController {
    override func noteNewRecentDocumentURL(_ url: URL) {}
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private var current: FolioDocument? {
        NSDocumentController.shared.currentDocument as? FolioDocument
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { false }
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { true }
    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        sample(nil)
        return true
    }

    @objc func sample(_ sender: Any?) {
        let doc = FolioDocument()
        doc.fileType = "com.adobe.pdf"
        NSDocumentController.shared.addDocument(doc)
        doc.makeWindowControllers()
        doc.showWindows()
    }
    @objc func exportPDF(_ sender: Any?) { current?.exportCopy() }
    @objc func editItem(_ sender: Any?) { current?.workspace.editing = true }
    @objc func togglePages(_ sender: Any?) { current?.workspace.sidebar.toggle() }
    @objc func toggleInspector(_ sender: Any?) { current?.workspace.inspector.toggle() }

    @objc func previousPage(_ sender: Any?) {
        guard let model = current?.workspace, model.page > 0 else { return }
        model.page -= 1
    }
    @objc func nextPage(_ sender: Any?) {
        guard let model = current?.workspace, model.page + 1 < (model.pdf?.pageCount ?? 0) else { return }
        model.page += 1
    }
    @objc func goToPage(_ sender: Any?) { current?.workspace.choosingPage = true }
    @objc func selectZoom(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String else { return }
        if let zoom = CanvasZoom(rawValue: value) { current?.workspace.zoom = zoom }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let model = current?.workspace
        let available = model != nil && current?.windowForSheet?.attachedSheet == nil
        switch item.action {
        case #selector(exportPDF): return available && model?.canExport == true
        case #selector(editItem): return available && model?.quote != nil && model?.editing == false
        case #selector(togglePages):
            item.title = model?.sidebar == true ? "Hide Pages" : "Show Pages"
        case #selector(toggleInspector):
            item.title = model?.inspector == true ? "Hide Inspector" : "Show Inspector"
        case #selector(previousPage): return available && (model?.page ?? 0) > 0
        case #selector(nextPage): return available && (model?.page ?? 0) + 1 < (model?.pdf?.pageCount ?? 0)
        case #selector(goToPage): return available && (model?.pdf?.pageCount ?? 0) > 1
        case #selector(selectZoom):
            item.state = model?.zoom.rawValue == item.representedObject as? String ? .on : .off
        default: return true
        }
        return available
    }

    func makeMenu() -> NSMenu {
        let bar = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let heading = bar.addItem(withTitle: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            heading.submenu = menu
            return menu
        }
        func item(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String = "",
                  _ target: AnyObject? = nil, _ modifiers: NSEvent.ModifierFlags = .command) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.target = target
            item.keyEquivalentModifierMask = modifiers
        }
        let app = submenu("Folio")
        item(app, "About Folio", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        app.addItem(.separator())
        item(app, "Hide Folio", #selector(NSApplication.hide(_:)), "h")
        item(app, "Quit Folio", #selector(NSApplication.terminate(_:)), "q")
        let file = submenu("File")
        item(file, "New Sample Quotation", #selector(sample), "n", self)
        item(file, "Open PDF…", #selector(NSDocumentController.openDocument(_:)), "o", NSDocumentController.shared)
        file.addItem(.separator())
        item(file, "Export PDF Copy…", #selector(exportPDF), "s", self)
        item(file, "Close Window", #selector(NSWindow.performClose(_:)), "w")
        let edit = submenu("Edit")
        item(edit, "Undo", NSSelectorFromString("undo:"), "z")
        item(edit, "Redo", NSSelectorFromString("redo:"), "z", nil, [.command, .shift])
        edit.addItem(.separator())
        item(edit, "Cut", #selector(NSText.cut(_:)), "x")
        item(edit, "Copy", #selector(NSText.copy(_:)), "c")
        item(edit, "Paste", #selector(NSText.paste(_:)), "v")
        item(edit, "Select All", #selector(NSText.selectAll(_:)), "a")
        edit.addItem(.separator())
        item(edit, "Edit Sample Line Item…", #selector(editItem), "e", self)
        let view = submenu("View")
        item(view, "Toggle Pages", #selector(togglePages), "1", self, [.command, .option])
        item(view, "Toggle Inspector", #selector(toggleInspector), "2", self, [.command, .option])
        view.addItem(.separator())
        item(view, "Previous Page", #selector(previousPage), "[", self)
        item(view, "Next Page", #selector(nextPage), "]", self)
        item(view, "Go to Page…", #selector(goToPage), "l", self)
        view.addItem(.separator())
        let zoomMenu = NSMenu(title: "Zoom")
        view.addItem(withTitle: "Zoom", action: nil, keyEquivalent: "").submenu = zoomMenu
        for zoom in CanvasZoom.allCases {
            let shortcut: String = switch zoom {
            case .fit: "0"
            case .fitWidth: "2"
            case .actual: "1"
            case .enlarged: ""
            }
            let zoomItem = zoomMenu.addItem(withTitle: zoom.rawValue, action: #selector(selectZoom),
                                            keyEquivalent: shortcut)
            zoomItem.target = self
            zoomItem.representedObject = zoom.rawValue
        }
        let win = submenu("Window")
        item(win, "Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
        item(win, "Bring All to Front", #selector(NSApplication.arrangeInFront(_:)))
        NSApp.windowsMenu = win
        return bar
    }
}
