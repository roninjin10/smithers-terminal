import SwiftUI

struct MessageView: View {
    let message: AgentBridge.AgentMessage
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(roleLabel)
                .font(.system(.caption, design: .monospaced))
                .foregroundColor(.secondary)

            Text(message.content)
                .font(.system(.body, design: .default))

            ForEach(message.toolCalls) { tool in
                ToolCallView(tool: tool)
            }
        }
    }

    private var roleLabel: String {
        switch message.role {
        case .user: return "You"
        case .assistant: return "Agent"
        case .system: return "System"
        }
    }
}

struct ToolCallView: View {
    let tool: AgentBridge.ToolCall

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: statusIcon)
                Text("\(tool.name)")
                    .font(.system(.caption, design: .monospaced))
            }

            if let output = tool.output {
                Text(output)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(5)
            }
        }
        .padding(8)
        .background(Color.secondary.opacity(0.1))
        .cornerRadius(4)
    }

    private var statusIcon: String {
        switch tool.status {
        case .pending: return "clock"
        case .running: return "play.fill"
        case .completed: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        }
    }
}

struct StreamingMessageView: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Agent")
                .font(.system(.caption, design: .monospaced))
                .foregroundColor(.secondary)

            Text(text)
                .font(.system(.body))

            Rectangle()
                .fill(Color.primary)
                .frame(width: 8, height: 16)
                .opacity(0.7)
        }
    }
}
