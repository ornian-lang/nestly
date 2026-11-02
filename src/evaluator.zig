const std = @import("std");
const api = @import("root.zig");
const lex = @import("lexer.zig");
const types = @import("value.zig");
const Range = @import("diagnostic.zig").Range;
const Error = api.Error;

pub fn evaluate(config: *api.Config) Error!void {
    var e = Evaluator{ .config = config };
    const root = config.root orelse return error.InvalidState;
    for (root.entries.items) |entry| _ = try e.node(entry.node, 0);
}

const Reference = struct { value: api.Value, end: usize };

const Evaluator = struct {
    config: *api.Config,

    fn checkDepth(self: *Evaluator, depth: usize, offset: usize) Error!void {
        if (depth >= api.max_depth) return self.config.fail(.resource, offset, "evaluation nesting limit exceeded", "");
    }

    fn node(self: *Evaluator, n: *api.Node, depth: usize) Error!api.Value {
        try self.checkDepth(depth, n.offset);
        switch (n.state) {
            .done => return n.value,
            .visiting => return self.config.fail(.cycle, n.offset, "cyclic configuration reference", ""),
            .fresh => {},
        }
        n.state = .visiting;
        errdefer n.state = .fresh;
        if (n.template) |raw| {
            const scope = n.scope orelse return error.InvalidState;
            n.value = .{ .string = try self.template(raw, scope, depth + 1) };
        } else switch (n.value) {
            .object => |obj| for (obj.entries.items) |entry| {
                _ = try self.node(entry.node, depth + 1);
            },
            .array => |items| for (items) |item| {
                _ = try self.node(item, depth + 1);
            },
            else => {},
        }
        n.state = .done;
        return n.value;
    }

    fn append(self: *Evaluator, out: *std.ArrayList(u8), bytes: []const u8, offset: usize) Error!void {
        if (bytes.len > api.max_string_bytes - out.items.len)
            return self.config.fail(.resource, offset, "evaluated string exceeds 1 MiB", "");
        try out.appendSlice(self.config.allocator(), bytes);
    }

    fn appendValue(self: *Evaluator, out: *std.ArrayList(u8), value: api.Value, offset: usize) Error!void {
        switch (value) {
            .string => |s| try self.append(out, s, offset),
            .boolean => |b| try self.append(out, if (b) "true" else "false", offset),
            .integer => |i| {
                var buf: [32]u8 = undefined;
                const text = std.fmt.bufPrint(&buf, "{d}", .{i}) catch
                    return self.config.fail(.resource, offset, "integer formatting failed", "");
                try self.append(out, text, offset);
            },
            .array, .object => return self.config.fail(.type, offset, "cannot interpolate an array or object", ""),
        }
    }

    fn template(self: *Evaluator, raw: Range, scope: *api.Object, depth: usize) Error![]const u8 {
        try self.checkDepth(depth, raw.start);
        const src = self.config.source;
        var out: std.ArrayList(u8) = .empty;
        var i = raw.start;
        while (i < raw.end) {
            if (src[i] == '\\') {
                if (i + 1 >= raw.end) return self.config.fail(.lexing, i, "unterminated escape", "");
                const ch = try lex.unescape(src[i + 1]);
                try self.append(&out, &.{ch}, i);
                i += 2;
            } else if (src[i] != '$') {
                const start = i;
                while (i < raw.end and src[i] != '$' and src[i] != '\\') i += 1;
                try self.append(&out, src[start..i], start);
            } else if (i + 1 < raw.end and src[i + 1] == '$') {
                try self.append(&out, "$", i);
                i += 2;
            } else if (i + 1 < raw.end and src[i + 1] == '(') {
                var expr = Expression{
                    .evaluator = self,
                    .scope = scope,
                    .lexer = .{ .config = self.config, .pos = i + 2, .limit = raw.end },
                    .token = undefined,
                };
                try expr.advance();
                const value = try expr.conditional(depth + 1);
                if (expr.token.tag != .rparen) return self.config.fail(.parsing, expr.token.start, "expected closing expression parenthesis", expr.lexer.text(expr.token));
                try self.appendValue(&out, value, i);
                i = expr.token.end;
            } else {
                const ref = try self.reference(i, raw.end, scope, depth + 1);
                try self.appendValue(&out, ref.value, i);
                i = ref.end;
            }
        }
        return out.toOwnedSlice(self.config.allocator());
    }

    fn reference(self: *Evaluator, start: usize, limit: usize, scope: *api.Object, depth: usize) Error!Reference {
        try self.checkDepth(depth, start);
        const src = self.config.source;
        var i = start + 1;
        if (i < limit and src[i] == '{') {
            const path_start = i + 1;
            i = path_start;
            while (i < limit and src[i] != '}') i += 1;
            if (i == limit) return self.config.fail(.lookup, start, "unterminated configuration reference", src[start..i]);
            const path = src[path_start..i];
            var components = std.mem.splitScalar(u8, path, '.');
            while (components.next()) |part| {
                if (!lex.validName(part)) return self.config.fail(.lookup, start, "invalid configuration path", path);
            }
            const target = try self.resolve(scope, path, start);
            if (target.state == .visiting) return self.config.fail(.cycle, start, "cyclic configuration reference", path);
            return .{ .value = try self.node(target, depth + 1), .end = i + 1 };
        }
        if (i == limit or !lex.nameStart(src[i])) return self.config.fail(.lookup, start, "expected an internal name or interpolation form", src[start..@min(start + 2, limit)]);
        const name_start = i;
        while (i < limit and lex.nameChar(src[i])) i += 1;
        const name = src[name_start..i];
        const value = self.config.internal(name) orelse return self.config.fail(.lookup, start, "missing internal value", name);
        return .{ .value = value, .end = i };
    }

    fn member(obj: *api.Object, name: []const u8) ?*api.Node {
        for (obj.entries.items) |entry| {
            if (std.mem.eql(u8, entry.name, name)) return entry.node;
        }
        return null;
    }

    fn resolve(self: *Evaluator, scope: *api.Object, path: []const u8, offset: usize) Error!*api.Node {
        var parts = std.mem.splitScalar(u8, path, '.');
        const first = parts.next() orelse return self.config.fail(.lookup, offset, "empty path", path);
        var current: ?*api.Object = scope;
        var found: ?*api.Node = null;
        while (current) |obj| {
            if (member(obj, first)) |n| {
                found = n;
                break;
            }
            current = obj.parent;
        }
        var n = found orelse return self.config.fail(.lookup, offset, "configuration value not found", path);
        while (parts.next()) |part| {
            if (n.value != .object) return self.config.fail(.lookup, offset, "path component is not an object", path);
            n = member(n.value.object, part) orelse return self.config.fail(.lookup, offset, "configuration path member not found", path);
        }
        return n;
    }
};

const Expression = struct {
    evaluator: *Evaluator,
    scope: *api.Object,
    lexer: lex.Lexer,
    token: lex.Token,

    fn advance(self: *Expression) Error!void {
        self.token = try self.lexer.next();
    }
    fn fail(self: *Expression, message: []const u8) Error {
        return self.evaluator.config.fail(.parsing, self.token.start, message, self.lexer.text(self.token));
    }

    fn conditional(self: *Expression, depth: usize) Error!api.Value {
        try self.evaluator.checkDepth(depth, self.token.start);
        const offset = self.token.start;
        const condition = try self.primary(depth + 1);
        if (self.token.tag != .question) return condition;
        try self.advance();
        const yes = try self.conditional(depth + 1);
        if (self.token.tag != .name or !std.mem.eql(u8, self.lexer.text(self.token), ":")) return self.fail("expected conditional colon (use whitespace around ':')");
        try self.advance();
        const no = try self.conditional(depth + 1);
        if (condition != .boolean) return self.evaluator.config.fail(.type, offset, "conditional condition must be boolean", "");
        if (!types.compatible(yes, no)) return self.evaluator.config.fail(.type, offset, "conditional branch types differ", "");
        return if (condition.boolean) yes else no;
    }

    fn primary(self: *Expression, depth: usize) Error!api.Value {
        try self.evaluator.checkDepth(depth, self.token.start);
        const t = self.token;
        switch (t.tag) {
            .name => {
                const text = self.lexer.text(t);
                if (!std.mem.eql(u8, text, "true") and !std.mem.eql(u8, text, "false")) return self.fail("expected boolean, string, reference or parentheses");
                const b = std.mem.eql(u8, text, "true");
                try self.advance();
                return .{ .boolean = b };
            },
            .string => {
                const text = try self.evaluator.template(.{ .start = t.start + 1, .end = t.end - 1 }, self.scope, depth + 1);
                try self.advance();
                return .{ .string = text };
            },
            .dollar => {
                const ref = try self.evaluator.reference(t.start, self.lexer.limit, self.scope, depth + 1);
                self.lexer.pos = ref.end;
                try self.advance();
                return ref.value;
            },
            .lparen => {
                try self.advance();
                const value = try self.conditional(depth + 1);
                if (self.token.tag != .rparen) return self.fail("expected closing parenthesis");
                try self.advance();
                return value;
            },
            else => return self.fail("expected boolean, string, reference or parentheses"),
        }
    }
};
