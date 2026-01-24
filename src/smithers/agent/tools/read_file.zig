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
    \\      "description": "The absolute path to the file to read"
    \\    },
    \\    "read_range": {
    \\      "type": "array",
    \\      "items": {"type": "number"},
    \\      "minItems": 2,
    \\      "maxItems": 2,
    \\      "description": "Start and end line numbers (1-indexed)"
    \\    }
    \\  },
    \\  "required": ["path"]
    \\}
;

fn execute(ctx: ToolContext, input_json: []const u8) anyerror!ToolResult {
    const allocator = ctx.allocator;

    const parsed = std.json.parseFromSlice(struct {
        path: []const u8,
        read_range: ?[2]usize = null,
    }, allocator, input_json, .{}) catch {
        return ToolResult{ .success = false, .output = "Invalid JSON input" };
    };
    defer parsed.deinit();

    const input = parsed.value;

    const file = std.fs.openFileAbsolute(input.path, .{}) catch |err| {
        const msg = std.fmt.allocPrint(allocator, "Failed to open file '{s}': {s}", .{ input.path, @errorName(err) }) catch
            return ToolResult{ .success = false, .output = "Failed to open file" };
        return ToolResult{ .success = false, .output = msg };
    };
    defer file.close();

    const content = file.readToEndAlloc(allocator, 10 * 1024 * 1024) catch |err| {
        const msg = std.fmt.allocPrint(allocator, "Failed to read file: {s}", .{@errorName(err)}) catch
            return ToolResult{ .success = false, .output = "Failed to read file" };
        return ToolResult{ .success = false, .output = msg };
    };

    if (input.read_range) |range| {
        var lines: std.ArrayListUnmanaged(u8) = .empty;

        var line_num: usize = 1;
        var start: usize = 0;
        for (content, 0..) |c, i| {
            if (c == '\n' or i == content.len - 1) {
                const end = if (c == '\n') i else i + 1;
                if (line_num >= range[0] and line_num <= range[1]) {
                    const line_prefix = std.fmt.allocPrint(allocator, "{d}: ", .{line_num}) catch "";
                    lines.appendSlice(allocator, line_prefix) catch {};
                    allocator.free(line_prefix);
                    lines.appendSlice(allocator, content[start..end]) catch {};
                    lines.append(allocator, '\n') catch {};
                }
                line_num += 1;
                start = i + 1;
                if (line_num > range[1]) break;
            }
        }

        allocator.free(content);
        return ToolResult{ .success = true, .output = lines.toOwnedSlice(allocator) catch "" };
    }

    var lines: std.ArrayListUnmanaged(u8) = .empty;
    var line_num: usize = 1;
    var start: usize = 0;
    for (content, 0..) |c, i| {
        if (c == '\n' or i == content.len - 1) {
            const end = if (c == '\n') i else i + 1;
            const line_prefix = std.fmt.allocPrint(allocator, "{d}: ", .{line_num}) catch "";
            lines.appendSlice(allocator, line_prefix) catch {};
            allocator.free(line_prefix);
            lines.appendSlice(allocator, content[start..end]) catch {};
            lines.append(allocator, '\n') catch {};
            line_num += 1;
            start = i + 1;
        }
    }

    allocator.free(content);
    return ToolResult{ .success = true, .output = lines.toOwnedSlice(allocator) catch "" };
}

pub const tool_def = ToolDef{
    .name = "Read",
    .description = "Read a file from the file system",
    .input_schema = input_schema,
    .execute = execute,
};

test "read_file tool definition" {
    try std.testing.expectEqualStrings("Read", tool_def.name);
}
