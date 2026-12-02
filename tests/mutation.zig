const std = @import("std");
const n = @import("nestly");

test "writeUpdate round trips every value kind and in-memory edits" {
    const io = std.Io.Threaded.global_single_threaded.io();
    const path = "zig-out/nestly-write-update-test.nestly";
    try std.Io.Dir.cwd().createDirPath(io, "zig-out");
    defer std.Io.Dir.cwd().deleteFile(io, path) catch {};
    var c = try n.Config.init(std.testing.allocator, "config { origin { name = \"originx\" remotes = [] } root = \"$projectRoot\" count = 1 enabled = false nested = [[1], [2]] }", path);
    defer c.deinit();
    try c.parse();
    try c.set("config.origin.name", .{ .string = "quoted \"name\"" });
    try c.set("config.added", .{ .boolean = true });
    try c.set("config.count", .{ .integer = -22 });
    try c.append("config.origin.remotes", .{ .object = blk: {
        const allocator = c.allocator();
        const obj = try allocator.create(n.Object);
        obj.* = .{};
        const name = try allocator.create(n.Node);
        name.* = .{ .value = .{ .string = "value added" } };
        const url = try allocator.create(n.Node);
        url.* = .{ .value = .{ .string = "https://example.test" } };
        try obj.entries.append(allocator, .{ .name = "name", .node = name });
        try obj.entries.append(allocator, .{ .name = "url", .node = url });
        break :blk obj;
    } });
    try c.insert("config.nested", 1, .{ .array = &.{blk: {
        const item = try c.allocator().create(n.Node);
        item.* = .{ .value = .{ .integer = 3 } };
        break :blk item;
    }} });
    try c.updateIndex("config.nested", 0, .{ .array = &.{blk: {
        const item = try c.allocator().create(n.Node);
        item.* = .{ .value = .{ .integer = 9 } };
        break :blk item;
    }} });
    try c.removeIndex("config.nested", 1);
    try c.writeUpdate(io, path);
    const text = try std.Io.Dir.cwd().readFileAlloc(io, path, std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(text);
    try std.testing.expect(std.mem.indexOf(u8, text, "remotes = [\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "name = \"quoted \\\"name\\\"\"") != null);
    var roundtrip = try n.Config.init(std.testing.allocator, text, path);
    defer roundtrip.deinit();
    try roundtrip.parse();
    const config = roundtrip.root.?.get("config").?.value.object;
    const origin = config.get("origin").?.value.object;
    try std.testing.expectEqualStrings("quoted \"name\"", origin.get("name").?.value.string);
    try std.testing.expectEqual(@as(usize, 1), origin.get("remotes").?.value.array.len);
    try std.testing.expectEqual(@as(i64, -22), config.get("count").?.value.integer);
    try std.testing.expect(config.get("enabled").?.value.boolean == false);
    try std.testing.expect(config.get("added").?.value.boolean);
    try std.testing.expectEqual(@as(usize, 2), config.get("nested").?.value.array.len);
    try std.testing.expectEqual(@as(i64, 9), config.get("nested").?.value.array[0].value.array[0].value.integer);
}
