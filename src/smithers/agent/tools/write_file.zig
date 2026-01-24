const std = @import("std");
const registry = @import("registry.zig");

pub const ToolContext = registry.ToolContext;
pub const ToolResult = registry.ToolResult;
pub const ToolDef = registry.ToolDef;

pub const input_schema =
    \\{
    \\  "type": "object",
    \\  "properties": {
    \\    "path": {
    \\      "type": "string",
    \\      "description": "The absolute path to the file to write"
    \\    },
    \\    "content": {
    \\      "type": "string",
    \\      "description": "The content to write to the file"
    \\    }
    \\  },
    \\  "required": ["path", "content"]
    \\}
;

fn execute(ctx: ToolContext, input_json: []const u8) anyerror!ToolResult {
    const allocator = ctx.allocator;

    const parsed = std.json.parseFromSlice(struct {
        path: []const u8,
        content: []const u8,
    }, allocator, input_json, .{}) catch {
        return ToolResult{ .success = false, .output = "Invalid JSON input" };
    };
    defer parsed.deinit();

    const input = parsed.value;

    if (std.fs.path.dirname(input.path)) |dir| {
        std.fs.makeDirAbsolute(dir) catch |err| switch (err) {
            error.PathAlreadyExists => {},
            else => {
                const msg = std.fmt.allocPrint(allocator, "Failed to create directory '{s}': {s}", .{ dir, @errorName(err) }) catch
                    return ToolResult{ .success = false, .output = "Failed to create directory" };
                return ToolResult{ .success = false, .output = msg };
            },
        };
    }

    const file = std.fs.createFileAbsolute(input.path, .{}) catch |err| {
        const msg = std.fmt.allocPrint(allocator, "Failed to create file '{s}': {s}", .{ input.path, @errorName(err) }) catch
            return ToolResult{ .success = false, .output = "Failed to create file" };
        return ToolResult{ .success = false, .output = msg };
    };
    defer file.close();

    file.writeAll(input.content) catch |err| {
        const msg = std.fmt.allocPrint(allocator, "Failed to write to file: {s}", .{@errorName(err)}) catch
            return ToolResult{ .success = false, .output = "Failed to write to file" };
        return ToolResult{ .success = false, .output = msg };
    };

    const msg = std.fmt.allocPrint(allocator, "Successfully wrote {d} bytes to {s}", .{ input.content.len, input.path }) catch
        return ToolResult{ .success = true, .output = "File written successfully" };
    return ToolResult{ .success = true, .output = msg };
}

pub const tool_def = ToolDef{
    .name = "create_file",
    .description = "Create or overwrite a file in the workspace",
    .input_schema = input_schema,
    .execute = execute,
};

test "write_file tool definition" {
    try std.testing.expectEqualStrings("create_file", tool_def.name);
}
