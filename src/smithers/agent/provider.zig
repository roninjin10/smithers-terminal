const std = @import("std");
const types = @import("types.zig");

pub const Message = types.Message;
pub const StreamChunk = types.StreamChunk;
pub const ToolDefinition = types.ToolDefinition;
pub const ToolResult = types.ToolResult;
pub const AgentConfig = types.AgentConfig;

pub const SendError = error{
    NetworkError,
    AuthenticationError,
    RateLimited,
    InvalidRequest,
    ServerError,
    OutOfMemory,
};

pub const StreamCallback = *const fn (chunk: StreamChunk, context: ?*anyopaque) void;

pub const Provider = struct {
    ptr: *anyopaque,
    vtable: *const VTable,

    pub const VTable = struct {
        sendMessage: *const fn (
            ptr: *anyopaque,
            messages: []const Message,
            tools: ?[]const ToolDefinition,
            tool_results: ?[]const ToolResult,
        ) SendError!Message,

        streamMessage: *const fn (
            ptr: *anyopaque,
            messages: []const Message,
            tools: ?[]const ToolDefinition,
            tool_results: ?[]const ToolResult,
            callback: StreamCallback,
            context: ?*anyopaque,
        ) SendError!void,

        deinit: *const fn (ptr: *anyopaque) void,
    };

    pub fn sendMessage(
        self: Provider,
        messages: []const Message,
        tools: ?[]const ToolDefinition,
        tool_results: ?[]const ToolResult,
    ) SendError!Message {
        return self.vtable.sendMessage(self.ptr, messages, tools, tool_results);
    }

    pub fn streamMessage(
        self: Provider,
        messages: []const Message,
        tools: ?[]const ToolDefinition,
        tool_results: ?[]const ToolResult,
        callback: StreamCallback,
        context: ?*anyopaque,
    ) SendError!void {
        return self.vtable.streamMessage(self.ptr, messages, tools, tool_results, callback, context);
    }

    pub fn deinit(self: Provider) void {
        self.vtable.deinit(self.ptr);
    }
};

pub fn createProvider(comptime T: type) Provider {
    const gen = struct {
        fn sendMessage(
            ptr: *anyopaque,
            messages: []const Message,
            tools: ?[]const ToolDefinition,
            tool_results: ?[]const ToolResult,
        ) SendError!Message {
            const self: *T = @ptrCast(@alignCast(ptr));
            return self.sendMessage(messages, tools, tool_results);
        }

        fn streamMessage(
            ptr: *anyopaque,
            messages: []const Message,
            tools: ?[]const ToolDefinition,
            tool_results: ?[]const ToolResult,
            callback: StreamCallback,
            context: ?*anyopaque,
        ) SendError!void {
            const self: *T = @ptrCast(@alignCast(ptr));
            return self.streamMessage(messages, tools, tool_results, callback, context);
        }

        fn deinit(ptr: *anyopaque) void {
            const self: *T = @ptrCast(@alignCast(ptr));
            self.deinit();
        }

        const vtable = Provider.VTable{
            .sendMessage = sendMessage,
            .streamMessage = streamMessage,
            .deinit = deinit,
        };
    };

    return .{
        .ptr = undefined, // Set by concrete implementation
        .vtable = &gen.vtable,
    };
}
