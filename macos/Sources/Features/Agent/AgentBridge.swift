import Foundation
import GhosttyKit

@MainActor
class AgentBridge: ObservableObject {
    @Published var messages: [AgentMessage] = []
    @Published var isStreaming: Bool = false
    @Published var currentStreamText: String = ""
    
    private var session: OpaquePointer?
    private var currentStream: OpaquePointer?
    private var streamTask: Task<Void, Never>?
    
    struct AgentMessage: Identifiable {
        let id: UUID
        let role: Role
        let content: String
        var toolCalls: [ToolCall]
        let timestamp: Date
        
        enum Role {
            case user
            case assistant
            case system
            
            var smithersRole: smithers_role_e {
                switch self {
                case .user: return SMITHERS_ROLE_USER
                case .assistant: return SMITHERS_ROLE_ASSISTANT
                case .system: return SMITHERS_ROLE_SYSTEM
                }
            }
        }
    }
    
    struct ToolCall: Identifiable {
        let id: UUID
        let name: String
        let input: String
        var status: Status
        var output: String?
        
        enum Status { case pending, running, completed, failed }
    }
    
    init(dbPath: String? = nil) {
        let path: String
        if let dbPath = dbPath {
            path = dbPath
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            let smithersDir = appSupport.appendingPathComponent("com.smithers.terminal/sessions", isDirectory: true)
            try? FileManager.default.createDirectory(at: smithersDir, withIntermediateDirectories: true)
            path = smithersDir.appendingPathComponent("sessions.db").path
        }
        
        session = smithers_session_new(path)
    }
    
    deinit {
        streamTask?.cancel()
        if let stream = currentStream {
            smithers_stream_free(stream)
        }
        if let session = session {
            smithers_session_free(session)
        }
    }
    
    func sendMessage(_ content: String) async {
        guard let session = session else { return }
        
        let userMessage = AgentMessage(
            id: UUID(),
            role: .user,
            content: content,
            toolCalls: [],
            timestamp: Date()
        )
        messages.append(userMessage)
        
        _ = smithers_add_message(session, SMITHERS_ROLE_USER, content)
        
        isStreaming = true
        currentStreamText = ""
        
        let apiKey = getAPIKey()
        guard !apiKey.isEmpty else {
            let errorMessage = AgentMessage(
                id: UUID(),
                role: .assistant,
                content: "Error: ANTHROPIC_API_KEY environment variable not set.",
                toolCalls: [],
                timestamp: Date()
            )
            messages.append(errorMessage)
            isStreaming = false
            return
        }
        
        guard let stream = smithers_send_message(session, content, apiKey) else {
            isStreaming = false
            return
        }
        currentStream = stream
        
        var accumulatedText = ""
        var toolCalls: [ToolCall] = []
        
        streamTask = Task.detached { [weak self] in
            var chunk = smithers_chunk_t()
            
            while !Task.isCancelled {
                let hasChunk = smithers_stream_poll(stream, &chunk)
                
                if hasChunk {
                    if chunk.is_tool_call {
                        let toolName = chunk.tool_name.map { String(cString: $0) } ?? ""
                        let toolInput = chunk.tool_input.map { String(cString: $0) } ?? ""
                        
                        let toolCall = ToolCall(
                            id: UUID(),
                            name: toolName,
                            input: toolInput,
                            status: .pending,
                            output: nil
                        )
                        toolCalls.append(toolCall)
                        
                        await self?.executeToolCall(toolCall, at: toolCalls.count - 1)
                    } else if let textPtr = chunk.text, chunk.len > 0 {
                        let text = String(cString: textPtr)
                        accumulatedText += text
                        await MainActor.run {
                            self?.currentStreamText = accumulatedText
                        }
                    }
                } else {
                    break
                }
                
                try? await Task.sleep(nanoseconds: 10_000_000) // 10ms
            }
            
            await MainActor.run {
                let assistantMessage = AgentMessage(
                    id: UUID(),
                    role: .assistant,
                    content: accumulatedText,
                    toolCalls: toolCalls,
                    timestamp: Date()
                )
                self?.messages.append(assistantMessage)
                
                _ = smithers_add_message(session, SMITHERS_ROLE_ASSISTANT, accumulatedText)
                
                self?.isStreaming = false
                self?.currentStreamText = ""
                self?.currentStream = nil
            }
            
            smithers_stream_free(stream)
        }
        
        await streamTask?.value
    }
    
    func cancelStream() {
        streamTask?.cancel()
        streamTask = nil
        
        if let stream = currentStream {
            smithers_stream_free(stream)
            currentStream = nil
        }
        
        isStreaming = false
        currentStreamText = ""
    }
    
    func clearHistory() {
        guard let session = session else { return }
        smithers_clear_messages(session)
        messages.removeAll()
    }
    
    private func executeToolCall(_ toolCall: ToolCall, at index: Int) async {
        guard let exec = smithers_execute_tool(toolCall.name, toolCall.input) else {
            return
        }
        
        var result = smithers_tool_result_t()
        
        while !Task.isCancelled {
            let hasResult = smithers_tool_poll(exec, &result)
            
            if hasResult {
                let output = result.output.map { String(cString: $0) }
                await MainActor.run { [weak self] in
                    if let lastIndex = self?.messages.indices.last,
                       self?.messages[lastIndex].role == .assistant {
                        if index < (self?.messages[lastIndex].toolCalls.count ?? 0) {
                            self?.messages[lastIndex].toolCalls[index].status = result.success ? .completed : .failed
                            self?.messages[lastIndex].toolCalls[index].output = output
                        }
                    }
                }
                break
            }
            
            try? await Task.sleep(nanoseconds: 10_000_000) // 10ms
        }
        
        smithers_tool_free(exec)
    }
    
    private func getAPIKey() -> String {
        if let key = ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"] {
            return key
        }
        
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.smithers.terminal",
            kSecAttrAccount as String: "anthropic_api_key",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        
        if status == errSecSuccess, let data = result as? Data {
            return String(data: data, encoding: .utf8) ?? ""
        }
        
        return ""
    }
}
