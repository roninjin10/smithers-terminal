const std = @import("std");

pub const Role = enum {
    user,
    assistant,
    system,

    pub fn toString(self: Role) []const u8 {
        return switch (self) {
            .user => "user",
            .assistant => "assistant",
            .system => "system",
        };
    }
};

pub const Message = struct {
    role: Role,
    content: []const u8,
    tool_calls: ?[]const ToolCall = null,

    pub fn user(content: []const u8) Message {
        return .{ .role = .user, .content = content };
    }

    pub fn assistant(content: []const u8) Message {
        return .{ .role = .assistant, .content = content };
    }

    pub fn system(content: []const u8) Message {
        return .{ .role = .system, .content = content };
    }
};

pub const ToolCall = struct {
    id: []const u8,
    name: []const u8,
    input: []const u8, // JSON string

    pub fn dupe(self: ToolCall, allocator: std.mem.Allocator) !ToolCall {
        return .{
            .id = try allocator.dupe(u8, self.id),
            .name = try allocator.dupe(u8, self.name),
            .input = try allocator.dupe(u8, self.input),
        };
    }

    pub fn free(self: ToolCall, allocator: std.mem.Allocator) void {
        allocator.free(self.id);
        allocator.free(self.name);
        allocator.free(self.input);
    }
};

pub const StreamChunk = union(enum) {
    text: []const u8,
    tool_call: ToolCall,
    done: void,
    err: []const u8,

    pub fn isTerminal(self: StreamChunk) bool {
        return switch (self) {
            .done, .err => true,
            else => false,
        };
    }
};

pub const AgentConfig = struct {
    api_key: []const u8,
    model: []const u8 = "claude-sonnet-4-20250514",
    max_tokens: u32 = 8192,
    system_prompt: ?[]const u8 = null,
    temperature: ?f32 = null,
};

pub const ToolDefinition = struct {
    name: []const u8,
    description: []const u8,
    input_schema: []const u8, // JSON schema string
};

pub const ToolResult = struct {
    tool_call_id: []const u8,
    output: []const u8,
    is_error: bool = false,
};
