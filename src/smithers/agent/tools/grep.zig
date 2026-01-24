const std = @import("std");
const registry = @import("registry.zig");

pub const ToolContext = registry.ToolContext;
pub const ToolResult = registry.ToolResult;
pub const ToolDef = registry.ToolDef;

pub const input_schema =
    \\{
    \\  "type": "object",
    \\  "properties": {
    \\    "pattern": {
    \\      "type": "string",
    \\      "description": "The pattern to search for (regex)"
    \\    },
    \\    "path": {
    \\      "type": "string",
    \\      "description": "The file or directory path to search in"
    \\    },
    \\    "glob": {
    \\      "type": "string",
    \\      "description": "The glob pattern to search for"
    \\    },
    \\    "caseSensitive": {
    \\      "type": "boolean",
    \\      "description": "Whether to search case-sensitively"
    \\    },
    \\    "literal": {
    \\      "type": "boolean",
    \\      "description": "Whether to treat pattern as literal string"
    \\    }
    \\  },
    \\  "required": ["pattern"]
    \\}
;

fn execute(ctx: ToolContext, input_json: []const u8) anyerror!ToolResult {
    const allocator = ctx.allocator;

    const parsed = std.json.parseFromSlice(struct {
        pattern: []const u8,
        path: ?[]const u8 = null,
        @"glob": ?[]const u8 = null,
        caseSensitive: ?bool = null,
        literal: ?bool = null,
    }, allocator, input_json, .{}) catch {
        return ToolResult{ .success = false, .output = "Invalid JSON input" };
    };
    defer parsed.deinit();

    const input = parsed.value;
    const search_path = input.path orelse ctx.cwd;
    const case_sensitive = input.caseSensitive orelse false;

    var args: std.ArrayListUnmanaged([]const u8) = .empty;
    defer args.deinit(allocator);

    args.append(allocator, "rg") catch {};
    args.append(allocator, "--line-number") catch {};
    args.append(allocator, "--no-heading") catch {};
    args.append(allocator, "--max-count=10") catch {};

    if (!case_sensitive) {
        args.append(allocator, "-i") catch {};
    }

    if (input.literal orelse false) {
        args.append(allocator, "-F") catch {};
    }

    if (input.@"glob") |glob_pattern| {
        args.append(allocator, "-g") catch {};
        args.append(allocator, glob_pattern) catch {};
    }

    args.append(allocator, "--") catch {};
    args.append(allocator, input.pattern) catch {};
    args.append(allocator, search_path) catch {};

    var child = std.process.Child.init(args.items, allocator);
    child.cwd = ctx.cwd;
    child.stdout_behavior = .Pipe;
    child.stderr_behavior = .Pipe;

    child.spawn() catch |err| {
        if (err == error.FileNotFound) {
            return fallbackGrep(allocator, input.pattern, search_path, case_sensitive);
        }
        const msg = std.fmt.allocPrint(allocator, "Failed to spawn ripgrep: {s}", .{@errorName(err)}) catch
            return ToolResult{ .success = false, .output = "Failed to spawn ripgrep" };
        return ToolResult{ .success = false, .output = msg };
    };

    const stdout = child.stdout.?.readToEndAlloc(allocator, 1024 * 1024) catch "";
    _ = child.wait() catch {};

    if (stdout.len == 0) {
        return ToolResult{ .success = true, .output = "No matches found" };
    }

    return ToolResult{ .success = true, .output = stdout };
}

fn fallbackGrep(allocator: std.mem.Allocator, pattern: []const u8, search_path: []const u8, case_sensitive: bool) ToolResult {
    _ = case_sensitive;
    var results: std.ArrayListUnmanaged(u8) = .empty;

    const file_stat = std.fs.openFileAbsolute(search_path, .{}) catch |err| {
        if (err == error.IsDir) {
            const dir = std.fs.openDirAbsolute(search_path, .{ .iterate = true }) catch {
                return ToolResult{ .success = false, .output = "Failed to open directory" };
            };

            var walker = dir.walk(allocator) catch {
                return ToolResult{ .success = false, .output = "Failed to walk directory" };
            };
            defer walker.deinit();

            var count: usize = 0;
            while (walker.next() catch null) |entry| {
                if (entry.kind != .file) continue;
                if (count >= 100) break;

                const full_path = std.fmt.allocPrint(allocator, "{s}/{s}", .{ search_path, entry.path }) catch continue;
                defer allocator.free(full_path);

                if (grepFile(allocator, full_path, pattern, &results, entry.path)) {
                    count += 1;
                }
            }

            if (results.items.len == 0) {
                return ToolResult{ .success = true, .output = "No matches found" };
            }

            return ToolResult{ .success = true, .output = results.toOwnedSlice(allocator) catch "" };
        }
        return ToolResult{ .success = false, .output = "Path not found" };
    };
    file_stat.close();

    _ = grepFile(allocator, search_path, pattern, &results, search_path);

    if (results.items.len == 0) {
        return ToolResult{ .success = true, .output = "No matches found" };
    }

    return ToolResult{ .success = true, .output = results.toOwnedSlice(allocator) catch "" };
}

fn grepFile(allocator: std.mem.Allocator, path: []const u8, pattern: []const u8, results: *std.ArrayListUnmanaged(u8), display_path: []const u8) bool {
    const file = std.fs.openFileAbsolute(path, .{}) catch return false;
    defer file.close();

    const content = file.readToEndAlloc(allocator, 10 * 1024 * 1024) catch return false;
    defer allocator.free(content);

    var found = false;
    var line_num: usize = 1;
    var start: usize = 0;

    for (content, 0..) |c, i| {
        if (c == '\n' or i == content.len - 1) {
            const end = if (c == '\n') i else i + 1;
            const line = content[start..end];

            if (std.mem.indexOf(u8, line, pattern) != null) {
                const entry = std.fmt.allocPrint(allocator, "{s}:{d}:{s}\n", .{ display_path, line_num, line }) catch continue;
                results.appendSlice(allocator, entry) catch {};
                allocator.free(entry);
                found = true;
            }

            line_num += 1;
            start = i + 1;
        }
    }

    return found;
}

pub const tool_def = ToolDef{
    .name = "Grep",
    .description = "Search for exact text patterns in files using ripgrep",
    .input_schema = input_schema,
    .execute = execute,
};

test "grep tool definition" {
    try std.testing.expectEqualStrings("Grep", tool_def.name);
}
