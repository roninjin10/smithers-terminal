const std = @import("std");
const c = @cImport({
    @cInclude("sqlite3.h");
});

pub const Role = enum {
    user,
    assistant,
    system,

    pub fn toString(self: Role) [:0]const u8 {
        return switch (self) {
            .user => "user",
            .assistant => "assistant",
            .system => "system",
        };
    }

    pub fn fromString(s: []const u8) ?Role {
        if (std.mem.eql(u8, s, "user")) return .user;
        if (std.mem.eql(u8, s, "assistant")) return .assistant;
        if (std.mem.eql(u8, s, "system")) return .system;
        return null;
    }
};

pub const Message = struct {
    id: i64,
    session_id: i64,
    role: Role,
    content: []const u8,
    created_at: i64,
};

pub const Session = struct {
    id: i64,
    created_at: i64,
    updated_at: i64,
};

pub const Error = error{
    SqliteError,
    SqliteBusy,
    SqliteConstraint,
    OutOfMemory,
};

pub const Database = struct {
    db: *c.sqlite3,
    allocator: std.mem.Allocator,
    current_session_id: i64,

    const Self = @This();

    pub fn init(allocator: std.mem.Allocator, path: ?[:0]const u8) Error!Self {
        var db: ?*c.sqlite3 = null;
        const db_path = path orelse ":memory:";
        const result = c.sqlite3_open(db_path.ptr, &db);
        if (result != c.SQLITE_OK) {
            if (db) |d| _ = c.sqlite3_close(d);
            return error.SqliteError;
        }

        var self = Self{
            .db = db.?,
            .allocator = allocator,
            .current_session_id = 1,
        };

        try self.execSimple(
            \\CREATE TABLE IF NOT EXISTS sessions (
            \\    id INTEGER PRIMARY KEY AUTOINCREMENT,
            \\    created_at INTEGER NOT NULL DEFAULT (strftime('%s', 'now')),
            \\    updated_at INTEGER NOT NULL DEFAULT (strftime('%s', 'now'))
            \\)
        );

        try self.execSimple(
            \\CREATE TABLE IF NOT EXISTS messages (
            \\    id INTEGER PRIMARY KEY AUTOINCREMENT,
            \\    session_id INTEGER NOT NULL,
            \\    role TEXT NOT NULL,
            \\    content TEXT NOT NULL,
            \\    created_at INTEGER NOT NULL DEFAULT (strftime('%s', 'now')),
            \\    FOREIGN KEY (session_id) REFERENCES sessions(id)
            \\)
        );

        const count = self.queryInt("SELECT COUNT(*) FROM sessions") catch 0;
        if (count == 0) {
            try self.execSimple("INSERT INTO sessions DEFAULT VALUES");
            self.current_session_id = c.sqlite3_last_insert_rowid(self.db);
        } else {
            self.current_session_id = self.queryInt("SELECT id FROM sessions ORDER BY id LIMIT 1") catch 1;
        }

        return self;
    }

    pub fn deinit(self: *Self) void {
        _ = c.sqlite3_close(self.db);
    }

    fn execSimple(self: *Self, sql: [*:0]const u8) Error!void {
        var err_msg: [*c]u8 = null;
        const result = c.sqlite3_exec(self.db, sql, null, null, &err_msg);
        if (err_msg) |msg| c.sqlite3_free(msg);
        if (result != c.SQLITE_OK) return error.SqliteError;
    }

    fn queryInt(self: *Self, sql: [*:0]const u8) Error!i64 {
        var stmt: ?*c.sqlite3_stmt = null;
        var result = c.sqlite3_prepare_v2(self.db, sql, -1, &stmt, null);
        if (result != c.SQLITE_OK) return error.SqliteError;
        defer _ = c.sqlite3_finalize(stmt);

        result = c.sqlite3_step(stmt);
        if (result != c.SQLITE_ROW) return error.SqliteError;
        return c.sqlite3_column_int64(stmt, 0);
    }

    pub fn createSession(self: *Self) Error!i64 {
        try self.execSimple("INSERT INTO sessions DEFAULT VALUES");
        const id = c.sqlite3_last_insert_rowid(self.db);
        self.current_session_id = id;
        return id;
    }

    pub fn addMessage(self: *Self, role: Role, content: []const u8) Error!i64 {
        const sql = "INSERT INTO messages (session_id, role, content) VALUES (?, ?, ?)";
        var stmt: ?*c.sqlite3_stmt = null;
        var result = c.sqlite3_prepare_v2(self.db, sql, -1, &stmt, null);
        if (result != c.SQLITE_OK) return error.SqliteError;
        defer _ = c.sqlite3_finalize(stmt);

        _ = c.sqlite3_bind_int64(stmt, 1, self.current_session_id);
        _ = c.sqlite3_bind_text(stmt, 2, role.toString().ptr, -1, null);
        _ = c.sqlite3_bind_text(stmt, 3, content.ptr, @intCast(content.len), null);

        result = c.sqlite3_step(stmt);
        if (result != c.SQLITE_DONE) return error.SqliteError;

        return c.sqlite3_last_insert_rowid(self.db);
    }

    pub fn getMessages(self: *Self, allocator: std.mem.Allocator) Error![]Message {
        const sql = "SELECT id, session_id, role, content, created_at FROM messages WHERE session_id = ? ORDER BY id";
        var stmt: ?*c.sqlite3_stmt = null;
        var result = c.sqlite3_prepare_v2(self.db, sql, -1, &stmt, null);
        if (result != c.SQLITE_OK) return error.SqliteError;
        defer _ = c.sqlite3_finalize(stmt);

        _ = c.sqlite3_bind_int64(stmt, 1, self.current_session_id);

        var messages: std.ArrayList(Message) = .empty;
        errdefer {
            for (messages.items) |msg| allocator.free(msg.content);
            messages.deinit(allocator);
        }

        while (true) {
            result = c.sqlite3_step(stmt);
            if (result == c.SQLITE_DONE) break;
            if (result != c.SQLITE_ROW) return error.SqliteError;

            const role_ptr = c.sqlite3_column_text(stmt, 2);
            const role_len: usize = @intCast(c.sqlite3_column_bytes(stmt, 2));
            const role_str = if (role_ptr) |p| p[0..role_len] else "";

            const content_ptr = c.sqlite3_column_text(stmt, 3);
            const content_len: usize = @intCast(c.sqlite3_column_bytes(stmt, 3));
            const content_src = if (content_ptr) |p| p[0..content_len] else "";

            const content = try allocator.dupe(u8, content_src);

            try messages.append(allocator, .{
                .id = c.sqlite3_column_int64(stmt, 0),
                .session_id = c.sqlite3_column_int64(stmt, 1),
                .role = Role.fromString(role_str) orelse .user,
                .content = content,
                .created_at = c.sqlite3_column_int64(stmt, 4),
            });
        }

        return messages.toOwnedSlice(allocator);
    }

    pub fn clearSession(self: *Self) Error!void {
        const sql = "DELETE FROM messages WHERE session_id = ?";
        var stmt: ?*c.sqlite3_stmt = null;
        var result = c.sqlite3_prepare_v2(self.db, sql, -1, &stmt, null);
        if (result != c.SQLITE_OK) return error.SqliteError;
        defer _ = c.sqlite3_finalize(stmt);

        _ = c.sqlite3_bind_int64(stmt, 1, self.current_session_id);
        result = c.sqlite3_step(stmt);
        if (result != c.SQLITE_DONE) return error.SqliteError;
    }

    pub fn switchSession(self: *Self, session_id: i64) void {
        self.current_session_id = session_id;
    }

    pub fn getCurrentSessionId(self: *const Self) i64 {
        return self.current_session_id;
    }

    pub fn freeMessages(allocator: std.mem.Allocator, messages: []Message) void {
        for (messages) |msg| {
            allocator.free(msg.content);
        }
        allocator.free(messages);
    }
};

test "database basic operations" {
    const allocator = std.testing.allocator;
    var db = try Database.init(allocator, null);
    defer db.deinit();

    _ = try db.addMessage(.user, "Hello");
    _ = try db.addMessage(.assistant, "Hi there!");

    const messages = try db.getMessages(allocator);
    defer Database.freeMessages(allocator, messages);

    try std.testing.expectEqual(@as(usize, 2), messages.len);
    try std.testing.expectEqual(Role.user, messages[0].role);
    try std.testing.expectEqual(Role.assistant, messages[1].role);
}
