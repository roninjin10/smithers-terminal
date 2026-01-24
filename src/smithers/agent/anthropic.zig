const std = @import("std");
const types = @import("types.zig");
const provider = @import("provider.zig");

const log = std.log.scoped(.anthropic);

const JsonMessage = struct {
    role: []const u8,
    content: []const ContentBlock,
};

const ContentBlock = union(enum) {
    text: TextBlock,
    tool_use: ToolUseBlock,
    tool_result: ToolResultBlock,

    pub fn jsonStringify(self: ContentBlock, jw: anytype) !void {
        switch (self) {
            .text => |t| {
                try jw.beginObject();
                try jw.objectField("type");
                try jw.write("text");
                try jw.objectField("text");
                try jw.write(t.text);
                try jw.endObject();
            },
            .tool_use => |tu| {
                try jw.beginObject();
                try jw.objectField("type");
                try jw.write("tool_use");
                try jw.objectField("id");
                try jw.write(tu.id);
                try jw.objectField("name");
                try jw.write(tu.name);
                try jw.objectField("input");
                try jw.write(tu.input);
                try jw.endObject();
            },
            .tool_result => |tr| {
                try jw.beginObject();
                try jw.objectField("type");
                try jw.write("tool_result");
                try jw.objectField("tool_use_id");
                try jw.write(tr.tool_use_id);
                try jw.objectField("content");
                try jw.write(tr.content);
                if (tr.is_error) |is_err| {
                    try jw.objectField("is_error");
                    try jw.write(is_err);
                }
                try jw.endObject();
            },
        }
    }
};

const TextBlock = struct {
    text: []const u8,
};

const ToolUseBlock = struct {
    id: []const u8,
    name: []const u8,
    input: std.json.Value,
};

const ToolResultBlock = struct {
    tool_use_id: []const u8,
    content: []const u8,
    is_error: ?bool,
};

const ApiTool = struct {
    name: []const u8,
    description: []const u8,
    input_schema: std.json.Value,
};

const ApiRequest = struct {
    model: []const u8,
    max_tokens: u32,
    messages: []const JsonMessage,
    system: ?[]const u8 = null,
    tools: ?[]const ApiTool = null,
    stream: ?bool = null,
    temperature: ?f32 = null,
};

const PartialToolCall = struct {
    id: []const u8,
    name: []const u8,
    input_buffer: std.ArrayList(u8),
};

pub const AnthropicProvider = struct {
    allocator: std.mem.Allocator,
    api_key: []const u8,
    model: []const u8,
    max_tokens: u32,
    system_prompt: ?[]const u8,
    temperature: ?f32,
    http_client: std.http.Client,
    response_arena: std.heap.ArenaAllocator,

    const api_url = "https://api.anthropic.com/v1/messages";
    const anthropic_version = "2023-06-01";

    pub fn init(allocator: std.mem.Allocator, config: types.AgentConfig) AnthropicProvider {
        return .{
            .allocator = allocator,
            .api_key = config.api_key,
            .model = config.model,
            .max_tokens = config.max_tokens,
            .system_prompt = config.system_prompt,
            .temperature = config.temperature,
            .http_client = std.http.Client{ .allocator = allocator },
            .response_arena = std.heap.ArenaAllocator.init(allocator),
        };
    }

    pub fn deinit(self: *AnthropicProvider) void {
        self.response_arena.deinit();
        self.http_client.deinit();
    }

    pub fn sendMessage(
        self: *AnthropicProvider,
        messages: []const types.Message,
        tools: ?[]const types.ToolDefinition,
        tool_results: ?[]const types.ToolResult,
    ) provider.SendError!types.Message {
        _ = self.response_arena.reset(.retain_capacity);
        const arena = self.response_arena.allocator();

        const body = self.buildRequestBody(arena, messages, tools, tool_results, false) catch |err| {
            log.err("Failed to build request body: {}", .{err});
            return error.OutOfMemory;
        };

        var response_body: std.ArrayList(u8) = .{};
        defer response_body.deinit(arena);

        const result = self.makeRequest(body, arena, &response_body);

        if (result) |status| {
            return self.parseResponse(arena, response_body.items, status);
        } else |err| {
            log.err("HTTP request failed: {}", .{err});
            return error.NetworkError;
        }
    }

    pub fn streamMessage(
        self: *AnthropicProvider,
        messages: []const types.Message,
        tools: ?[]const types.ToolDefinition,
        tool_results: ?[]const types.ToolResult,
        callback: provider.StreamCallback,
        context: ?*anyopaque,
    ) provider.SendError!void {
        _ = self.response_arena.reset(.retain_capacity);
        const arena = self.response_arena.allocator();

        const body = self.buildRequestBody(arena, messages, tools, tool_results, true) catch |err| {
            log.err("Failed to build request body: {}", .{err});
            return error.OutOfMemory;
        };

        self.streamRequest(arena, body, callback, context) catch |err| {
            log.err("Streaming request failed: {}", .{err});
            callback(.{ .err = "Streaming request failed" }, context);
            return error.NetworkError;
        };
    }

    pub fn toProvider(self: *AnthropicProvider) provider.Provider {
        return .{
            .ptr = self,
            .vtable = &vtable,
        };
    }

    const vtable = provider.Provider.VTable{
        .sendMessage = sendMessageVTable,
        .streamMessage = streamMessageVTable,
        .deinit = deinitVTable,
    };

    fn sendMessageVTable(
        ptr: *anyopaque,
        messages: []const types.Message,
        tools: ?[]const types.ToolDefinition,
        tool_results: ?[]const types.ToolResult,
    ) provider.SendError!types.Message {
        const self: *AnthropicProvider = @ptrCast(@alignCast(ptr));
        return self.sendMessage(messages, tools, tool_results);
    }

    fn streamMessageVTable(
        ptr: *anyopaque,
        messages: []const types.Message,
        tools: ?[]const types.ToolDefinition,
        tool_results: ?[]const types.ToolResult,
        callback: provider.StreamCallback,
        context: ?*anyopaque,
    ) provider.SendError!void {
        const self: *AnthropicProvider = @ptrCast(@alignCast(ptr));
        return self.streamMessage(messages, tools, tool_results, callback, context);
    }

    fn deinitVTable(ptr: *anyopaque) void {
        const self: *AnthropicProvider = @ptrCast(@alignCast(ptr));
        self.deinit();
    }

    fn buildRequestBody(
        self: *AnthropicProvider,
        allocator: std.mem.Allocator,
        messages: []const types.Message,
        tools: ?[]const types.ToolDefinition,
        tool_results: ?[]const types.ToolResult,
        stream: bool,
    ) ![]const u8 {
        var json_messages: std.ArrayList(JsonMessage) = .{};
        defer json_messages.deinit(allocator);

        for (messages) |msg| {
            if (msg.role == .system) continue;

            var content_blocks: std.ArrayList(ContentBlock) = .{};

            if (msg.content.len > 0) {
                try content_blocks.append(allocator, .{ .text = .{ .text = msg.content } });
            }

            if (msg.tool_calls) |tool_calls| {
                for (tool_calls) |tc| {
                    const input_value = if (std.json.parseFromSlice(
                        std.json.Value,
                        allocator,
                        tc.input,
                        .{},
                    )) |parsed| parsed.value else |_| std.json.Value{ .null = {} };

                    try content_blocks.append(allocator, .{
                        .tool_use = .{
                            .id = tc.id,
                            .name = tc.name,
                            .input = input_value,
                        },
                    });
                }
            }

            try json_messages.append(allocator, .{
                .role = msg.role.toString(),
                .content = content_blocks.items,
            });
        }

        if (tool_results) |results| {
            var content_blocks: std.ArrayList(ContentBlock) = .{};
            for (results) |result| {
                try content_blocks.append(allocator, .{
                    .tool_result = .{
                        .tool_use_id = result.tool_call_id,
                        .content = result.output,
                        .is_error = if (result.is_error) true else null,
                    },
                });
            }
            try json_messages.append(allocator, .{
                .role = "user",
                .content = content_blocks.items,
            });
        }

        var api_tools: ?[]const ApiTool = null;
        if (tools) |t| {
            var tool_list: std.ArrayList(ApiTool) = .{};
            for (t) |tool| {
                const schema = if (std.json.parseFromSlice(
                    std.json.Value,
                    allocator,
                    tool.input_schema,
                    .{},
                )) |parsed| parsed.value else |_| std.json.Value{ .object = std.json.ObjectMap.init(allocator) };

                try tool_list.append(allocator, .{
                    .name = tool.name,
                    .description = tool.description,
                    .input_schema = schema,
                });
            }
            api_tools = tool_list.items;
        }

        const request = ApiRequest{
            .model = self.model,
            .max_tokens = self.max_tokens,
            .messages = json_messages.items,
            .system = self.system_prompt,
            .tools = api_tools,
            .stream = if (stream) true else null,
            .temperature = self.temperature,
        };

        return std.json.Stringify.valueAlloc(allocator, request, .{});
    }

    fn makeRequest(
        self: *AnthropicProvider,
        body: []const u8,
        allocator: std.mem.Allocator,
        response_body: *std.ArrayList(u8),
    ) !std.http.Status {
        const uri = std.Uri.parse(api_url) catch unreachable;

        var req = self.http_client.request(.POST, uri, .{
            .extra_headers = &.{
                .{ .name = "x-api-key", .value = self.api_key },
                .{ .name = "anthropic-version", .value = anthropic_version },
                .{ .name = "content-type", .value = "application/json" },
            },
        }) catch return error.NetworkError;
        defer req.deinit();

        req.transfer_encoding = .{ .content_length = body.len };
        var body_writer = req.sendBodyUnflushed(&.{}) catch return error.NetworkError;
        body_writer.writer.writeAll(body) catch return error.NetworkError;
        body_writer.end() catch return error.NetworkError;
        req.connection.?.flush() catch return error.NetworkError;

        var redirect_buffer: [8 * 1024]u8 = undefined;
        var response = req.receiveHead(&redirect_buffer) catch return error.NetworkError;

        var transfer_buffer: [4096]u8 = undefined;
        const reader = response.reader(&transfer_buffer);
        while (true) {
            const bytes = reader.readBoundedBytes(4096) catch break;
            if (bytes.len == 0) break;
            response_body.appendSlice(allocator, bytes.slice()) catch return error.OutOfMemory;
        }

        return response.head.status;
    }

    fn streamRequest(
        self: *AnthropicProvider,
        allocator: std.mem.Allocator,
        body: []const u8,
        callback: provider.StreamCallback,
        context: ?*anyopaque,
    ) !void {
        const uri = std.Uri.parse(api_url) catch unreachable;

        var req = try self.http_client.request(.POST, uri, .{
            .extra_headers = &.{
                .{ .name = "x-api-key", .value = self.api_key },
                .{ .name = "anthropic-version", .value = anthropic_version },
                .{ .name = "content-type", .value = "application/json" },
                .{ .name = "accept", .value = "text/event-stream" },
            },
        });
        defer req.deinit();

        req.transfer_encoding = .{ .content_length = body.len };
        var body_writer = try req.sendBodyUnflushed(&.{});
        try body_writer.writer.writeAll(body);
        try body_writer.end();
        try req.connection.?.flush();

        var redirect_buffer: [8 * 1024]u8 = undefined;
        var response = try req.receiveHead(&redirect_buffer);

        if (response.head.status != .ok) {
            const status_code = @intFromEnum(response.head.status);
            if (status_code == 401) {
                callback(.{ .err = "Authentication failed" }, context);
                return error.AuthenticationError;
            } else if (status_code == 429) {
                callback(.{ .err = "Rate limited" }, context);
                return error.RateLimited;
            } else if (status_code >= 500) {
                callback(.{ .err = "Server error" }, context);
                return error.ServerError;
            } else {
                callback(.{ .err = "Request failed" }, context);
                return error.InvalidRequest;
            }
        }

        var current_tool_call: ?PartialToolCall = null;
        var line_buffer: std.ArrayList(u8) = .empty;
        defer line_buffer.deinit(allocator);

        var transfer_buffer: [4096]u8 = undefined;
        var reader = response.reader(&transfer_buffer);
        while (true) {
            const byte_slice = reader.take(1) catch |err| switch (err) {
                error.EndOfStream => break,
                else => return err,
            };
            const byte_result = byte_slice[0];

            if (byte_result == '\n') {
                const line = line_buffer.items;
                if (std.mem.startsWith(u8, line, "data: ")) {
                    const data = line["data: ".len..];
                    self.processSseData(allocator, data, callback, context, &current_tool_call);
                }
                line_buffer.clearRetainingCapacity();
            } else {
                try line_buffer.append(allocator, byte_result);
            }
        }

        callback(.{ .done = {} }, context);
    }

    fn processSseData(
        self: *AnthropicProvider,
        allocator: std.mem.Allocator,
        data: []const u8,
        callback: provider.StreamCallback,
        context: ?*anyopaque,
        current_tool_call: *?PartialToolCall,
    ) void {
        _ = self;

        const parsed = std.json.parseFromSlice(std.json.Value, allocator, data, .{}) catch return;
        defer parsed.deinit();

        const obj = parsed.value.object;
        const event_type = obj.get("type") orelse return;
        const type_str = event_type.string;

        if (std.mem.eql(u8, type_str, "content_block_delta")) {
            const delta = obj.get("delta") orelse return;
            const delta_obj = delta.object;
            const delta_type = delta_obj.get("type") orelse return;

            if (std.mem.eql(u8, delta_type.string, "text_delta")) {
                const text = delta_obj.get("text") orelse return;
                callback(.{ .text = text.string }, context);
            } else if (std.mem.eql(u8, delta_type.string, "input_json_delta")) {
                if (current_tool_call.*) |*tc| {
                    const partial_json = delta_obj.get("partial_json") orelse return;
                    tc.input_buffer.appendSlice(allocator, partial_json.string) catch return;
                }
            }
        } else if (std.mem.eql(u8, type_str, "content_block_start")) {
            const content_block = obj.get("content_block") orelse return;
            const block_obj = content_block.object;
            const block_type = block_obj.get("type") orelse return;

            if (std.mem.eql(u8, block_type.string, "tool_use")) {
                const id = block_obj.get("id") orelse return;
                const name = block_obj.get("name") orelse return;

                current_tool_call.* = .{
                    .id = allocator.dupe(u8, id.string) catch return,
                    .name = allocator.dupe(u8, name.string) catch return,
                    .input_buffer = .{},
                };
            }
        } else if (std.mem.eql(u8, type_str, "content_block_stop")) {
            if (current_tool_call.*) |tc| {
                const tool_call = types.ToolCall{
                    .id = tc.id,
                    .name = tc.name,
                    .input = if (tc.input_buffer.items.len > 0)
                        allocator.dupe(u8, tc.input_buffer.items) catch "{}"
                    else
                        "{}",
                };
                callback(.{ .tool_call = tool_call }, context);
                current_tool_call.* = null;
            }
        } else if (std.mem.eql(u8, type_str, "error")) {
            const err_obj = obj.get("error") orelse return;
            const message = err_obj.object.get("message") orelse return;
            callback(.{ .err = message.string }, context);
        }
    }

    fn parseResponse(
        self: *AnthropicProvider,
        allocator: std.mem.Allocator,
        response_body: []const u8,
        status: std.http.Status,
    ) provider.SendError!types.Message {
        _ = self;

        const status_code = @intFromEnum(status);
        if (status_code == 401) return error.AuthenticationError;
        if (status_code == 429) return error.RateLimited;
        if (status_code >= 500) return error.ServerError;
        if (status_code != 200) {
            log.err("API error ({}): {s}", .{ status_code, response_body });
            return error.InvalidRequest;
        }

        const parsed = std.json.parseFromSlice(std.json.Value, allocator, response_body, .{}) catch {
            log.err("Failed to parse response: {s}", .{response_body});
            return error.InvalidRequest;
        };

        const obj = parsed.value.object;
        const content = obj.get("content") orelse return error.InvalidRequest;

        var text_content: std.ArrayList(u8) = .{};
        var tool_calls: std.ArrayList(types.ToolCall) = .{};

        for (content.array.items) |block| {
            const block_obj = block.object;
            const block_type = block_obj.get("type") orelse continue;

            if (std.mem.eql(u8, block_type.string, "text")) {
                const text = block_obj.get("text") orelse continue;
                text_content.appendSlice(allocator, text.string) catch continue;
            } else if (std.mem.eql(u8, block_type.string, "tool_use")) {
                const id = block_obj.get("id") orelse continue;
                const name = block_obj.get("name") orelse continue;
                const input = block_obj.get("input") orelse continue;

                const input_str = std.json.Stringify.valueAlloc(allocator, input, .{}) catch continue;
                tool_calls.append(allocator, .{
                    .id = allocator.dupe(u8, id.string) catch continue,
                    .name = allocator.dupe(u8, name.string) catch continue,
                    .input = input_str,
                }) catch continue;
            }
        }

        return .{
            .role = .assistant,
            .content = text_content.items,
            .tool_calls = if (tool_calls.items.len > 0) tool_calls.items else null,
        };
    }
};

test "AnthropicProvider init and deinit" {
    const allocator = std.testing.allocator;
    var provider_instance = AnthropicProvider.init(allocator, .{
        .api_key = "test-key",
        .model = "claude-sonnet-4-20250514",
    });
    defer provider_instance.deinit();

    try std.testing.expectEqualStrings("test-key", provider_instance.api_key);
    try std.testing.expectEqualStrings("claude-sonnet-4-20250514", provider_instance.model);
}

test "buildRequestBody basic message" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var provider_instance = AnthropicProvider.init(std.testing.allocator, .{
        .api_key = "test-key",
    });
    defer provider_instance.deinit();

    const messages = [_]types.Message{
        types.Message.user("Hello"),
    };

    const body = try provider_instance.buildRequestBody(
        allocator,
        &messages,
        null,
        null,
        false,
    );

    try std.testing.expect(std.mem.indexOf(u8, body, "\"role\":\"user\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, body, "Hello") != null);
}
