const std = @import("std");

pub fn main() !void {
    var buffer: [1024]u8 = undefined;
    const stdout_file: std.fs.File = .stdout();
    var stdout_writer = stdout_file.writer(&buffer);
    const stdout = &stdout_writer.interface;

    // Check for arguments
    var args = std.process.args();
    _ = args.skip(); // Skip program name

    if (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "stop") or std.mem.eql(u8, arg, "--stop")) {
            try stdout.print("\x1b]7777;smithers:stop\x07", .{});
            try stdout.flush();
            return;
        }
        if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
            try stdout.print(
                \\Smithers - AI coding agent for terminal
                \\
                \\Usage: smithers [command]
                \\
                \\Commands:
                \\  (none)    Activate agent mode
                \\  stop      Deactivate agent mode
                \\  --help    Show this help
                \\
            , .{});
            try stdout.flush();
            return;
        }
    }

    try stdout.print("\x1b]7777;smithers:start\x07", .{});
    try stdout.flush();
}
