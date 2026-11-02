const std = @import("std");
const n = @import("nestly");

fn successfulSession(allocator: std.mem.Allocator) !void {
    var c = try n.Config.init(allocator, @embedFile("../examples/Ornianfile"), "allocations");
    defer c.deinit();
    try c.parse();
    try c.register("name", .{ .string = "kest" });
    try c.register("platform", .{ .string = "linux" });
    try c.register("isPackage", .{ .boolean = true });
    try c.register("packageRoot", .{ .string = "/pkg" });
    try c.register("projectRoot", .{ .string = "/project" });
    try c.evaluate();
}

fn failingSession(allocator: std.mem.Allocator, source: []const u8, evaluation: bool) !void {
    var c = try n.Config.init(allocator, source, null);
    defer c.deinit();
    c.parse() catch |err| {
        if (err == error.OutOfMemory) {
            try std.testing.expectEqual(n.Category.resource, c.diagnostic.?.category);
            return err;
        }
        try std.testing.expectEqual(error.InvalidInput, err);
        try std.testing.expect(!evaluation);
        return;
    };
    try std.testing.expect(evaluation);
    c.evaluate() catch |err| {
        if (err == error.OutOfMemory) {
            try std.testing.expectEqual(n.Category.resource, c.diagnostic.?.category);
            return err;
        }
        try std.testing.expectEqual(error.InvalidInput, err);
        return;
    };
    return error.ExpectedFailure;
}

fn registeredTreeSession(allocator: std.mem.Allocator) !void {
    var c = try n.Config.init(allocator, "s {}", null);
    defer c.deinit();
    var leaf = n.Node{ .value = .{ .string = "copied text" } };
    var items = [_]*n.Node{&leaf};
    var array = n.Node{ .value = .{ .array = &items } };
    var obj = n.Object{};
    defer obj.entries.deinit(std.testing.allocator);
    try obj.entries.append(std.testing.allocator, .{ .name = "strings", .node = &array });
    try c.register("settings", .{ .object = &obj });
    try c.parse();
    try c.evaluate();
}

test "every backing allocation failure cleans up successful and failing sessions" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, successfulSession, .{});
    try std.testing.checkAllAllocationFailures(std.testing.allocator, registeredTreeSession, .{});
    try std.testing.checkAllAllocationFailures(std.testing.allocator, failingSession, .{
        "s { a = [{ x = 1 }, { x = 2 }] b = [\"one\", \"two\"] broken = }", false,
    });
    try std.testing.checkAllAllocationFailures(std.testing.allocator, failingSession, .{
        "s { a = \"${b}\" b = \"prefix ${c}\" c = \"$missing\" }", true,
    });
}

test "source, source name and typed internals are copied; sessions are independent" {
    var source = [_]u8{ 's', ' ', '{', 'x', '=', '"', '$', 'n', '"', '}' };
    var source_name = [_]u8{ 's', 'r', 'c' };
    var c = try n.Config.init(std.testing.allocator, &source, &source_name);
    defer c.deinit();
    @memset(&source, '!');
    @memset(&source_name, '!');
    try c.parse();
    var internal_text = [_]u8{ 'o', 'l', 'd' };
    try c.register("n", .{ .string = &internal_text });
    @memset(&internal_text, '!');
    try std.testing.expectEqualStrings("old", c.internal("n").?.string);
    try c.register("n", .{ .integer = 42 });
    var other = try n.Config.init(std.testing.allocator, "s { x = \"$n\" }", null);
    defer other.deinit();
    try other.parse();
    try other.register("n", .{ .boolean = false });
    try other.evaluate();
    try c.evaluate();
    try std.testing.expectEqualStrings("42", c.root.?.get("s").?.value.object.get("x").?.value.string);
    try std.testing.expectEqualStrings("false", other.root.?.get("s").?.value.object.get("x").?.value.string);
    try std.testing.expectEqualStrings("src", c.source_name);
    try std.testing.expectError(error.InvalidState, c.parse());
    try std.testing.expectError(error.InvalidState, c.evaluate());
    try std.testing.expectError(error.InvalidState, c.register("n", .{ .integer = 0 }));
}

test "registration deep copies arrays and objects and rejects mixed internal arrays" {
    var c = try n.Config.init(std.testing.allocator, "s {}", null);
    defer c.deinit();
    var first = n.Node{ .value = .{ .integer = 1 } };
    var second = n.Node{ .value = .{ .integer = 2 } };
    var items = [_]*n.Node{ &first, &second };
    try c.register("numbers", .{ .array = &items });
    first.value = .{ .integer = 99 };
    try std.testing.expectEqual(@as(i64, 1), c.internal("numbers").?.array[0].value.integer);
    var obj = n.Object{};
    defer obj.entries.deinit(std.testing.allocator);
    try obj.entries.append(std.testing.allocator, .{ .name = "answer", .node = &second });
    try c.register("object", .{ .object = &obj });
    second.value = .{ .string = "changed" };
    try std.testing.expectEqual(@as(i64, 2), c.internal("object").?.object.get("answer").?.value.integer);
    try std.testing.expectError(error.WrongType, c.internal("object").?.asBoolean());
    try std.testing.expectError(error.InvalidInput, c.register("mixed", .{ .array = &items }));
    try std.testing.expectEqual(n.Category.type, c.diagnostic.?.category);
}
