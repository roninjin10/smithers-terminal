const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Style = struct {
    bold: bool = false,
    italic: bool = false,
    code: bool = false,
    heading_level: u8 = 0,
    link_url: ?[]const u8 = null,
};

pub const Span = struct {
    text: []const u8,
    style: Style,
};

pub const CodeBlock = struct {
    language: ?[]const u8,
    content: []const u8,
};

pub const Block = union(enum) {
    paragraph: []Span,
    code_block: CodeBlock,
    heading: struct { level: u8, spans: []Span },
    list_item: []Span,
    horizontal_rule: void,
};

pub const Document = struct {
    blocks: []Block,
    allocator: Allocator,

    pub fn deinit(self: *Document) void {
        for (self.blocks) |block| {
            switch (block) {
                .paragraph => |spans| self.allocator.free(spans),
                .heading => |h| self.allocator.free(h.spans),
                .list_item => |spans| self.allocator.free(spans),
                .code_block, .horizontal_rule => {},
            }
        }
        self.allocator.free(self.blocks);
    }
};

pub fn parse(allocator: Allocator, markdown: []const u8) !Document {
    var blocks: std.ArrayListUnmanaged(Block) = .empty;
    errdefer {
        for (blocks.items) |block| {
            switch (block) {
                .paragraph => |spans| allocator.free(spans),
                .heading => |h| allocator.free(h.spans),
                .list_item => |spans| allocator.free(spans),
                .code_block, .horizontal_rule => {},
            }
        }
        blocks.deinit(allocator);
    }

    var lines = std.mem.splitScalar(u8, markdown, '\n');
    var in_code_block = false;
    var code_block_lang: ?[]const u8 = null;
    var code_block_start: usize = 0;
    var code_block_content: std.ArrayListUnmanaged(u8) = .empty;
    defer code_block_content.deinit(allocator);

    var pos: usize = 0;
    while (lines.next()) |line| {
        defer pos += line.len + 1;

        if (in_code_block) {
            if (std.mem.startsWith(u8, line, "```")) {
                try blocks.append(allocator, .{
                    .code_block = .{
                        .language = code_block_lang,
                        .content = markdown[code_block_start..][0..code_block_content.items.len],
                    },
                });
                in_code_block = false;
                code_block_content.clearRetainingCapacity();
            } else {
                if (code_block_content.items.len > 0) {
                    try code_block_content.append(allocator, '\n');
                }
                try code_block_content.appendSlice(allocator, line);
            }
            continue;
        }

        if (std.mem.startsWith(u8, line, "```")) {
            in_code_block = true;
            const lang_start = 3;
            const lang = std.mem.trim(u8, line[lang_start..], " \t\r");
            code_block_lang = if (lang.len > 0) lang else null;
            code_block_start = pos + line.len + 1;
            continue;
        }

        if (isHorizontalRule(line)) {
            try blocks.append(allocator, .horizontal_rule);
            continue;
        }

        if (parseHeading(line)) |heading| {
            const spans = try parseInlineSpans(allocator, heading.text);
            try blocks.append(allocator, .{ .heading = .{ .level = heading.level, .spans = spans } });
            continue;
        }

        if (parseListItem(line)) |item_text| {
            const spans = try parseInlineSpans(allocator, item_text);
            try blocks.append(allocator, .{ .list_item = spans });
            continue;
        }

        const trimmed = std.mem.trim(u8, line, " \t\r");
        if (trimmed.len > 0) {
            const spans = try parseInlineSpans(allocator, trimmed);
            try blocks.append(allocator, .{ .paragraph = spans });
        }
    }

    return .{
        .blocks = try blocks.toOwnedSlice(allocator),
        .allocator = allocator,
    };
}

fn isHorizontalRule(line: []const u8) bool {
    const trimmed = std.mem.trim(u8, line, " \t\r");
    if (trimmed.len < 3) return false;

    var count: usize = 0;
    const char = trimmed[0];
    if (char != '-' and char != '*' and char != '_') return false;

    for (trimmed) |c| {
        if (c == char) {
            count += 1;
        } else if (c != ' ') {
            return false;
        }
    }
    return count >= 3;
}

fn parseHeading(line: []const u8) ?struct { level: u8, text: []const u8 } {
    var level: u8 = 0;
    for (line) |c| {
        if (c == '#') {
            level += 1;
            if (level > 6) return null;
        } else break;
    }
    if (level == 0) return null;
    if (line.len <= level or line[level] != ' ') return null;

    return .{
        .level = level,
        .text = std.mem.trim(u8, line[level + 1 ..], " \t\r"),
    };
}

fn parseListItem(line: []const u8) ?[]const u8 {
    const trimmed = std.mem.trimLeft(u8, line, " \t");
    if (trimmed.len < 2) return null;

    if ((trimmed[0] == '-' or trimmed[0] == '*' or trimmed[0] == '+') and trimmed[1] == ' ') {
        return trimmed[2..];
    }

    // Numbered lists: "1. item"
    var i: usize = 0;
    while (i < trimmed.len and std.ascii.isDigit(trimmed[i])) : (i += 1) {}
    if (i > 0 and i + 1 < trimmed.len and trimmed[i] == '.' and trimmed[i + 1] == ' ') {
        return trimmed[i + 2 ..];
    }

    return null;
}

fn parseInlineSpans(allocator: Allocator, text: []const u8) ![]Span {
    var spans: std.ArrayListUnmanaged(Span) = .empty;
    errdefer spans.deinit(allocator);

    var i: usize = 0;
    var current_start: usize = 0;
    const style = Style{};

    while (i < text.len) {
        // Code spans: `code`
        if (text[i] == '`') {
            if (i > current_start) {
                try spans.append(allocator, .{ .text = text[current_start..i], .style = style });
            }
            const end = std.mem.indexOfScalarPos(u8, text, i + 1, '`') orelse {
                current_start = i;
                i += 1;
                continue;
            };
            try spans.append(allocator, .{
                .text = text[i + 1 .. end],
                .style = .{ .code = true },
            });
            i = end + 1;
            current_start = i;
            continue;
        }

        // Links: [text](url)
        if (text[i] == '[') {
            if (parseLinkAt(text, i)) |link| {
                if (i > current_start) {
                    try spans.append(allocator, .{ .text = text[current_start..i], .style = style });
                }
                try spans.append(allocator, .{
                    .text = link.text,
                    .style = .{ .link_url = link.url },
                });
                i = link.end;
                current_start = i;
                continue;
            }
        }

        // Bold: **text** or __text__
        if (i + 1 < text.len and ((text[i] == '*' and text[i + 1] == '*') or
            (text[i] == '_' and text[i + 1] == '_')))
        {
            const marker = text[i .. i + 2];
            if (std.mem.indexOfPos(u8, text, i + 2, marker)) |end| {
                if (i > current_start) {
                    try spans.append(allocator, .{ .text = text[current_start..i], .style = style });
                }
                try spans.append(allocator, .{
                    .text = text[i + 2 .. end],
                    .style = .{ .bold = true },
                });
                i = end + 2;
                current_start = i;
                continue;
            }
        }

        // Italic: *text* or _text_
        if (text[i] == '*' or text[i] == '_') {
            const marker = text[i];
            if (std.mem.indexOfScalarPos(u8, text, i + 1, marker)) |end| {
                if (end > i + 1) {
                    if (i > current_start) {
                        try spans.append(allocator, .{ .text = text[current_start..i], .style = style });
                    }
                    try spans.append(allocator, .{
                        .text = text[i + 1 .. end],
                        .style = .{ .italic = true },
                    });
                    i = end + 1;
                    current_start = i;
                    continue;
                }
            }
        }

        i += 1;
    }

    if (current_start < text.len) {
        try spans.append(allocator, .{ .text = text[current_start..], .style = style });
    }

    return spans.toOwnedSlice(allocator);
}

fn parseLinkAt(text: []const u8, start: usize) ?struct { text: []const u8, url: []const u8, end: usize } {
    if (start >= text.len or text[start] != '[') return null;

    const text_end = std.mem.indexOfScalarPos(u8, text, start + 1, ']') orelse return null;
    if (text_end + 1 >= text.len or text[text_end + 1] != '(') return null;

    const url_end = std.mem.indexOfScalarPos(u8, text, text_end + 2, ')') orelse return null;

    return .{
        .text = text[start + 1 .. text_end],
        .url = text[text_end + 2 .. url_end],
        .end = url_end + 1,
    };
}

test "parse headings" {
    const allocator = std.testing.allocator;
    var doc = try parse(allocator, "# Heading 1\n## Heading 2");
    defer doc.deinit();

    try std.testing.expectEqual(2, doc.blocks.len);
    try std.testing.expectEqual(1, doc.blocks[0].heading.level);
    try std.testing.expectEqual(2, doc.blocks[1].heading.level);
}

test "parse code blocks" {
    const allocator = std.testing.allocator;
    var doc = try parse(allocator, "```zig\nconst x = 1;\n```");
    defer doc.deinit();

    try std.testing.expectEqual(1, doc.blocks.len);
    const cb = doc.blocks[0].code_block;
    try std.testing.expectEqualStrings("zig", cb.language.?);
    try std.testing.expectEqualStrings("const x = 1;", cb.content);
}

test "parse inline styles" {
    const allocator = std.testing.allocator;
    var doc = try parse(allocator, "This is **bold** and *italic* and `code`");
    defer doc.deinit();

    try std.testing.expectEqual(1, doc.blocks.len);
    const spans = doc.blocks[0].paragraph;
    try std.testing.expectEqual(6, spans.len);
    try std.testing.expect(spans[1].style.bold);
    try std.testing.expect(spans[3].style.italic);
    try std.testing.expect(spans[5].style.code);
}

test "parse links" {
    const allocator = std.testing.allocator;
    var doc = try parse(allocator, "Check [this link](https://example.com) out");
    defer doc.deinit();

    const spans = doc.blocks[0].paragraph;
    try std.testing.expectEqualStrings("this link", spans[1].text);
    try std.testing.expectEqualStrings("https://example.com", spans[1].style.link_url.?);
}

test "parse list items" {
    const allocator = std.testing.allocator;
    var doc = try parse(allocator, "- First item\n- Second item\n1. Numbered");
    defer doc.deinit();

    try std.testing.expectEqual(3, doc.blocks.len);
    try std.testing.expectEqual(.list_item, std.meta.activeTag(doc.blocks[0]));
    try std.testing.expectEqual(.list_item, std.meta.activeTag(doc.blocks[1]));
    try std.testing.expectEqual(.list_item, std.meta.activeTag(doc.blocks[2]));
}

test "parse horizontal rule" {
    const allocator = std.testing.allocator;
    var doc = try parse(allocator, "---\n***\n___");
    defer doc.deinit();

    try std.testing.expectEqual(3, doc.blocks.len);
    for (doc.blocks) |block| {
        try std.testing.expectEqual(.horizontal_rule, std.meta.activeTag(block));
    }
}
