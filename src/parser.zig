const std = @import("std");
const api = @import("root.zig");
const lex = @import("lexer.zig");
const types = @import("value.zig");
const Error = api.Error;

pub fn parse(config: *api.Config) Error!*api.Object {
    var p = Parser{ .config = config, .lexer = .{ .config = config, .limit = config.source.len }, .token = undefined };
    try p.advance();
    const root = try p.object(null);
    while (p.token.tag != .eof) {
        const key = try p.take(.name);
        _ = try p.take(.lbrace);
        const node = try p.section(root, key.start, 1);
        try p.insert(root, key, node);
    }
    return root;
}

const Parser = struct {
    config: *api.Config,
    lexer: lex.Lexer,
    token: lex.Token,

    fn advance(self: *Parser) Error!void {
        self.token = try self.lexer.next();
    }
    fn take(self: *Parser, tag: lex.Tag) Error!lex.Token {
        if (self.token.tag != tag) return self.config.fail(.parsing, self.token.start, "unexpected token; missing delimiter or value", self.lexer.text(self.token));
        const t = self.token;
        try self.advance();
        return t;
    }
    fn object(self: *Parser, parent: ?*api.Object) Error!*api.Object {
        const obj = try self.config.allocator().create(api.Object);
        obj.* = .{ .parent = parent };
        return obj;
    }
    fn node(self: *Parser, v: api.Value, scope: *api.Object, offset: usize) Error!*api.Node {
        const n = try self.config.allocator().create(api.Node);
        n.* = .{ .value = v, .scope = scope, .offset = offset };
        return n;
    }
    fn insert(self: *Parser, obj: *api.Object, key: lex.Token, n: *api.Node) Error!void {
        const name = self.lexer.text(key);
        if (obj.get(name) != null) return self.config.fail(.parsing, key.start, "duplicate key or section", name);
        try obj.entries.append(self.config.allocator(), .{ .name = name, .node = n });
    }
    fn checkDepth(self: *Parser, depth: usize) Error!void {
        if (depth >= api.max_depth) return self.config.fail(.resource, self.token.start, "configuration nesting limit exceeded", "");
    }
    fn section(self: *Parser, parent: *api.Object, offset: usize, depth: usize) Error!*api.Node {
        try self.checkDepth(depth);
        const obj = try self.object(parent);
        while (self.token.tag != .rbrace) {
            const key = try self.take(.name);
            const n = if (self.token.tag == .lbrace) blk: {
                try self.advance();
                break :blk try self.section(obj, key.start, depth + 1);
            } else blk: {
                _ = try self.take(.equal);
                break :blk try self.value(obj, depth + 1);
            };
            try self.insert(obj, key, n);
            if (self.token.tag == .comma) try self.advance();
        }
        _ = try self.take(.rbrace);
        return self.node(.{ .object = obj }, parent, offset);
    }
    fn value(self: *Parser, scope: *api.Object, depth: usize) Error!*api.Node {
        try self.checkDepth(depth);
        const t = self.token;
        switch (t.tag) {
            .string => {
                try self.advance();
                const decoded = lex.decode(self.config.allocator(), self.config.source[t.start + 1 .. t.end - 1]) catch |err| {
                    if (err == error.OutOfMemory) return err;
                    return self.config.fail(.lexing, t.start, "invalid escape in string", self.lexer.text(t));
                };
                const n = try self.node(.{ .string = decoded }, scope, t.start);
                n.template = .{ .start = t.start + 1, .end = t.end - 1 };
                return n;
            },
            .integer => {
                const number = std.fmt.parseInt(i64, self.lexer.text(t), 10) catch
                    return self.config.fail(.parsing, t.start, "integer outside signed 64-bit range", self.lexer.text(t));
                try self.advance();
                return self.node(.{ .integer = number }, scope, t.start);
            },
            .name => {
                const text = self.lexer.text(t);
                if (!std.mem.eql(u8, text, "true") and !std.mem.eql(u8, text, "false"))
                    return self.config.fail(.parsing, t.start, "expected a value", text);
                const b = std.mem.eql(u8, text, "true");
                try self.advance();
                return self.node(.{ .boolean = b }, scope, t.start);
            },
            .lbracket => {
                try self.advance();
                var items: std.ArrayList(*api.Node) = .empty;
                while (self.token.tag != .rbracket) {
                    const item = try self.value(scope, depth + 1);
                    if (items.items.len > 0 and !types.compatible(items.items[0].value, item.value))
                        return self.config.fail(.type, item.offset, "array element types differ", "");
                    try items.append(self.config.allocator(), item);
                    if (self.token.tag != .comma) break;
                    try self.advance();
                }
                _ = try self.take(.rbracket);
                return self.node(.{ .array = try items.toOwnedSlice(self.config.allocator()) }, scope, t.start);
            },
            .lbrace => {
                try self.advance();
                const obj = try self.object(scope);
                while (self.token.tag != .rbrace) {
                    const key = try self.take(.name);
                    _ = try self.take(.equal);
                    try self.insert(obj, key, try self.value(obj, depth + 1));
                    if (self.token.tag != .comma) break;
                    try self.advance();
                }
                _ = try self.take(.rbrace);
                return self.node(.{ .object = obj }, scope, t.start);
            },
            else => return self.config.fail(.parsing, t.start, "expected a value", self.lexer.text(t)),
        }
    }
};
