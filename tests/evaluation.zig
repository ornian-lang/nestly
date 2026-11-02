const std = @import("std");
const n = @import("nestly");

test "forward references, nearest scopes, expressions and deterministic substitution" {
    var c = try n.Config.init(std.testing.allocator,
        \\env {
        \\ root = "$($isPackage ? $packageRoot : $projectRoot)"
        \\ resolver = "$name.$platform"
        \\ forward = "${later}" later = "ready"
        \\ label = "outer"
        \\ child { label = "inner" ref = "${label}/${later}/${env.root}" }
        \\ choice = "$(false ? "yes" : (true ? "no" : "other"))"
        \\ literals = "$$name/\$name/$number/$flag"
        \\}
    , "eval");
    defer c.deinit();
    try c.parse();
    try c.register("isPackage", .{ .boolean = false });
    try c.register("packageRoot", .{ .string = "/package" });
    try c.register("projectRoot", .{ .string = "/project" });
    try c.register("name", .{ .string = "kest" });
    try c.register("platform", .{ .string = "linux" });
    try c.register("number", .{ .integer = -12 });
    try c.register("flag", .{ .boolean = true });
    try std.testing.expectEqual(@as(i64, -12), c.internal("number").?.integer);
    try c.evaluate();
    const e = c.root.?.get("env").?.value.object;
    try std.testing.expectEqualStrings("kest.linux", e.get("resolver").?.value.string);
    try std.testing.expectEqualStrings("ready", e.get("forward").?.value.string);
    try std.testing.expectEqualStrings("inner/ready//project", e.get("child").?.value.object.get("ref").?.value.string);
    try std.testing.expectEqualStrings("no", e.get("choice").?.value.string);
    try std.testing.expectEqualStrings("$name/$name/-12/true", e.get("literals").?.value.string);
}

test "guide fixture evaluates" {
    var c = try n.Config.init(std.testing.allocator, @embedFile("../examples/Ornianfile"), "Ornianfile");
    defer c.deinit();
    try c.parse();
    try c.register("name", .{ .string = "kest" });
    try c.register("platform", .{ .string = "linux" });
    try c.register("isPackage", .{ .boolean = true });
    try c.register("packageRoot", .{ .string = "/pkg" });
    try c.register("projectRoot", .{ .string = "/project" });
    try c.evaluate();
    const lib = c.root.?.get("library").?.value.object.get("blend2d").?.value.object;
    try std.testing.expectEqualStrings("/pkg/lib/libBlend2D.so", lib.get("linux").?.value.string);
    try std.testing.expectEqualStrings("kest.linux", c.root.?.get("extern").?.value.object.get("resolver").?.value.string);
}
