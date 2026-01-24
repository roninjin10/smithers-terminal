const std = @import("std");
const api = @import("api.zig");

pub fn main() !void {
    const allocator = std.heap.c_allocator;
    var buffer: [4096]u8 = undefined;
    const stdout_file: std.fs.File = .stdout();
    var stdout_writer = stdout_file.writer(&buffer);
    const stdout = &stdout_writer.interface;

    const api_key = std.posix.getenv("ANTHROPIC_API_KEY") orelse {
        try stdout.print("Error: ANTHROPIC_API_KEY environment variable not set\n", .{});
        return error.MissingApiKey;
    };

    try stdout.print("Testing libsmithers API...\n\n", .{});

    const session = api.Session.init(null) orelse {
        try stdout.print("Error: Failed to create session\n", .{});
        return error.SessionFailed;
    };
    defer session.deinit();

    try stdout.print("✓ Session created\n", .{});

    const msg_id = session.addMessage(.user, "Hello, what is 2+2?");
    try stdout.print("✓ Message added with ID: {}\n", .{msg_id});

    try stdout.print("\nSending message to Anthropic API...\n", .{});

    const stream = api.Stream.init(
        allocator,
        session,
        "Hello! What is 2+2? Reply in one sentence.",
        api_key,
    ) orelse {
        try stdout.print("Error: Failed to create stream\n", .{});
        return error.StreamFailed;
    };
    defer stream.deinit();

    try stdout.print("✓ Stream created, polling for response...\n\n", .{});
    try stdout.print("Response: ", .{});

    var chunk: api.Chunk = undefined;
    var has_response = false;

    while (true) {
        const has_chunk = stream.poll(&chunk);

        if (has_chunk) {
            if (chunk.is_tool_call) {
                const name = if (chunk.tool_name) |n| std.mem.span(n) else "(unknown)";
                try stdout.print("\n[Tool call: {s}]\n", .{name});
            } else if (chunk.len > 0) {
                const text = chunk.text[0..chunk.len];
                try stdout.print("{s}", .{text});
                has_response = true;
            }
        } else {
            break;
        }

        std.Thread.sleep(10 * std.time.ns_per_ms);
    }

    if (has_response) {
        try stdout.print("\n\n✓ API test successful!\n", .{});
    } else if (stream.err_message) |err| {
        try stdout.print("\n\nError: {s}\n", .{err});
    } else {
        try stdout.print("\n\nNo response received\n", .{});
    }
    try stdout.flush();
}
