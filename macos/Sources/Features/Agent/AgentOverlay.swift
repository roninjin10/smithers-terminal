import SwiftUI

struct AgentOverlay: View {
    @ObservedObject var bridge: AgentBridge
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            ChatHistoryView(messages: bridge.messages, streamText: bridge.currentStreamText)

            Divider()

            ChatInputView(onSend: { message in
                Task { await bridge.sendMessage(message) }
            }, isEnabled: !bridge.isStreaming)
        }
        .background(backgroundColor)
        .foregroundColor(textColor)
    }

    private var backgroundColor: Color {
        colorScheme == .dark ? .black : .white
    }

    private var textColor: Color {
        colorScheme == .dark ? .white : .black
    }
}
