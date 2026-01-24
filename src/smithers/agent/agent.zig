const std = @import("std");
const types = @import("types.zig");
const provider_mod = @import("provider.zig");

pub const Message = types.Message;
pub const Role = types.Role;
pub const ToolCall = types.ToolCall;
pub const ToolResult = types.ToolResult;
pub const ToolDefinition = types.ToolDefinition;
pub const StreamChunk = types.StreamChunk;
pub const AgentConfig = types.AgentConfig;
pub const Provider = provider_mod.Provider;
pub const SendError = provider_mod.SendError;

pub const AgentState = enum {
    idle,
    awaiting_response,
    awaiting_tool_result,
    streaming,
    complete,
    failed,
};

pub const AgentError = error{
    InvalidState,
    ProviderError,
    MaxIterationsExceeded,
    OutOfMemory,
};

pub const Agent = struct {
    allocator: std.mem.Allocator,
    config: AgentConfig,
    provider: Provider,
    state: AgentState,
    messages: std.ArrayList(Message),
    tools: std.ArrayList(ToolDefinition),
    pending_tool_calls: std.ArrayList(ToolCall),
    max_iterations: u32,
    current_iteration: u32,

    pub fn init(
        allocator: std.mem.Allocator,
        config: AgentConfig,
        provider: Provider,
    ) Agent {
        var agent = Agent{
            .allocator = allocator,
            .config = config,
            .provider = provider,
            .state = .idle,
            .messages = std.ArrayList(Message).init(allocator),
            .tools = std.ArrayList(ToolDefinition).init(allocator),
            .pending_tool_calls = std.ArrayList(ToolCall).init(allocator),
            .max_iterations = 10,
            .current_iteration = 0,
        };

        if (config.system_prompt) |prompt| {
            agent.messages.append(Message.system(prompt)) catch {};
        }

        return agent;
    }

    pub fn deinit(self: *Agent) void {
        self.messages.deinit();
        self.tools.deinit();
        for (self.pending_tool_calls.items) |tc| {
            tc.free(self.allocator);
        }
        self.pending_tool_calls.deinit();
    }

    pub fn addTool(self: *Agent, tool: ToolDefinition) !void {
        try self.tools.append(tool);
    }

    pub fn sendMessage(self: *Agent, content: []const u8) !Message {
        if (self.state != .idle and self.state != .complete) {
            return AgentError.InvalidState;
        }

        self.state = .awaiting_response;
        self.current_iteration = 0;

        try self.messages.append(Message.user(content));

        return self.runAgentLoop();
    }

    pub fn submitToolResults(self: *Agent, results: []const ToolResult) !Message {
        if (self.state != .awaiting_tool_result) {
            return AgentError.InvalidState;
        }

        self.pending_tool_calls.clearRetainingCapacity();
        self.state = .awaiting_response;

        _ = results; // TODO: Send results to provider

        return self.runAgentLoop();
    }

    fn runAgentLoop(self: *Agent) !Message {
        while (self.current_iteration < self.max_iterations) {
            self.current_iteration += 1;

            const response = self.provider.sendMessage(
                self.messages.items,
                if (self.tools.items.len > 0) self.tools.items else null,
                null,
            ) catch {
                self.state = .failed;
                return AgentError.ProviderError;
            };

            try self.messages.append(response);

            if (response.tool_calls) |tool_calls| {
                for (tool_calls) |tc| {
                    try self.pending_tool_calls.append(try tc.dupe(self.allocator));
                }
                self.state = .awaiting_tool_result;
                return response;
            }

            self.state = .complete;
            return response;
        }

        self.state = .failed;
        return AgentError.MaxIterationsExceeded;
    }

    pub fn getPendingToolCalls(self: *const Agent) []const ToolCall {
        return self.pending_tool_calls.items;
    }

    pub fn getState(self: *const Agent) AgentState {
        return self.state;
    }

    pub fn getMessages(self: *const Agent) []const Message {
        return self.messages.items;
    }

    pub fn reset(self: *Agent) void {
        self.messages.clearRetainingCapacity();
        for (self.pending_tool_calls.items) |tc| {
            tc.free(self.allocator);
        }
        self.pending_tool_calls.clearRetainingCapacity();
        self.state = .idle;
        self.current_iteration = 0;

        if (self.config.system_prompt) |prompt| {
            self.messages.append(Message.system(prompt)) catch {};
        }
    }
};
