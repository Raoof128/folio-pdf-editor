import FolioCore
import PDFKit
import SwiftUI

struct QuoteInspector: View {
    @ObservedObject var model: Workspace

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Label(model.quote == nil ? "Inspector" : "Quotation", systemImage: "doc.text")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                if model.quote != nil {
                    Text(SampleQuote.number)
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Reference \(SampleQuote.number)")
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 46)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let quote = model.quote {
                        lineItem(quote)
                        Divider()
                        pricing(quote)
                    }
                    if let pdf = model.pdf, let page = pdf.page(at: model.page) {
                        Divider()
                        pageDimensions(page)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.regularMaterial)
    }

    private func lineItem(_ quote: SampleQuote) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Service on page 1")
            Text(verbatim: quote.itemDescription)
                .font(.title3.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            Text(SampleQuote.currency(quote.amountCents))
                .monospacedDigit()
                .accessibilityLabel("Item amount \(SampleQuote.currency(quote.amountCents)) AUD")
            Button {
                model.editing = true
            } label: {
                Label("Edit line item…", systemImage: "pencil")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .padding(.top, 4)
            .help("Edit the description and amount (⌘E)")
        }
    }

    private func pricing(_ quote: SampleQuote) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Price breakdown")
            detail("Subtotal", SampleQuote.currency(quote.subtotalCents))
            detail("GST (10%)", SampleQuote.currency(quote.taxCents))
            VStack(alignment: .leading, spacing: 3) {
                Text("Total in AUD").font(.callout)
                Text(SampleQuote.currency(quote.totalCents))
                    .font(.system(.title, design: .serif).weight(.medium))
                    .monospacedDigit()
            }
            .foregroundStyle(FolioStyle.accent)
            .padding(.top, 5)
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private func pageDimensions(_ page: PDFPage) -> some View {
        // The canvas uses the rotated crop box for its visible page.
        let visible = page.bounds(for: .cropBox).applying(page.transform(for: .cropBox))
        if visible.width.isFinite, visible.height.isFinite, visible.width > 0, visible.height > 0 {
            let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...1))
            let width = Double(visible.width).formatted(format)
            let height = Double(visible.height).formatted(format)
            detail("Page size", "\(width) × \(height) pt")
                .accessibilityLabel("Page \(model.page + 1) size")
                .accessibilityValue("\(width) by \(height) points")
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }

    private func detail(_ label: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(verbatim: text).monospacedDigit().multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

struct LineItemSheet: View {
    @ObservedObject var model: Workspace
    let quote: SampleQuote

    @State private var itemDescription: String
    @State private var amount: String
    @State private var saveError: String?
    @FocusState private var focus: Field?

    private enum Field { case description, amount }

    init(model: Workspace, quote: SampleQuote) {
        self.model = model
        self.quote = quote
        _itemDescription = State(initialValue: quote.itemDescription)
        _amount = State(initialValue: quote.amountText)
    }

    var body: some View {
        let draft = Result { try quote.correcting(description: itemDescription, amount: amount) }
        let revised = try? draft.get()
        let invalidField: SampleQuoteError? = {
            if case let .failure(error) = draft { return error as? SampleQuoteError }
            return nil
        }()

        VStack(alignment: .leading, spacing: 18) {
            Text("Edit line item")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 6) {
                Text("Description").fontWeight(.medium).accessibilityHidden(true)
                TextField("Description", text: $itemDescription)
                    .labelsHidden()
                    .accessibilityLabel("Description")
                    .focused($focus, equals: .description)
                if case .description = invalidField {
                    validationMessage(SampleQuoteError.description.localizedDescription)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Amount (AUD)").fontWeight(.medium).accessibilityHidden(true)
                TextField("Amount in Australian dollars", text: $amount)
                    .labelsHidden()
                    .accessibilityLabel("Amount in Australian dollars")
                    .focused($focus, equals: .amount)
                    .monospacedDigit()
                    .frame(width: 174)
                if case .amount = invalidField {
                    validationMessage(SampleQuoteError.amount.localizedDescription)
                }
            }
            if let saveError { validationMessage(saveError) }
            Divider()
            LabeledContent("Total including GST") {
                if let revised {
                    Text(SampleQuote.currency(revised.totalCents))
                        .font(.title3.weight(.semibold)).monospacedDigit()
                } else {
                    Text("—").accessibilityLabel("Unavailable until both fields are valid")
                }
            }
            .accessibilityElement(children: .combine)
            HStack {
                Spacer()
                Button("Cancel") { model.editing = false }
                    .keyboardShortcut(.cancelAction)
                Button("Apply changes", action: apply)
                    .keyboardShortcut(.defaultAction)
                    .disabled(revised == nil || revised == quote)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(24)
        .frame(width: 420)
        .onAppear { focus = .description }
        .onChange(of: itemDescription) { saveError = nil }
        .onChange(of: amount) { saveError = nil }
        .onSubmit {
            if let invalidField {
                focus = invalidField == .amount ? .amount : .description
                AccessibilityNotification.Announcement(invalidField.localizedDescription).post()
            } else if let revised, revised != quote {
                apply()
            }
        }
    }

    private func validationMessage(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.circle")
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(message)
    }

    private func apply() {
        guard model.editing else { return }
        do {
            try model.correct(description: itemDescription, amount: amount)
            model.editing = false
        } catch {
            saveError = error.localizedDescription
            AccessibilityNotification.Announcement(error.localizedDescription).post()
        }
    }
}
