const std = @import("std");
const registry = @import("registry.zig");

pub const ToolContext = registry.ToolContext;
pub const ToolResult = registry.ToolResult;
pub const ToolDef = registry.ToolDef;

pub const input_schema =
    \\{
    \\  "type": "object",
    \\  "properties": {
    \\    "filePattern": {
    \\      "type": "string",
    \\      "description": "Glob pattern like **/*.js or src/**/*.ts to match files"
    \\    },
    \\    "limit": {
    \\      "type": "number",
    \\      "description": "Maximum number of results to return"
    \\    },
    \\    "offset": {
    \\      "type": "number",
    \\      "description": "Number of results to skip (for pagination)"
    \\    }
    \\  },
    \\  "required": ["filePattern"]
    \\}
;

fn execute(ctx: ToolContext, input_json: []const u8) anyerror!ToolResult {
    const allocator = ctx.allocator;

    const parsed = std.json.parseFromSlice(struct {
        filePattern: []const u8,
        limit: ?usize = null,
        offset: ?usize = null,
    }, allocator, input_json, .{}) catch {
        return ToolResult{ .success = false, .output = "Invalid JSON input" };
    };
    defer parsed.deinit();

    const input = parsed.value;
    const limit = input.limit orelse 100;
    const offset = input.offset orelse 0;

    var results: std.ArrayListUnmanaged(u8) = .empty;
    var count: usize = 0;
    var skipped: usize = 0;

    const dir = std.fs.openDirAbsolute(ctx.cwd, .{ .iterate = true }) catch |err| {
        const msg = std.fmt.allocPrint(allocator, "Failed to open directory: {s}", .{@errorName(err)}) catch
            return ToolResult{ .success = false, .output = "Failed to open directory" };
        return ToolResult{ .success = false, .output = msg };
    };

    var walker = dir.walk(allocator) catch |err| {
        const msg = std.fmt.allocPrint(allocator, "Failed to walk directory: {s}", .{@errorName(err)}) catch
            return ToolResult{ .success = false, .output = "Failed to walk directory" };
        return ToolResult{ .success = false, .output = msg };
    };
    defer walker.deinit();

    while (walker.next() catch null) |entry| {
        if (entry.kind != .file) continue;

        if (matchGlob(input.filePattern, entry.path)) {
            if (skipped < offset) {
                skipped += 1;
                continue;
            }
            if (count >= limit) break;

            results.appendSlice(allocator, entry.path) catch {};
            results.append(allocator, '\n') catch {};
            count += 1;
        }
    }

    if (count == 0) {
        return ToolResult{ .success = true, .output = "No files matched the pattern" };
    }

    return ToolResult{ .success = true, .output = results.toOwnedSlice(allocator) catch "" };
}

fn matchGlob(pattern: []const u8, path: []const u8) bool {
    if (std.mem.indexOf(u8, pattern, "**")) |idx| {
        const prefix = pattern[0..idx];
        const suffix = pattern[idx + 2 ..];

        if (prefix.len > 0 and !std.mem.startsWith(u8, path, prefix)) {
            return false;
        }

        if (suffix.len > 0) {
            const clean_suffix = if (suffix[0] == '/') suffix[1..] else suffix;
            if (std.mem.indexOf(u8, clean_suffix, "*")) |star_idx| {
                const ext = clean_suffix[star_idx + 1 ..];
                return std.mem.endsWith(u8, path, ext);
            }
            return std.mem.endsWith(u8, path, clean_suffix);
        }
        return true;
    }

    if (std.mem.indexOf(u8, pattern, "*")) |idx| {
        const prefix = pattern[0..idx];
        const suffix = pattern[idx + 1 ..];
        return std.mem.startsWith(u8, path, prefix) and std.mem.endsWith(u8, path, suffix);
    }

    return std.mem.eql(u8, pattern, path);
}

pub const tool_def = ToolDef{
    .name = "glob",
    .description = "Find files by name patterns across the codebase",
    .input_schema = input_schema,
    .execute = execute,
};

test "glob tool definition" {
    try std.testing.expectEqualStrings("glob", tool_def.name);
}
