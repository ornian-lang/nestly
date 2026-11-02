const std = @import("std");
const n = @import("nestly");

test "scalars, all escapes, comments, colon names, objects and recursive arrays" {
    var c = try n.Config.init(std.testing.allocator,
        \\# comment
        \\package {
        \\ name = "Kest" enabled = true disabled = false count = -42 plus = +7
        \\ escapes = "\"\\\n\r\t\$#"
        \\ targets:native = [{ arch = "x64" }, { arch = "arm64", mode = "release", },]
        \\ child { obj = { nested = { flag = true }, } }
        \\ numbers = [1, 2, 3] names = ["api", "worker"] flags = [true, false]
        \\ matrix = [[1, 2], [3, 4]] empty = [] empties = [[], []]
        \\}
    , "syntax");
    defer c.deinit();
    try c.parse();
    try c.evaluate();
    const p = c.root.?.get("package").?.value.object;
    try std.testing.expectEqual(@as(i64, -42), p.get("count").?.value.integer);
    try std.testing.expectEqual(@as(i64, 7), p.get("plus").?.value.integer);
    try std.testing.expect(!p.get("disabled").?.value.boolean);
    try std.testing.expectEqualStrings("\"\\\n\r\t$#", p.get("escapes").?.value.string);
    try std.testing.expectEqual(@as(usize, 2), p.get("targets:native").?.value.array.len);
    try std.testing.expectEqual(@as(usize, 0), p.get("empty").?.value.array.len);
}
