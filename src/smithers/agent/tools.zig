pub const registry = @import("tools/registry.zig");
pub const executor = @import("tools/executor.zig");

pub const bash = @import("tools/bash.zig");
pub const read_file = @import("tools/read_file.zig");
pub const write_file = @import("tools/write_file.zig");
pub const glob = @import("tools/glob.zig");
pub const grep = @import("tools/grep.zig");

pub const Registry = registry.Registry;
pub const Executor = executor.Executor;
pub const ToolDef = registry.ToolDef;
pub const ToolResult = registry.ToolResult;
pub const ToolContext = registry.ToolContext;

pub fn registerBuiltinTools(reg: *Registry) !void {
    try reg.register(bash.tool_def);
    try reg.register(read_file.tool_def);
    try reg.register(write_file.tool_def);
    try reg.register(glob.tool_def);
    try reg.register(grep.tool_def);
}

test {
    _ = registry;
    _ = executor;
    _ = bash;
    _ = read_file;
    _ = write_file;
    _ = glob;
    _ = grep;
}
