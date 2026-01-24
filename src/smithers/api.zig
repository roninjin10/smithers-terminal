const std = @import("std");
const db = @import("db.zig");
const agent_types = @import("agent/types.zig");
const anthropic = @import("agent/anthropic.zig");
const provider_mod = @import("agent/provider.zig");
const tools_mod = @import("agent/tools.zig");

const log = std.log.scoped(.smithers_api);

pub const Role = enum(c_int) {
    user = 0,
    assistant = 1,
    system = 2,

    pub fn toDbRole(self: Role) db.Role {
        return switch (self) {
            .user => .user,
            .assistant => .assistant,
            .system => .system,
        };
    }

    pub fn toAgentRole(self: Role) agent_types.Role {
        return switch (self) {
            .user => .user,
            .assistant => .assistant,
            .system => .system,
        };
    }
};

pub const Chunk = extern struct {
    text: [*c]const u8,
    len: usize,
    is_tool_call: bool,
    tool_name: [*c]const u8,
    tool_input: [*c]const u8,
};

pub const ToolResult = extern struct {
    success: bool,
    output: [*c]const u8,
    output_len: usize,
};

pub const Session = struct {
    database: db.Database,
    allocator: std.mem.Allocator,

    pub fn init(db_path: [*c]const u8) ?*Session {
        const allocator = std.heap.c_allocator;

        const path: ?[:0]const u8 = if (db_path) |p| std.mem.span(p) else null;

        const database = db.Database.init(allocator, path) catch |err| {
            log.err("Failed to init database: {}", .{err});
            return null;
        };

        const session = allocator.create(Session) catch return null;
        session.* = .{
            .database = database,
            .allocator = allocator,
        };
        return session;
    }

    pub fn deinit(self: *Session) void {
        self.database.deinit();
        self.allocator.destroy(self);
    }

    pub fn addMessage(self: *Session, role: Role, content: [*c]const u8) i64 {
        const content_slice = if (content) |c| std.mem.span(c) else "";
        return self.database.addMessage(role.toDbRole(), content_slice) catch -1;
    }

    pub fn clearMessages(self: *Session) void {
        self.database.clearSession() catch {};
    }

    pub fn getMessages(self: *Session) ![]db.Message {
        return self.database.getMessages(self.allocator);
    }
};

pub const Stream = struct {
    allocator: std.mem.Allocator,
    provider: anthropic.AnthropicProvider,
    thread: ?std.Thread,
    mutex: std.Thread.Mutex,
    chunks: std.ArrayList(ChunkData),
    done: bool,
    err_message: ?[]const u8,
    err_message_owned: bool,

    const ChunkData = struct {
        text: ?[]const u8,
        tool_name: ?[]const u8,
        tool_input: ?[]const u8,
        is_tool_call: bool,
    };

    pub fn init(
        allocator: std.mem.Allocator,
        session: *Session,
        message: []const u8,
        api_key: []const u8,
    ) ?*Stream {
        const stream = allocator.create(Stream) catch return null;
        stream.* = .{
            .allocator = allocator,
            .provider = anthropic.AnthropicProvider.init(allocator, .{
                .api_key = api_key,
                .model = "claude-sonnet-4-20250514",
                .max_tokens = 8192,
                .system_prompt = "You are a helpful coding assistant.",
            }),
            .thread = null,
            .mutex = .{},
            .chunks = .empty,
            .done = false,
            .err_message = null,
            .err_message_owned = false,
        };

        const db_messages = session.getMessages() catch {
            stream.done = true;
            stream.err_message = "Failed to get messages";
            stream.err_message_owned = false;
            return stream;
        };
        defer db.Database.freeMessages(allocator, db_messages);

        var agent_messages: std.ArrayList(agent_types.Message) = .empty;
        defer agent_messages.deinit(allocator);

        for (db_messages) |msg| {
            const role: agent_types.Role = switch (msg.role) {
                .user => .user,
                .assistant => .assistant,
                .system => .system,
            };
            agent_messages.append(allocator, .{ .role = role, .content = msg.content }) catch continue;
        }

        agent_messages.append(allocator, agent_types.Message.user(message)) catch {
            stream.done = true;
            stream.err_message = "Failed to add message";
            stream.err_message_owned = false;
            return stream;
        };

        const messages_copy = allocator.dupe(agent_types.Message, agent_messages.items) catch {
            stream.done = true;
            stream.err_message = "Out of memory";
            stream.err_message_owned = false;
            return stream;
        };

        const StreamContext = struct {
            stream_ptr: *Stream,
            messages: []agent_types.Message,
        };

        const context = allocator.create(StreamContext) catch {
            allocator.free(messages_copy);
            stream.done = true;
            stream.err_message = "Out of memory";
            stream.err_message_owned = false;
            return stream;
        };
        context.* = .{
            .stream_ptr = stream,
            .messages = messages_copy,
        };

        stream.thread = std.Thread.spawn(.{}, struct {
            fn run(ctx: *StreamContext) void {
                defer ctx.stream_ptr.allocator.destroy(ctx);
                defer ctx.stream_ptr.allocator.free(ctx.messages);

                ctx.stream_ptr.provider.streamMessage(
                    ctx.messages,
                    null,
                    null,
                    streamCallback,
                    ctx.stream_ptr,
                ) catch |err| {
                    ctx.stream_ptr.mutex.lock();
                    defer ctx.stream_ptr.mutex.unlock();
                    ctx.stream_ptr.err_message = @errorName(err);
                    ctx.stream_ptr.err_message_owned = false;
                    ctx.stream_ptr.done = true;
                };
            }
        }.run, .{context}) catch {
            allocator.destroy(context);
            allocator.free(messages_copy);
            stream.done = true;
            stream.err_message = "Failed to spawn thread";
            stream.err_message_owned = false;
            return stream;
        };

        return stream;
    }

    fn streamCallback(chunk: agent_types.StreamChunk, context: ?*anyopaque) void {
        const stream: *Stream = @ptrCast(@alignCast(context.?));

        stream.mutex.lock();
        defer stream.mutex.unlock();

        switch (chunk) {
            .text => |text| {
                const text_copy = stream.allocator.dupe(u8, text) catch return;
                stream.chunks.append(stream.allocator, .{
                    .text = text_copy,
                    .tool_name = null,
                    .tool_input = null,
                    .is_tool_call = false,
                }) catch {
                    stream.allocator.free(text_copy);
                };
            },
            .tool_call => |tc| {
                const name_copy = stream.allocator.dupe(u8, tc.name) catch return;
                const input_copy = stream.allocator.dupe(u8, tc.input) catch {
                    stream.allocator.free(name_copy);
                    return;
                };
                stream.chunks.append(stream.allocator, .{
                    .text = null,
                    .tool_name = name_copy,
                    .tool_input = input_copy,
                    .is_tool_call = true,
                }) catch {
                    stream.allocator.free(name_copy);
                    stream.allocator.free(input_copy);
                };
            },
            .done => {
                stream.done = true;
            },
            .err => |msg| {
                stream.err_message = stream.allocator.dupe(u8, msg) catch null;
                stream.err_message_owned = stream.err_message != null;
                stream.done = true;
            },
        }
    }

    pub fn poll(self: *Stream, out: *Chunk) bool {
        self.mutex.lock();
        defer self.mutex.unlock();

        if (self.chunks.items.len > 0) {
            const chunk_data = self.chunks.orderedRemove(0);
            out.* = .{
                .text = if (chunk_data.text) |t| t.ptr else null,
                .len = if (chunk_data.text) |t| t.len else 0,
                .is_tool_call = chunk_data.is_tool_call,
                .tool_name = if (chunk_data.tool_name) |n| n.ptr else null,
                .tool_input = if (chunk_data.tool_input) |i| i.ptr else null,
            };
            return true;
        }

        if (self.done) {
            return false;
        }

        out.* = std.mem.zeroes(Chunk);
        return true;
    }

    pub fn deinit(self: *Stream) void {
        if (self.thread) |t| {
            t.join();
        }

        for (self.chunks.items) |chunk_data| {
            if (chunk_data.text) |t| self.allocator.free(t);
            if (chunk_data.tool_name) |n| self.allocator.free(n);
            if (chunk_data.tool_input) |i| self.allocator.free(i);
        }
        self.chunks.deinit(self.allocator);

        if (self.err_message) |msg| {
            if (self.err_message_owned) {
                self.allocator.free(msg);
            }
        }

        self.provider.deinit();
        self.allocator.destroy(self);
    }
};

pub const ToolExec = struct {
    allocator: std.mem.Allocator,
    name: []const u8,
    input: []const u8,
    thread: ?std.Thread,
    mutex: std.Thread.Mutex,
    result: ?ToolExecResult,
    done: bool,
    cwd: []const u8,

    const ToolExecResult = struct {
        success: bool,
        output: []const u8,
    };

    pub fn init(name: [*c]const u8, input_json: [*c]const u8) ?*ToolExec {
        return initWithCwd(name, input_json, null);
    }

    pub fn initWithCwd(name: [*c]const u8, input_json: [*c]const u8, cwd: ?[*c]const u8) ?*ToolExec {
        const allocator = std.heap.c_allocator;

        const name_slice = if (name) |n| std.mem.span(n) else return null;
        const input_slice = if (input_json) |i| std.mem.span(i) else "{}";
        const cwd_slice = if (cwd) |c| std.mem.span(c) else std.fs.cwd().realpathAlloc(allocator, ".") catch "/";

        const exec = allocator.create(ToolExec) catch return null;
        exec.* = .{
            .allocator = allocator,
            .name = allocator.dupe(u8, name_slice) catch {
                allocator.destroy(exec);
                return null;
            },
            .input = allocator.dupe(u8, input_slice) catch {
                allocator.free(exec.name);
                allocator.destroy(exec);
                return null;
            },
            .cwd = allocator.dupe(u8, cwd_slice) catch {
                allocator.free(exec.name);
                allocator.free(exec.input);
                allocator.destroy(exec);
                return null;
            },
            .thread = null,
            .mutex = .{},
            .result = null,
            .done = false,
        };

        exec.thread = std.Thread.spawn(.{}, struct {
            fn run(e: *ToolExec) void {
                var registry = tools_mod.Registry.init(e.allocator);
                defer registry.deinit();

                tools_mod.registerBuiltinTools(&registry) catch {
                    e.mutex.lock();
                    defer e.mutex.unlock();
                    e.result = .{ .success = false, .output = "Failed to register tools" };
                    e.done = true;
                    return;
                };

                const tool = registry.get(e.name) orelse {
                    e.mutex.lock();
                    defer e.mutex.unlock();
                    const msg = std.fmt.allocPrint(e.allocator, "Tool not found: {s}", .{e.name}) catch "Tool not found";
                    e.result = .{ .success = false, .output = msg };
                    e.done = true;
                    return;
                };

                const ctx = tools_mod.ToolContext{
                    .cwd = e.cwd,
                    .allocator = e.allocator,
                };

                const tool_result = tool.execute(ctx, e.input) catch |err| {
                    e.mutex.lock();
                    defer e.mutex.unlock();
                    const msg = std.fmt.allocPrint(e.allocator, "Tool execution failed: {s}", .{@errorName(err)}) catch "Execution failed";
                    e.result = .{ .success = false, .output = msg };
                    e.done = true;
                    return;
                };

                e.mutex.lock();
                defer e.mutex.unlock();
                e.result = .{
                    .success = tool_result.success,
                    .output = tool_result.output,
                };
                e.done = true;
            }
        }.run, .{exec}) catch {
            exec.done = true;
            exec.result = .{ .success = false, .output = "Failed to spawn thread" };
            return exec;
        };

        return exec;
    }

    pub fn poll(self: *ToolExec, out: *ToolResult) bool {
        self.mutex.lock();
        defer self.mutex.unlock();

        if (self.result) |r| {
            out.* = .{
                .success = r.success,
                .output = r.output.ptr,
                .output_len = r.output.len,
            };
            return true;
        }

        return false;
    }

    pub fn deinit(self: *ToolExec) void {
        if (self.thread) |t| {
            t.join();
        }

        self.allocator.free(self.name);
        self.allocator.free(self.input);
        self.allocator.free(self.cwd);

        if (self.result) |r| {
            if (r.output.len > 0 and std.mem.indexOfScalar(u8, r.output, 0) == null) {
                self.allocator.free(r.output);
            }
        }

        self.allocator.destroy(self);
    }
};

// C API exports
pub export fn smithers_session_new(db_path: [*c]const u8) ?*Session {
    return Session.init(db_path);
}

pub export fn smithers_session_free(session: *Session) void {
    session.deinit();
}

pub export fn smithers_add_message(session: *Session, role: Role, content: [*c]const u8) i64 {
    return session.addMessage(role, content);
}

pub export fn smithers_clear_messages(session: *Session) void {
    session.clearMessages();
}

pub export fn smithers_send_message(session: *Session, message: [*c]const u8, api_key: [*c]const u8) ?*Stream {
    const allocator = std.heap.c_allocator;
    const msg_slice = if (message) |m| std.mem.span(m) else return null;
    const key_slice = if (api_key) |k| std.mem.span(k) else return null;

    return Stream.init(allocator, session, msg_slice, key_slice);
}

pub export fn smithers_stream_poll(stream: *Stream, out: *Chunk) bool {
    return stream.poll(out);
}

pub export fn smithers_stream_free(stream: *Stream) void {
    stream.deinit();
}

pub export fn smithers_execute_tool(name: [*c]const u8, input_json: [*c]const u8) ?*ToolExec {
    return ToolExec.init(name, input_json);
}

pub export fn smithers_tool_poll(exec: *ToolExec, out: *ToolResult) bool {
    return exec.poll(out);
}

pub export fn smithers_tool_free(exec: *ToolExec) void {
    exec.deinit();
}

test "api compiles" {
    _ = smithers_session_new;
    _ = smithers_session_free;
    _ = smithers_add_message;
    _ = smithers_clear_messages;
    _ = smithers_send_message;
    _ = smithers_stream_poll;
    _ = smithers_stream_free;
    _ = smithers_execute_tool;
    _ = smithers_tool_poll;
    _ = smithers_tool_free;
}
