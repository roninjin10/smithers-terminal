const std = @import("std");
const registry = @import("registry.zig");

pub const ToolContext = registry.ToolContext;
pub const ToolResult = registry.ToolResult;
pub const ToolDef = registry.ToolDef;
pub const Registry = registry.Registry;

pub const TaskId = u64;

pub const TaskStatus = enum {
    pending,
    running,
    completed,
    failed,
    cancelled,
};

pub const TaskHandle = struct {
    id: TaskId,
    status: TaskStatus,
    result: ?ToolResult,
};

pub const Executor = struct {
    allocator: std.mem.Allocator,
    tool_registry: *const Registry,
    next_task_id: std.atomic.Value(TaskId),
    tasks: std.AutoHashMap(TaskId, TaskHandle),
    mutex: std.Thread.Mutex,

    pub fn init(allocator: std.mem.Allocator, tool_registry: *const Registry) Executor {
        return .{
            .allocator = allocator,
            .tool_registry = tool_registry,
            .next_task_id = std.atomic.Value(TaskId).init(1),
            .tasks = std.AutoHashMap(TaskId, TaskHandle).init(allocator),
            .mutex = .{},
        };
    }

    pub fn deinit(self: *Executor) void {
        self.tasks.deinit();
    }

    pub fn execute(self: *Executor, tool_name: []const u8, input_json: []const u8, ctx: ToolContext) !TaskId {
        const tool = self.tool_registry.get(tool_name) orelse return error.ToolNotFound;

        const task_id = self.next_task_id.fetchAdd(1, .monotonic);

        self.mutex.lock();
        defer self.mutex.unlock();

        try self.tasks.put(task_id, .{
            .id = task_id,
            .status = .running,
            .result = null,
        });

        const result = tool.execute(ctx, input_json) catch |err| {
            if (self.tasks.getPtr(task_id)) |handle| {
                handle.status = .failed;
                handle.result = .{
                    .success = false,
                    .output = @errorName(err),
                };
            }
            return task_id;
        };

        if (self.tasks.getPtr(task_id)) |handle| {
            handle.status = .completed;
            handle.result = result;
        }

        return task_id;
    }

    pub fn poll(self: *Executor, task_id: TaskId) ?TaskHandle {
        self.mutex.lock();
        defer self.mutex.unlock();
        return self.tasks.get(task_id);
    }

    pub fn cancel(self: *Executor, task_id: TaskId) bool {
        self.mutex.lock();
        defer self.mutex.unlock();

        if (self.tasks.getPtr(task_id)) |handle| {
            if (handle.status == .pending or handle.status == .running) {
                handle.status = .cancelled;
                return true;
            }
        }
        return false;
    }

    pub fn removeTask(self: *Executor, task_id: TaskId) bool {
        self.mutex.lock();
        defer self.mutex.unlock();
        return self.tasks.remove(task_id);
    }
};

test "Executor basic operations" {
    const allocator = std.testing.allocator;

    var reg = Registry.init(allocator);
    defer reg.deinit();

    const echo_tool = ToolDef{
        .name = "echo",
        .description = "Echo input",
        .input_schema = "{}",
        .execute = struct {
            fn exec(_: ToolContext, _: []const u8) anyerror!ToolResult {
                return ToolResult{ .success = true, .output = "echoed" };
            }
        }.exec,
    };
    try reg.register(echo_tool);

    var executor = Executor.init(allocator, &reg);
    defer executor.deinit();

    const ctx = ToolContext{
        .cwd = "/tmp",
        .allocator = allocator,
    };

    const task_id = try executor.execute("echo", "{}", ctx);
    const handle = executor.poll(task_id);

    try std.testing.expect(handle != null);
    try std.testing.expectEqual(TaskStatus.completed, handle.?.status);
    try std.testing.expect(handle.?.result != null);
    try std.testing.expectEqualStrings("echoed", handle.?.result.?.output);
}

test "Executor tool not found" {
    const allocator = std.testing.allocator;

    var reg = Registry.init(allocator);
    defer reg.deinit();

    var executor = Executor.init(allocator, &reg);
    defer executor.deinit();

    const ctx = ToolContext{
        .cwd = "/tmp",
        .allocator = allocator,
    };

    const result = executor.execute("nonexistent", "{}", ctx);
    try std.testing.expectError(error.ToolNotFound, result);
}
