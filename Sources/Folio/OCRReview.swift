import FolioCore
import SwiftUI

struct OCRReview: View {
    @ObservedObject var model: ImportedWorkspace
    @State private var text: String
    @State private var creationError: String?
    @FocusState private var editorIsFocused: Bool

    init(model: ImportedWorkspace, text: String) {
        self.model = model
        _text = State(initialValue: text)
    }

    private var validationError: String? {
        do {
            try PageRecognition.validateTextCopy(text)
            return nil
        } catch RecognitionError.empty {
            return "Enter text to create a copy."
        } catch {
            return error.localizedDescription
        }
    }

    var body: some View {
        let validation = validationError
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(model.ocrReviewPageNumber.map { "Review recognized text · Page \($0)" }
                     ?? "Review recognized text")
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("Check the words and their reading order. Folio will open a new PDF containing just this text in a fresh layout.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TextEditor(text: $text)
                .font(.body)
                .lineSpacing(3)
                .focused($editorIsFocused)
                .accessibilityLabel("Recognized page text")
                .accessibilityHint("Return inserts a new line. Command Return creates a text copy.")
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(editorIsFocused ? FolioStyle.accent : .secondary.opacity(0.45),
                                      lineWidth: editorIsFocused ? 2 : 1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 176, idealHeight: 232, maxHeight: 300)
            if let message = validation ?? creationError {
                Label(message, systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(message)
            }
            HStack {
                Spacer()
                Button("Cancel") { model.ocrReview = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Create text copy", action: createCopy)
                    .buttonStyle(.borderedProminent)
                    .tint(FolioStyle.buttonTint)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("Create a new text-only PDF (⌘Return)")
                    .disabled(validation != nil)
            }
        }
        .padding(22)
        .frame(width: 486)
        .onAppear { editorIsFocused = true }
        .onChange(of: text) { creationError = nil }
    }

    private func createCopy() {
        do {
            try model.makeTextCopy(text)
        } catch {
            creationError = error.localizedDescription
            editorIsFocused = true
            AccessibilityNotification.Announcement(error.localizedDescription).post()
        }
    }
}
