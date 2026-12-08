import AppKit
import FolioCore
import PDFKit
import SwiftUI

enum FolioStyle {
    static let desk = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.17, green: 0.18, blue: 0.18, alpha: 1)
            : NSColor(srgbRed: 0.88, green: 0.89, blue: 0.88, alpha: 1)
    })
    static let buttonTint = Color(red: 0.07, green: 0.36, blue: 0.32)

    static let accent = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.40, green: 0.82, blue: 0.75, alpha: 1)
            : NSColor(srgbRed: 0.06, green: 0.38, blue: 0.34, alpha: 1)
    })
}

struct DocumentWorkspace: View {
    @ObservedObject var model: Workspace

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                let narrow = geometry.size.width < 920
                HStack(spacing: 0) {
                    if model.sidebar, let pdf = model.pdf,
                       let bytes = model.imported?.snapshot.bytes ?? model.revision?.bytes {
                        PageNavigator(model: model, document: pdf, bytes: bytes, narrow: narrow)
                            .id(ObjectIdentifier(pdf))
                            .frame(width: narrow ? 124 : 162)
                        Divider()
                    }
                    if let pdf = model.pdf {
                        PDFCanvas(document: pdf, pageIndex: $model.page, zoom: $model.zoom,
                                  editLineItem: model.quote == nil ? nil : { model.editing = true },
                                  elements: model.imported?.elements ?? [],
                                  selectedElementID: model.imported?.selectedID,
                                  selectedMarkupBounds: model.imported?.selectedMarkupBounds,
                                  selectElement: model.imported.map { imported in
                                      { id in
                                          imported.selectedMarkupID = nil
                                          imported.selectedID = id
                                          if id != nil { model.inspector = true }
                                      }
                                  },
                                  markupObjects: model.imported?.markupObjects ?? [],
                                  selectedMarkupID: model.imported?.selectedMarkupID,
                                  selectMarkup: model.imported.map { imported in
                                      { id in
                                          imported.selectedMarkupID = id
                                          model.inspector = true
                                      }
                                  })
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ContentUnavailableView("Unable to display this PDF", systemImage: "doc",
                                               description: Text(model.status))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if model.inspector {
                        Divider()
                        if let imported = model.imported {
                            ImportedInspector(model: imported).frame(width: narrow ? 248 : 286)
                        } else {
                            QuoteInspector(model: model).frame(width: narrow ? 244 : 266)
                        }
                    }
                }
            }
            Divider()
            footer
        }
        .tint(FolioStyle.accent)
        .sheet(isPresented: $model.editing) {
            if let quote = model.quote { LineItemSheet(model: model, quote: quote) }
        }
        .sheet(isPresented: Binding(get: { model.imported?.ocrReview != nil },
                                    set: { if !$0 { model.imported?.ocrReview = nil } })) {
            if let imported = model.imported, let text = imported.ocrReview {
                OCRReview(model: imported, text: text)
            }
        }
        .alert("Document edit", isPresented: Binding(get: { model.imported?.message != nil },
                                                     set: { if !$0 { model.imported?.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.imported?.message ?? "") }
        .dropDestination(for: URL.self) { urls, _ in
            guard urls.count == 1, let url = urls.first, url.isFileURL,
                  url.pathExtension.lowercased() == "pdf" else { return false }
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
                if let error { NSApp.presentError(error) }
            }
            return true
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let url = model.lastExportURL {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } label: {
                    Label("Exported " + url.lastPathComponent, systemImage: "checkmark.circle")
                        .lineLimit(1).truncationMode(.middle)
                }
                .help("Show the exported PDF in Finder")
                .accessibilityHint("Shows the exported copy in Finder")
            } else {
                Label(model.status.isEmpty ? "Original file" : model.status,
                      systemImage: model.imported?.unavailableReason == nil ? "doc.text" : "lock")
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            let count = model.pdf?.pageCount ?? 0
            Button { model.page -= 1 } label: { Image(systemName: "chevron.left") }
                .disabled(model.page <= 0).accessibilityLabel("Previous page")
            Button {
                model.choosingPage = true
            } label: {
                HStack(spacing: 4) {
                    Text(count > 0 ? "Page \(model.page + 1) of \(count)" : "No pages").monospacedDigit()
                    Image(systemName: "chevron.down").imageScale(.small)
                }
            }
            .disabled(count < 2)
            .accessibilityHint("Go to a page by number")
            .help("Go to Page (⌘L)")
            .popover(isPresented: $model.choosingPage) {
                PageJump(model: model, count: count)
            }
            Button { model.page += 1 } label: { Image(systemName: "chevron.right") }
                .disabled(model.page + 1 >= count).accessibilityLabel("Next page")
            Divider().frame(height: 14)
            Picker("Zoom", selection: $model.zoom) {
                ForEach(CanvasZoom.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
            }
            .labelsHidden().fixedSize()
        }
        .font(.callout)
        .foregroundStyle(.primary)
        .controlSize(.small)
        .buttonStyle(.borderless)
        .padding(.horizontal, 16).frame(height: 34)
        .background(.bar)
    }
}

private struct PageJump: View {
    @ObservedObject var model: Workspace
    let count: Int
    @State private var input: String
    @FocusState private var focused: Bool

    init(model: Workspace, count: Int) {
        self.model = model
        self.count = count
        _input = State(initialValue: String(model.page + 1))
    }

    var body: some View {
        let number = Int(input.trimmingCharacters(in: .whitespaces))
        let valid = number.map { $0 > 0 && $0 <= count } ?? false
        VStack(alignment: .leading, spacing: 10) {
            Text("Go to page").font(.headline)
            HStack {
                TextField("Page number", text: $input)
                    .accessibilityLabel("Page number")
                    .textFieldStyle(.roundedBorder).focused($focused)
                    .frame(width: 56)
                Text("of \(count)").foregroundStyle(.secondary)
                Spacer(minLength: 10)
                Button("Go") {
                    guard let number, valid else { return }
                    model.page = number - 1
                    model.choosingPage = false
                }
                .disabled(!valid).keyboardShortcut(.defaultAction)
            }
        }
        .padding(14).frame(width: 185)
        .onAppear { focused = true }
        .onExitCommand { model.choosingPage = false }
    }
}
