const std = @import("std");

pub const ToolContext = struct {
    cwd: []const u8,
    allocator: std.mem.Allocator,
};

pub const ToolResult = struct {
    success: bool,
    output: []const u8,

    pub fn deinit(self: *ToolResult, allocator: std.mem.Allocator) void {
        allocator.free(self.output);
    }
};

pub const ToolFn = *const fn (ctx: ToolContext, input_json: []const u8) anyerror!ToolResult;

pub const ToolDef = struct {
    name: []const u8,
    description: []const u8,
    input_schema: []const u8,
    execute: ToolFn,
};

pub const Registry = struct {
    tools: std.StringHashMap(ToolDef),
    allocator: std.mem.Allocator,

    pub fn init(allocator: std.mem.Allocator) Registry {
        return .{
            .tools = std.StringHashMap(ToolDef).init(allocator),
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *Registry) void {
        self.tools.deinit();
    }

    pub fn register(self: *Registry, tool: ToolDef) !void {
        try self.tools.put(tool.name, tool);
    }

    pub fn get(self: *const Registry, name: []const u8) ?ToolDef {
        return self.tools.get(name);
    }

    pub fn getToolSchemas(self: *const Registry, allocator: std.mem.Allocator) ![]const u8 {
        var tools_array = std.ArrayListUnmanaged(u8){};
        defer tools_array.deinit(allocator);

        try tools_array.appendSlice(allocator, "[");

        var first = true;
        var iter = self.tools.iterator();
        while (iter.next()) |entry| {
            if (!first) {
                try tools_array.appendSlice(allocator, ",");
            }
            first = false;

            try tools_array.appendSlice(allocator, "{\"name\":\"");
            try tools_array.appendSlice(allocator, entry.value_ptr.name);
            try tools_array.appendSlice(allocator, "\",\"description\":\"");
            try tools_array.appendSlice(allocator, entry.value_ptr.description);
            try tools_array.appendSlice(allocator, "\",\"input_schema\":");
            try tools_array.appendSlice(allocator, entry.value_ptr.input_schema);
            try tools_array.appendSlice(allocator, "}");
        }

        try tools_array.appendSlice(allocator, "]");

        return tools_array.toOwnedSlice(allocator);
    }
};

test "Registry basic operations" {
    const allocator = std.testing.allocator;

    var registry = Registry.init(allocator);
    defer registry.deinit();

    const dummy_tool = ToolDef{
        .name = "test_tool",
        .description = "A test tool",
        .input_schema = "{}",
        .execute = struct {
            fn exec(_: ToolContext, _: []const u8) anyerror!ToolResult {
                return ToolResult{ .success = true, .output = "" };
            }
        }.exec,
    };

    try registry.register(dummy_tool);

    const retrieved = registry.get("test_tool");
    try std.testing.expect(retrieved != null);
    try std.testing.expectEqualStrings("test_tool", retrieved.?.name);

    try std.testing.expect(registry.get("nonexistent") == null);
}

test "Registry getToolSchemas" {
    const allocator = std.testing.allocator;

    var registry = Registry.init(allocator);
    defer registry.deinit();

    const tool = ToolDef{
        .name = "bash",
        .description = "Execute shell commands",
        .input_schema = "{\"type\":\"object\"}",
        .execute = struct {
            fn exec(_: ToolContext, _: []const u8) anyerror!ToolResult {
                return ToolResult{ .success = true, .output = "" };
            }
        }.exec,
    };

    try registry.register(tool);

    const schemas = try registry.getToolSchemas(allocator);
    defer allocator.free(schemas);

    try std.testing.expect(std.mem.indexOf(u8, schemas, "bash") != null);
}
