const std = @import("std");

const Parser = @import("../../osc.zig").Parser;
const Command = @import("../../osc.zig").Command;

const log = std.log.scoped(.osc_smithers);

/// Parse OSC 7777 for smithers agent mode control
pub fn parse(parser: *Parser, _: ?u8) ?*Command {
    const writer = parser.writer orelse {
        parser.state = .invalid;
        return null;
    };
    // ensure that we are sentinel terminated
    writer.writeByte(0) catch {
        parser.state = .invalid;
        return null;
    };
    const data = writer.buffered();

    // Expected format: "smithers:start" or "smithers:stop"
    if (std.mem.startsWith(u8, data, "smithers:")) {
        const subcommand = data["smithers:".len .. data.len - 1]; // exclude null terminator
        if (std.mem.eql(u8, subcommand, "start")) {
            parser.command = .{
                .smithers_mode = .{ .action = .start },
            };
            return &parser.command;
        } else if (std.mem.eql(u8, subcommand, "stop")) {
            parser.command = .{
                .smithers_mode = .{ .action = .stop },
            };
            return &parser.command;
        } else {
            log.warn("unknown smithers subcommand: {s}", .{subcommand});
            parser.state = .invalid;
            return null;
        }
    } else {
        log.warn("OSC 7777 unknown extension: {s}", .{data[0 .. data.len - 1]});
        parser.state = .invalid;
        return null;
    }
}

test "OSC: OSC 7777 smithers start" {
    const testing = std.testing;

    var p: Parser = .init(null);

    const input = "7777;smithers:start";
    for (input) |ch| p.next(ch);

    const cmd = p.end('\x1b').?.*;
    try testing.expect(cmd == .smithers_mode);
    try testing.expectEqual(cmd.smithers_mode.action, .start);
}

test "OSC: OSC 7777 smithers stop" {
    const testing = std.testing;

    var p: Parser = .init(null);

    const input = "7777;smithers:stop";
    for (input) |ch| p.next(ch);

    const cmd = p.end('\x1b').?.*;
    try testing.expect(cmd == .smithers_mode);
    try testing.expectEqual(cmd.smithers_mode.action, .stop);
}

test "OSC: OSC 7777 unknown subcommand" {
    const testing = std.testing;

    var p: Parser = .init(null);

    const input = "7777;smithers:unknown";
    for (input) |ch| p.next(ch);

    const cmd = p.end('\x1b');
    try testing.expect(cmd == null);
}
