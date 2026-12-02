const std = @import("std");
const nestly = @import("nestly");

/// `zig build update-example` writes an updated config into zig-out/.
pub fn main() !void {
    const io = std.Io.Threaded.global_single_threaded.io();
    try std.Io.Dir.cwd().createDirPath(io, "zig-out");
    const path = "zig-out/config.nestly";
    const source = "config { origin { name = \"originx\" remotes = [] } root = \"$projectRoot\" }";
    var config = try nestly.Config.init(std.heap.page_allocator, source, path);
    defer config.deinit();
    try config.parse();

    const remote = try std.heap.page_allocator.create(nestly.Object);
    remote.* = .{};
    const name = try std.heap.page_allocator.create(nestly.Node);
    name.* = .{ .value = .{ .string = "value added" } };
    const url = try std.heap.page_allocator.create(nestly.Node);
    url.* = .{ .value = .{ .string = "https://example.test" } };
    try remote.entries.append(std.heap.page_allocator, .{ .name = "name", .node = name });
    try remote.entries.append(std.heap.page_allocator, .{ .name = "url", .node = url });
    try config.append("config.origin.remotes", .{ .object = remote });
    try config.writeUpdate(io, path);
}
