const std = @import("std");
const n = @import("nestly");

test "deep input fails with a resource diagnostic" {
    var src: std.ArrayList(u8) = .empty;
    defer src.deinit(std.testing.allocator);
    try src.appendSlice(std.testing.allocator, "s { x = ");
    for (0..n.max_depth + 1) |_| try src.append(std.testing.allocator, '[');
    for (0..n.max_depth + 1) |_| try src.append(std.testing.allocator, ']');
    try src.append(std.testing.allocator, '}');
    var c = try n.Config.init(std.testing.allocator, src.items, "deep");
    defer c.deinit();
    try std.testing.expectError(error.ResourceLimit, c.parse());
    try std.testing.expectEqual(n.Category.resource, c.diagnostic.?.category);
}

test "string expansion has an explicit output limit" {
    const text = try std.testing.allocator.alloc(u8, n.max_string_bytes);
    defer std.testing.allocator.free(text);
    @memset(text, 'a');
    var c = try n.Config.init(std.testing.allocator, "s { x = \"$large!\" }", null);
    defer c.deinit();
    try c.parse();
    try c.register("large", .{ .string = text });
    try std.testing.expectError(error.ResourceLimit, c.evaluate());
    try std.testing.expectEqual(n.Category.resource, c.diagnostic.?.category);
}

test "deterministic malformed byte inputs return without panics or leaks" {
    var rng = std.Random.DefaultPrng.init(0x4e6573746c79);
    var bytes: [160]u8 = undefined;
    for (0..1000) |_| {
        const len = rng.random().uintLessThan(usize, bytes.len);
        rng.random().bytes(bytes[0..len]);
        var c = try n.Config.init(std.testing.allocator, bytes[0..len], "random");
        defer c.deinit();
        c.parse() catch |err| {
            try std.testing.expect(err == error.InvalidInput or err == error.ResourceLimit);
            continue;
        };
        c.evaluate() catch |err| {
            try std.testing.expect(err == error.InvalidInput or err == error.ResourceLimit);
        };
    }
}

test "mutations of valid syntax reach parser and evaluator error paths" {
    var rng = std.Random.DefaultPrng.init(0x1026);
    const fixture = @embedFile("../examples/Ornianfile");
    var bytes: [fixture.len]u8 = undefined;
    for (0..500) |_| {
        @memcpy(&bytes, fixture);
        bytes[rng.random().uintLessThan(usize, bytes.len)] = rng.random().int(u8);
        var c = try n.Config.init(std.testing.allocator, &bytes, "mutated");
        defer c.deinit();
        c.parse() catch |err| {
            try std.testing.expect(err == error.InvalidInput or err == error.ResourceLimit);
            try std.testing.expect(c.diagnostic != null);
            continue;
        };
        c.evaluate() catch |err| {
            try std.testing.expect(err == error.InvalidInput or err == error.ResourceLimit);
            try std.testing.expect(c.diagnostic != null);
        };
    }
}
