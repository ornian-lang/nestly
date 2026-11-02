const std = @import("std");
const nestly = @import("nestly");

// No runtime I/O: the host owns loading source and presenting diagnostics.
pub fn main() !void {
    var config = try nestly.Config.init(std.heap.page_allocator, @embedFile("Ornianfile"), "Ornianfile");
    defer config.deinit();
    try config.parse();
    try config.register("name", .{ .string = "kest" });
    try config.register("platform", .{ .string = "linux" });
    try config.register("isPackage", .{ .boolean = true });
    try config.register("packageRoot", .{ .string = "/pkg" });
    try config.register("projectRoot", .{ .string = "/project" });
    try config.evaluate();
    const library = try config.root.?.get("library").?.value.asObject();
    const blend2d = try library.get("blend2d").?.value.asObject();
    const linux = try blend2d.get("linux").?.value.asString();
    if (!std.mem.eql(u8, linux, "/pkg/lib/libBlend2D.so")) return error.UnexpectedResult;
}
