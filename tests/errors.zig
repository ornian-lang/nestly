const std = @import("std");
const n = @import("nestly");

test "malformed syntax and incompatible arrays are recoverable" {
    const cases = [_][]const u8{
        "s { x = [1, \"two\"] }", "s { x = [[1], [\"two\"]] }",
        "s { x = [[], [1]] }",    "s { x = 1 x = 2 }",
        "s {} s {}",              "s { x {} x = 1 }",
        "s { x = [1 2] }",        "s { x = { a = 1 b = 2 } }",
        "s { x = 1",              "s { x = 1.5 }",
        "s { x = null }",         "s { 1x = 0 }",
        "s { x = \"\\q\" }",      "s { x = \"unterminated }",
        "s { x = \"a\nb\" }",     "s { x = 9223372036854775808 }",
        "x = 1",                  "s { x = [ }",
        "s { x = \"$(\\q)\" }",
    };
    for (cases) |source| {
        var c = try n.Config.init(std.testing.allocator, source, "bad");
        defer c.deinit();
        try std.testing.expectError(error.InvalidInput, c.parse());
        try std.testing.expect(c.diagnostic != null);
    }
}

test "evaluation errors include lookup, types, malformed expressions and cycles" {
    const cases = [_][]const u8{
        "s { x = \"$missing\" }",                    "s { x = \"${missing}\" }",
        "s { x = \"${x}\" }",                        "s { x = \"${y}\" y = \"${x}\" }",
        "s { x = \"${a}\" a = [] }",                 "s { x = \"${a}\" a = {} }",
        "s { x = \"$(true ? true : \"no\")\" }",     "s { x = \"$(\"yes\" ? true : false)\" }",
        "s { x = \"${a.b}\" a = 1 }",                "s { x = \"${a..b}\" }",
        "s { x = \"$\" }",                           "s { x = \"$(true false)\" }",
        "s { x = \"$(true ? \"ok\" : $missing)\" }",
    };
    for (cases) |source| {
        var c = try n.Config.init(std.testing.allocator, source, "bad-eval");
        defer c.deinit();
        try c.parse();
        try std.testing.expectError(error.InvalidInput, c.evaluate());
        try std.testing.expect(c.diagnostic != null);
    }
}

test "original byte source positions" {
    var c = try n.Config.init(std.testing.allocator, "s {\n  x = 1\n  x = 2\n}", "position");
    defer c.deinit();
    try std.testing.expectError(error.InvalidInput, c.parse());
    try std.testing.expectEqual(@as(usize, 3), c.diagnostic.?.line);
    try std.testing.expectEqual(@as(usize, 3), c.diagnostic.?.column);
    var e = try n.Config.init(std.testing.allocator, "s {\n x = \"prefix $missing\"\n}", "position");
    defer e.deinit();
    try e.parse();
    try std.testing.expectError(error.InvalidInput, e.evaluate());
    try std.testing.expectEqual(@as(usize, 2), e.diagnostic.?.line);
    try std.testing.expectEqual(@as(usize, 14), e.diagnostic.?.column);
}
