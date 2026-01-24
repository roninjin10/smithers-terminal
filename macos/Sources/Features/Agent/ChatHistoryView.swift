import SwiftUI

struct ChatHistoryView: View {
    let messages: [AgentBridge.AgentMessage]
    let streamText: String

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(messages) { message in
                        MessageView(message: message)
                    }

                    if !streamText.isEmpty {
                        StreamingMessageView(text: streamText)
                    }
                }
                .padding()
            }
        }
    }
}
