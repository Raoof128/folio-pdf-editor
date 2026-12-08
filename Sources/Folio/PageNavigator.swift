import PDFKit
import SwiftUI

struct PageNavigator: View {
    @ObservedObject var model: Workspace
    let document: PDFDocument
    let narrow: Bool
    @State private var previews: ThumbnailRenderer

    init(model: Workspace, document: PDFDocument, bytes: Data, narrow: Bool) {
        self.model = model
        self.document = document
        self.narrow = narrow
        _previews = State(initialValue: ThumbnailRenderer(bytes: bytes))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Pages").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                Button {
                    model.compactPages.toggle()
                } label: {
                    Image(systemName: model.compactPages ? "rectangle.grid.1x2" : "list.bullet")
                        .frame(width: 25, height: 25)
                }
                .buttonStyle(.borderless)
                .help(model.compactPages ? "Show page thumbnails" : "Show compact page list")
                .accessibilityLabel(model.compactPages ? "Show page thumbnails" : "Show compact page list")
            }
            .padding(.leading, 14).padding(.trailing, 8).frame(height: 43)

            ScrollViewReader { reader in
                List(selection: Binding<Int?>(get: { model.page }, set: { value in
                    if let value, (0..<document.pageCount).contains(value) { model.page = value }
                })) {
                    ForEach(0..<document.pageCount, id: \.self) { index in
                        let title = pageTitle(at: index)
                        VStack(alignment: .leading, spacing: 6) {
                            if !model.compactPages {
                                PageThumbnail(renderer: previews, index: index)
                                    .frame(height: narrow ? 92 : 113)
                                    .frame(maxWidth: .infinity)
                                    .padding(.top, 3)
                            }
                            HStack(alignment: .firstTextBaseline, spacing: 7) {
                                if model.quote != nil {
                                    Text(String(index + 1))
                                        .monospacedDigit().foregroundStyle(.secondary)
                                }
                                Text(verbatim: title)
                                    .lineLimit(narrow ? 2 : 1)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .font(.system(size: 12, weight: index == model.page ? .semibold : .regular))
                        }
                        .padding(.vertical, model.compactPages ? 4 : 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(model.quote == nil ? title : "Page \(index + 1), \(title)")
                        .help(title)
                        .tag(index).id(index)
                    }
                }
                .listStyle(.sidebar)
                .accessibilityLabel("Pages")
                .scrollContentBackground(.hidden)
                .onChange(of: model.page) { _, page in reader.scrollTo(page) }
                .onAppear { reader.scrollTo(model.page) }
            }
        }
        .background(.bar)
    }

    private func pageTitle(at index: Int) -> String {
        let sampleSections = ["Quotation", "Scope of work", "Terms"]
        if model.quote != nil, sampleSections.indices.contains(index) { return sampleSections[index] }
        return "Page \(index + 1)"
    }
}

private struct PageThumbnail: View {
    let renderer: ThumbnailRenderer
    let index: Int
    @State private var preview: CGImage?

    var body: some View {
        Group {
            if let preview {
                Image(decorative: preview, scale: 2).resizable().interpolation(.high).scaledToFit()
                    .shadow(color: .black.opacity(0.2), radius: 1.5, y: 1)
            } else {
                Image(systemName: "doc").foregroundStyle(.tertiary)
            }
        }
        .accessibilityHidden(true)
        .task(id: index) {
            let image = await renderer.preview(at: index)
            if !Task.isCancelled { preview = image }
        }
    }
}

// Give the thumbnail worker its own PDFKit instance so page drawing never
// competes with the main-thread document for access to the same PDFPage.
private actor ThumbnailRenderer {
    private let bytes: Data
    private var document: PDFDocument?
    private let images = NSCache<NSNumber, CGImage>()

    init(bytes: Data) {
        self.bytes = bytes
        images.countLimit = 32
    }

    func preview(at index: Int) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let key = NSNumber(value: index)
        if let cached = images.object(forKey: key) { return cached }
        if document == nil { document = PDFDocument(data: bytes) }
        guard let page = document?.page(at: index) else { return nil }
        let thumb = page.thumbnail(of: CGSize(width: 240, height: 250), for: .cropBox)
        guard let image = thumb.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        images.setObject(image, forKey: key)
        return image
    }
}
