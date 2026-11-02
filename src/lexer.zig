const std = @import("std");
const api = @import("root.zig");
const Error = api.Error;

pub const Tag = enum { name, integer, string, lbrace, rbrace, lbracket, rbracket, equal, comma, dollar, dot, lparen, rparen, question, eof };
pub const Token = struct { tag: Tag, start: usize, end: usize };

pub fn nameStart(ch: u8) bool {
    return std.ascii.isAlphabetic(ch) or ch == '_' or ch == '-' or ch == ':';
}
pub fn nameChar(ch: u8) bool {
    return nameStart(ch) or std.ascii.isDigit(ch);
}
pub fn validName(name: []const u8) bool {
    if (name.len == 0 or !nameStart(name[0])) return false;
    for (name) |ch| if (!nameChar(ch)) return false;
    return true;
}

pub const Lexer = struct {
    config: *api.Config,
    pos: usize = 0,
    limit: usize,

    pub fn text(self: *const Lexer, t: Token) []const u8 {
        return self.config.source[t.start..t.end];
    }

    pub fn next(self: *Lexer) Error!Token {
        const src = self.config.source;
        while (self.pos < self.limit) {
            if (std.ascii.isWhitespace(src[self.pos])) {
                self.pos += 1;
                continue;
            }
            if (src[self.pos] == '#') {
                while (self.pos < self.limit and src[self.pos] != '\n') self.pos += 1;
                continue;
            }
            break;
        }
        const start = self.pos;
        if (start == self.limit) return .{ .tag = .eof, .start = start, .end = start };
        const ch = src[self.pos];
        self.pos += 1;
        const tag: Tag = switch (ch) {
            '{' => .lbrace,
            '}' => .rbrace,
            '[' => .lbracket,
            ']' => .rbracket,
            '=' => .equal,
            ',' => .comma,
            '$' => .dollar,
            '.' => .dot,
            '(' => .lparen,
            ')' => .rparen,
            '?' => .question,
            '"' => blk: {
                self.pos = start;
                try self.scanString(0);
                break :blk .string;
            },
            else => blk: {
                if (std.ascii.isDigit(ch) or ((ch == '-' or ch == '+') and self.pos < self.limit and std.ascii.isDigit(src[self.pos]))) {
                    while (self.pos < self.limit and std.ascii.isDigit(src[self.pos])) self.pos += 1;
                    break :blk .integer;
                }
                if (nameStart(ch)) {
                    while (self.pos < self.limit and nameChar(src[self.pos])) self.pos += 1;
                    break :blk .name;
                }
                return self.config.fail(.lexing, start, "unexpected character", src[start..self.pos]);
            },
        };
        return .{ .tag = tag, .start = start, .end = self.pos };
    }

    fn scanString(self: *Lexer, depth: usize) Error!void {
        if (depth >= api.max_depth) return self.config.fail(.resource, self.pos, "string nesting limit exceeded", "");
        const src = self.config.source;
        const start = self.pos;
        self.pos += 1;
        while (self.pos < self.limit) {
            const ch = src[self.pos];
            if (ch == '\n' or ch == '\r') return self.config.fail(.lexing, self.pos, "physical newline in string", src[start..self.pos]);
            if (ch == '"') {
                self.pos += 1;
                return;
            }
            if (ch == '\\') {
                self.pos += 1;
                if (self.pos == self.limit) break;
                switch (src[self.pos]) {
                    '"', '\\', 'n', 'r', 't', '$' => self.pos += 1,
                    else => return self.config.fail(.lexing, self.pos - 1, "unknown string escape", src[self.pos - 1 .. self.pos + 1]),
                }
            } else if (ch == '$' and self.pos + 1 < self.limit and src[self.pos + 1] == '$') {
                self.pos += 2;
            } else if (ch == '$' and self.pos + 1 < self.limit and src[self.pos + 1] == '(') {
                self.pos += 2;
                try self.scanExpression(depth + 1);
            } else self.pos += 1;
        }
        return self.config.fail(.lexing, start, "unterminated string", src[start..self.pos]);
    }

    fn scanExpression(self: *Lexer, depth: usize) Error!void {
        if (depth >= api.max_depth) return self.config.fail(.resource, self.pos, "expression nesting limit exceeded", "");
        const src = self.config.source;
        while (self.pos < self.limit) {
            switch (src[self.pos]) {
                '\n', '\r' => return self.config.fail(.lexing, self.pos, "physical newline in string expression", ""),
                '"' => try self.scanString(depth + 1),
                '(' => {
                    self.pos += 1;
                    try self.scanExpression(depth + 1);
                },
                ')' => {
                    self.pos += 1;
                    return;
                },
                else => self.pos += 1,
            }
        }
        return self.config.fail(.lexing, self.pos, "unterminated interpolation expression", "");
    }
};

pub fn unescape(ch: u8) Error!u8 {
    return switch (ch) {
        '"' => '"',
        '\\' => '\\',
        'n' => '\n',
        'r' => '\r',
        't' => '\t',
        '$' => '$',
        else => error.InvalidInput,
    };
}

pub fn decode(allocator: std.mem.Allocator, raw: []const u8) Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < raw.len) : (i += 1) {
        if (raw[i] == '\\') {
            i += 1;
            if (i == raw.len) return error.InvalidInput;
            try out.append(allocator, try unescape(raw[i]));
        } else try out.append(allocator, raw[i]);
    }
    return out.toOwnedSlice(allocator);
}
