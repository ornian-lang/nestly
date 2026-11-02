const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const module = b.addModule("nestly", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const library = b.addLibrary(.{ .name = "nestly", .root_module = module, .linkage = .static });
    b.installArtifact(library);
    const test_step = b.step("test", "Run Nestly tests");
    const tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "nestly", .module = module }},
    }) });
    test_step.dependOn(&b.addRunArtifact(tests).step);
    const example = b.addExecutable(.{ .name = "nestly-example", .root_module = b.createModule(.{
        .root_source_file = b.path("examples/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "nestly", .module = module }},
    }) });
    const example_step = b.step("example", "Run the embedding example");
    example_step.dependOn(&b.addRunArtifact(example).step);
}
