const std = @import("std");
const registry = @import("registry.zig");

pub const ToolContext = registry.ToolContext;
pub const ToolResult = registry.ToolResult;
pub const ToolDef = registry.ToolDef;

pub const input_schema =
    \\{
    \\  "type": "object",
    \\  "properties": {
    \\    "cmd": {
    \\      "type": "string",
    \\      "description": "The shell command to execute"
    \\    },
    \\    "cwd": {
    \\      "type": "string",
    \\      "description": "Working directory for the command"
    \\    }
    \\  },
    \\  "required": ["cmd"]
    \\}
;

fn execute(ctx: ToolContext, input_json: []const u8) anyerror!ToolResult {
    const allocator = ctx.allocator;

    const parsed = std.json.parseFromSlice(struct {
        cmd: []const u8,
        cwd: ?[]const u8 = null,
    }, allocator, input_json, .{}) catch {
        return ToolResult{ .success = false, .output = "Invalid JSON input" };
    };
    defer parsed.deinit();

    const input = parsed.value;
    const working_dir = input.cwd orelse ctx.cwd;

    var child = std.process.Child.init(&.{ "/bin/bash", "-c", input.cmd }, allocator);
    child.cwd = working_dir;
    child.stdout_behavior = .Pipe;
    child.stderr_behavior = .Pipe;

    child.spawn() catch |err| {
        const msg = std.fmt.allocPrint(allocator, "Failed to spawn process: {s}", .{@errorName(err)}) catch
            return ToolResult{ .success = false, .output = "Failed to spawn process" };
        return ToolResult{ .success = false, .output = msg };
    };

    const stdout = child.stdout.?.readToEndAlloc(allocator, 1024 * 1024) catch "";
    const stderr = child.stderr.?.readToEndAlloc(allocator, 1024 * 1024) catch "";
    defer if (stderr.len > 0 and stdout.len > 0) allocator.free(stderr);

    const result = child.wait() catch |err| {
        const msg = std.fmt.allocPrint(allocator, "Failed to wait for process: {s}", .{@errorName(err)}) catch
            return ToolResult{ .success = false, .output = "Failed to wait for process" };
        return ToolResult{ .success = false, .output = msg };
    };

    const success = result.Exited == 0;

    if (stderr.len > 0 and stdout.len == 0) {
        return ToolResult{ .success = success, .output = stderr };
    }

    if (stderr.len > 0) {
        const combined = std.fmt.allocPrint(allocator, "{s}\n{s}", .{ stdout, stderr }) catch stdout;
        allocator.free(stdout);
        return ToolResult{ .success = success, .output = combined };
    }

    return ToolResult{ .success = success, .output = stdout };
}

pub const tool_def = ToolDef{
    .name = "Bash",
    .description = "Execute shell commands using bash",
    .input_schema = input_schema,
    .execute = execute,
};

test "bash tool definition" {
    try std.testing.expectEqualStrings("Bash", tool_def.name);
}
