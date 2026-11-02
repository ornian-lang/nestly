const std = @import("std");
const n = @import("nestly");

test "configuration conditions and integers stay typed inside expressions" {
    var c = try n.Config.init(std.testing.allocator,
        \\s {
        \\ a = "$((${enabled}) ? ${number} : $fallback)"
        \\ enabled = true number = -9223372036854775808
        \\ b = "$(false ? ${number} : $fallback)"
        \\ c = "$(true ? "\"quoted\"\t\n" : "other")"
        \\ d = "$(false ? false : true)"
        \\ obj = { name = "object", child = { x = "${name}" }, }
        \\ list = [{ x = "${number}" }, { y = "${enabled}" }]
        \\}
    , null);
    defer c.deinit();
    try c.parse();
    try c.register("fallback", .{ .integer = 7 });
    try c.evaluate();
    const s = try c.root.?.get("s").?.value.asObject();
    try std.testing.expectEqualStrings("-9223372036854775808", try s.get("a").?.value.asString());
    try std.testing.expectEqualStrings("7", try s.get("b").?.value.asString());
    try std.testing.expectEqualStrings("\"quoted\"\t\n", try s.get("c").?.value.asString());
    try std.testing.expectEqualStrings("true", try s.get("d").?.value.asString());
    const obj = try s.get("obj").?.value.asObject();
    try std.testing.expectEqualStrings("object", obj.get("child").?.value.object.get("x").?.value.string);
    const items = try s.get("list").?.value.asArray();
    try std.testing.expectEqualStrings("-9223372036854775808", items[0].value.object.get("x").?.value.string);
    try std.testing.expectEqualStrings("true", items[1].value.object.get("y").?.value.string);
    try std.testing.expect(try s.get("enabled").?.value.asBoolean());
    try std.testing.expectEqual(std.math.minInt(i64), try s.get("number").?.value.asInteger());
}

test "nearest matching first component wins even if remaining traversal fails" {
    var c = try n.Config.init(std.testing.allocator, "s { target = { value = true } child { target = {} x = \"${target.value}\" } }", "shadow");
    defer c.deinit();
    try c.parse();
    try std.testing.expectError(error.InvalidInput, c.evaluate());
    try std.testing.expectEqual(n.Category.lookup, c.diagnostic.?.category);
    try std.testing.expectEqualStrings("target.value", c.diagnostic.?.relevant);
}

test "literal dollar forms never rescan, strings may contain UTF-8 and comment markers" {
    var c = try n.Config.init(std.testing.allocator,
        \\s { x = "\${missing} $${missing} $$(true) café # literal" }
    , null);
    defer c.deinit();
    try c.parse();
    try c.evaluate();
    try std.testing.expectEqualStrings("${missing} ${missing} $(true) café # literal", c.root.?.get("s").?.value.object.get("x").?.value.string);
}

test "diagnostic categories distinguish lexing parsing type lookup and cycle" {
    const Case = struct { source: []const u8, category: n.Category, eval: bool };
    const cases = [_]Case{
        .{ .source = "s { x = \"\\q\" }", .category = .lexing, .eval = false },
        .{ .source = "s { x = }", .category = .parsing, .eval = false },
        .{ .source = "s { x = [true, 1] }", .category = .type, .eval = false },
        .{ .source = "s { x = \"$missing\" }", .category = .lookup, .eval = true },
        .{ .source = "s { x = \"${x}\" }", .category = .cycle, .eval = true },
    };
    for (cases) |case| {
        var c = try n.Config.init(std.testing.allocator, case.source, "category");
        defer c.deinit();
        if (case.eval) {
            try c.parse();
            try std.testing.expectError(error.InvalidInput, c.evaluate());
        } else try std.testing.expectError(error.InvalidInput, c.parse());
        try std.testing.expectEqual(case.category, c.diagnostic.?.category);
        try std.testing.expectEqualStrings("category", c.diagnostic.?.source_name);
        try std.testing.expect(c.diagnostic.?.message.len > 0);
    }
}

test "array branch compatibility is recursive and empty arrays have a distinct type" {
    var c = try n.Config.init(std.testing.allocator, "s { x = \"$(true ? ${a} : ${b})\" a = [[1]] b = [[\"x\"]] }", null);
    defer c.deinit();
    try c.parse();
    try std.testing.expectError(error.InvalidInput, c.evaluate());
    try std.testing.expectEqualStrings("conditional branch types differ", c.diagnostic.?.message);
    var empty = try n.Config.init(std.testing.allocator, "s { x = \"$(true ? ${a} : ${b})\" a = [] b = [1] }", null);
    defer empty.deinit();
    try empty.parse();
    try std.testing.expectError(error.InvalidInput, empty.evaluate());
    try std.testing.expectEqualStrings("conditional branch types differ", empty.diagnostic.?.message);
}
