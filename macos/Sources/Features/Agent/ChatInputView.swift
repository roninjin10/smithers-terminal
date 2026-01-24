import SwiftUI

struct ChatInputView: View {
    let onSend: (String) -> Void
    let isEnabled: Bool

    @State private var inputText: String = ""
    @FocusState private var isFocused: Bool
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        HStack(spacing: 12) {
            TextField("Type a message...", text: $inputText, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(.body, design: .default))
                .focused($isFocused)
                .lineLimit(1...5)
                .onSubmit {
                    if NSEvent.modifierFlags.contains(.command) {
                        sendMessage()
                    }
                }
                .disabled(!isEnabled)

            Button(action: sendMessage) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 24))
                    .foregroundColor(canSend ? .primary : .secondary)
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .keyboardShortcut(.return, modifiers: .command)
        }
        .padding(12)
        .background(inputBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(borderColor, lineWidth: 1)
        )
        .padding()
    }

    private var canSend: Bool {
        isEnabled && !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func sendMessage() {
        guard canSend else { return }
        let message = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        inputText = ""
        onSend(message)
    }

    private var inputBackground: Color {
        colorScheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.03)
    }

    private var borderColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.2) : Color.black.opacity(0.2)
    }
}
