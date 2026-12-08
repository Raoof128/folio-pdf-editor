import AppKit
import FolioCore
import SwiftUI

struct ImportedInspector: View {
    @ObservedObject var model: ImportedWorkspace
    @State private var query = ""

    private enum Entry: Hashable {
        case content(Int)
        case markup(String)
    }

    private var total: Int { model.elements.count + model.markupObjects.count }
    private var filter: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var selection: Binding<Entry?> {
        Binding {
            if let id = model.selectedMarkupID { return .markup(id) }
            return model.selectedID.map(Entry.content)
        } set: { value in
            switch value {
            case .content(let id): model.selectedID = id
            case .markup(let id): model.selectedMarkupID = id
            case nil:
                // A filtered-out row can still own an unapplied draft in the detail pane.
                guard filter.isEmpty else { return }
                model.selectedID = nil
                model.selectedMarkupID = nil
            }
        }
    }

    var body: some View {
        let content = filter.isEmpty ? model.elements : model.elements.filter {
            $0.kindName.localizedCaseInsensitiveContains(filter) ||
                ($0.text ?? $0.listName).localizedCaseInsensitiveContains(filter)
        }
        let markups = filter.isEmpty ? model.markupObjects : model.markupObjects.filter {
            $0.label.localizedCaseInsensitiveContains(filter) || $0.value.localizedCaseInsensitiveContains(filter) ||
                $0.kind.displayName.localizedCaseInsensitiveContains(filter)
        }
        let matches = content.count + markups.count

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "square.stack.3d.up").foregroundStyle(FolioStyle.accent)
                    .accessibilityHidden(true)
                Text("Page elements").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                if !model.inspecting && (model.unavailableReason == nil || total > 0) {
                    Text(filter.isEmpty ? "\(total)" : "\(matches) / \(total)")
                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        .accessibilityLabel(filter.isEmpty
                            ? "\(total) \(total == 1 ? "element" : "elements")"
                            : "\(matches) matching \(matches == 1 ? "element" : "elements") of \(total)")
                }
            }
            .padding(.horizontal, 16).frame(height: 44)
            Divider()
            if let progress = model.progressLabel {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    Text(progress).font(.callout)
                }
                .padding(.horizontal, 16).frame(minHeight: 34)
                .accessibilityElement(children: .combine)
            }
            if total >= 8 || !query.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("Filter elements", text: $query).textFieldStyle(.plain)
                        .accessibilityLabel("Filter page elements")
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.borderless).accessibilityLabel("Clear element filter")
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(.background, in: RoundedRectangle(cornerRadius: 5))
                .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.separator, lineWidth: 1)
                        .allowsHitTesting(false) }
                .padding(.horizontal, 12).padding(.vertical, 7)
            }
            if total > 0 {
                if matches > 0 {
                    elementList(content: content, markups: markups)
                        .disabled(model.isBusy)
                } else {
                    Text("No matching elements").foregroundStyle(.secondary)
                        .font(.callout).padding(.horizontal, 16).padding(.vertical, 12)
                }
                Divider()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // A focused AppKit field editor must switch buffers when its PDF object changes.
                    if let id = model.selectedMarkupID, let item = model.markupObjects.first(where: { $0.id == id }) {
                        let draft = model.draft(for: item)
                        MarkupControls(model: model, item: item, draft: draft)
                            .id(ObjectIdentifier(draft))
                    } else if let id = model.selectedID, let element = model.elements.first(where: { $0.id == id }) {
                        let draft = model.draft(for: element)
                        ElementControls(model: model, element: element, draft: draft)
                            .id(ObjectIdentifier(draft))
                    } else if total == 0 && !model.isBusy {
                        Label(model.unavailableReason == nil ? "No selectable elements" : "Read only",
                              systemImage: model.unavailableReason == nil ? "square.dashed" : "lock")
                            .font(.headline).accessibilityAddTraits(.isHeader)
                    } else if total > 0 {
                        Text("Select an element on the page or in the list.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    if let reason = model.unavailableReason ?? model.markupUnavailableReason {
                        Text(reason).font(.callout).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            .disabled(model.isBusy)
            if model.offersTextRecognition {
                Divider()
                Button {
                    model.recognizeText()
                } label: {
                    Label("Recognize page text…", systemImage: "text.viewfinder")
                }
                .disabled(!model.canRecognizeText)
                .help("Recognize printed text on this page and review a separate text copy.")
                .padding(.horizontal, 16).padding(.vertical, 10)
            }
        }
        .onChange(of: model.pageIndex) { query = "" }
        .onChange(of: selection.wrappedValue) { _, selected in
            guard !filter.isEmpty else { return }
            switch selected {
            case .content(let id) where !content.contains(where: { $0.id == id }): query = ""
            case .markup(let id) where !markups.contains(where: { $0.id == id }): query = ""
            default: break
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.regularMaterial)
    }

    private func elementList(content: [ImportedElement], markups: [MarkupObject]) -> some View {
        ScrollViewReader { proxy in
            List(selection: selection) {
                if markups.isEmpty {
                    contentRows(content)
                } else if !content.isEmpty {
                    Section("Page content") { contentRows(content) }
                }
                if !markups.isEmpty {
                    Section("Annotations and forms") {
                        ForEach(markups) { item in
                            entryRow(item.label, symbol: item.kind == .textField ? "textbox" : "note.text")
                                .tag(Entry.markup(item.id)).id(Entry.markup(item.id))
                        }
                    }
                }
            }
            .listStyle(.plain)
            .accessibilityLabel("Elements on this page")
            .frame(height: min(164, CGFloat(content.count + markups.count) * 27 + (markups.isEmpty ? 8 : 48)))
            .onChange(of: selection.wrappedValue, initial: true) {
                if let id = selection.wrappedValue { proxy.scrollTo(id) }
            }
            .onChange(of: filter) {
                if filter.isEmpty, let id = selection.wrappedValue { proxy.scrollTo(id) }
            }
        }
    }

    private func contentRows(_ content: [ImportedElement]) -> some View {
        ForEach(content) { item in
            entryRow(item.listName, symbol: item.symbol)
                .tag(Entry.content(item.id)).id(Entry.content(item.id))
        }
    }

    private func entryRow(_ name: String, symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).frame(width: 16).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(verbatim: name).lineLimit(1)
        }
        .help(name)
    }
}

@Observable
final class AnnotationDraft {
    var value: String
    init(value: String) { self.value = value }
}

@Observable
final class ElementDraft {
    let source: ImportedElement
    var text: String
    var horizontal = "0"
    var vertical = "0"
    var percent = "100"
    var fill: Color

    init(element: ImportedElement) {
        source = element
        text = element.text ?? ""
        if let rgb = element.fillRGB, rgb.count == 3 {
            fill = Color(.sRGB, red: Double(rgb[0]) / 255, green: Double(rgb[1]) / 255, blue: Double(rgb[2]) / 255)
        } else {
            fill = .clear
        }
    }
}

private extension MarkupKind {
    var displayName: String {
        switch self {
        case .textField: "Text field"
        case .note: "Note"
        case .freeText: "Free-text annotation"
        case .other: "Annotation"
        }
    }
}

private struct MarkupControls: View {
    @ObservedObject var model: ImportedWorkspace
    let item: MarkupObject
    @Bindable var draft: AnnotationDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: item.label).font(.headline).accessibilityAddTraits(.isHeader)
            if item.label.caseInsensitiveCompare(item.kind.displayName) != .orderedSame {
                Text(item.kind.displayName).font(.callout).foregroundStyle(.secondary)
            }
            if item.writable && model.markupUnavailableReason == nil {
                let fieldName = item.kind == .textField ? "Field value" : "Annotation text"
                Text(fieldName).font(.callout)
                TextField(fieldName, text: $draft.value, axis: .vertical)
                    .labelsHidden().accessibilityLabel(fieldName)
                    .textFieldStyle(.roundedBorder).lineLimit(1...5)
                    .onSubmit { if draft.value != item.value { model.changeMarkup(draft.value) } }
                Button("Apply changes") { model.changeMarkup(draft.value) }
                    .disabled(draft.value == item.value)
            } else {
                if !item.value.isEmpty {
                    Text(verbatim: item.value).textSelection(.enabled)
                }
                Label("View only", systemImage: "lock")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

private struct ElementControls: View {
    @ObservedObject var model: ImportedWorkspace
    let element: ImportedElement
    @Bindable var draft: ElementDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(element.kindName, systemImage: element.symbol)
                .font(.headline).accessibilityAddTraits(.isHeader)
            if element.canReplaceText {
                Text("Replacement text").font(.callout)
                TextField("Replacement text", text: $draft.text, axis: .vertical)
                    .labelsHidden().accessibilityLabel("Replacement text").textFieldStyle(.roundedBorder)
                    .lineLimit(1...4).onSubmit(applyText)
                if let name = element.fontName, !name.isEmpty {
                    Text(verbatim: name).font(.caption.monospaced()).foregroundStyle(.secondary)
                        .accessibilityLabel("Font, \(name)")
                }
                if let textError { validationMessage(textError) }
                Button("Apply text", action: applyText)
                    .disabled(draft.text == element.text || textError != nil)
            } else if element.kind == .text, let text = element.text, !text.isEmpty {
                Text(verbatim: text).textSelection(.enabled)
                Label("Text replacement unavailable", systemImage: "lock")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if element.canReplaceImage {
                Button("Replace image…", systemImage: "photo") { model.chooseReplacementImage() }
                    .help("Choose a local PNG or JPEG for this image.")
            }
            if element.canSetFillColor {
                ColorPicker("Fill", selection: $draft.fill, supportsOpacity: false)
                    .accessibilityLabel("Vector fill color")
                Button("Apply fill") {
                    guard let rgb = chosenRGB else { return }
                    model.setFillColor(red: rgb[0], green: rgb[1], blue: rgb[2])
                }
                .disabled(chosenRGB == nil || chosenRGB == element.fillRGB)
            }
            if element.canTransform {
                Divider().padding(.vertical, 2)
                Text("Position and size").font(.subheadline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                LabeledContent("Current size") { Text(sizeLabel).monospacedDigit() }
                    .font(.callout).foregroundStyle(.secondary)
                if element.kind == .group {
                    Text("Changes apply to the whole group.").font(.callout).foregroundStyle(.secondary)
                }
                HStack(alignment: .top, spacing: 6) {
                    numericField("X (pt)", accessibility: "Horizontal offset in PDF points", text: $draft.horizontal)
                    numericField("Y (pt)", accessibility: "Vertical offset in PDF points", text: $draft.vertical)
                    numericField("Scale (%)", accessibility: "Scale as a percentage", text: $draft.percent)
                }
                .help("Offsets use the unrotated PDF page coordinates. Positive values move right and up.")
                if let transformError { validationMessage(transformError) }
                Button("Apply transform", action: applyTransform)
                    .disabled(transformError != nil || !hasTransform)
            } else if !element.canReplaceText && !element.canReplaceImage && !element.canSetFillColor && element.kind != .text {
                Label("View only", systemImage: "lock").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func numericField(_ label: String, accessibility: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.callout)
            TextField(label, text: text).labelsHidden().accessibilityLabel(accessibility)
                .textFieldStyle(.roundedBorder).monospacedDigit().onSubmit(applyTransform)
        }
    }

    private func validationMessage(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.circle").font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("Correction required. \(text)")
            .onChange(of: text, initial: true) { AccessibilityNotification.Announcement(text).post() }
    }

    private var textError: String? {
        guard draft.text != element.text else { return nil }
        let bytes = draft.text.utf8.prefix(513)
        if bytes.count > 512 { return "Use up to 512 characters." }
        if bytes.isEmpty || bytes.allSatisfy({ $0 == 32 }) { return "Enter replacement text." }
        return bytes.allSatisfy { (32...126).contains($0) } ? nil : "Use a single line of printable English text."
    }

    private func applyText() {
        guard draft.text != element.text, textError == nil else { return }
        model.replaceText(draft.text)
    }

    private var chosenRGB: [UInt8]? {
        guard let rgb = NSColor(draft.fill).usingColorSpace(.sRGB) else { return nil }
        return [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map {
            UInt8((min(max(0, $0), 1) * 255).rounded())
        }
    }

    private func number(_ input: String) -> Double? {
        let decimal = Locale.current.decimalSeparator ?? "."
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: decimal, with: ".")
        guard let result = Double(value), result.isFinite else { return nil }
        return result
    }

    private var values: (x: Double, y: Double, percent: Double)? {
        guard let x = number(draft.horizontal), let y = number(draft.vertical),
              let percent = number(draft.percent) else { return nil }
        return (x, y, percent)
    }

    private var transformError: String? {
        guard let values else { return "Enter a number for each offset and scale." }
        if max(abs(values.x), abs(values.y)) > 10_000 { return "Offsets must be within 10,000 pt of zero." }
        if !(10...1000).contains(values.percent) { return "Use a scale from 10% to 1,000%." }
        return nil
    }

    private var hasTransform: Bool {
        guard let values else { return false }
        return values.x != 0 || values.y != 0 || values.percent != 100
    }

    private func applyTransform() {
        guard let values, hasTransform, transformError == nil else { return }
        model.transform(dx: values.x, dy: values.y, scale: values.percent / 100)
    }

    private var sizeLabel: String {
        let style = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...1))
        return "\(element.bounds.width.formatted(style)) × \(element.bounds.height.formatted(style)) pt"
    }
}

private extension ImportedElement {
    var kindName: String {
        switch kind {
        case .text: "Text"
        case .image: "Image"
        case .path: "Vector path"
        case .group: "Group"
        case .shading: "Shading"
        case .unknown: "Object"
        }
    }

    var symbol: String {
        switch kind {
        case .text: "textformat"
        case .image: "photo"
        case .path: "point.topleft.down.to.point.bottomright.curvepath"
        case .group: "square.stack"
        case .shading: "circle.lefthalf.filled"
        case .unknown: "square.dashed"
        }
    }

    var listName: String {
        if kind == .text, let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return String(text.prefix(120))
        }
        return "\(kindName) \(id + 1)"
    }
}
