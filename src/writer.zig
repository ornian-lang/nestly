const std = @import("std");
const api = @import("root.zig");

pub fn writeUpdate(config: *api.Config, io: std.Io, path: []const u8) api.Error!void {
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(config.allocator());
    const root = config.root orelse return error.InvalidState;
    for (root.entries.items) |entry| {
        try out.appendSlice(config.allocator(), entry.name);
        try out.appendSlice(config.allocator(), " {\n");
        try objectBody(config, &out, entry.node.value.object, 1);
        try out.appendSlice(config.allocator(), "}\n");
    }
    var file = std.Io.Dir.cwd().createFileAtomic(io, path, .{ .replace = true }) catch
        return error.InvalidInput;
    defer file.deinit(io);
    file.file.writeStreamingAll(io, out.items) catch return error.InvalidInput;
    file.replace(io) catch return error.InvalidInput;
}

fn indent(config: *api.Config, out: *std.ArrayList(u8), depth: usize) api.Error!void {
    for (0..depth * 4) |_| try out.append(config.allocator(), ' ');
}

fn objectBody(config: *api.Config, out: *std.ArrayList(u8), obj: *api.Object, depth: usize) api.Error!void {
    for (obj.entries.items) |entry| {
        try indent(config, out, depth);
        if (entry.node.value == .object) {
            try out.appendSlice(config.allocator(), entry.name);
            try out.appendSlice(config.allocator(), " {\n");
            try objectBody(config, out, entry.node.value.object, depth + 1);
            try indent(config, out, depth);
            try out.appendSlice(config.allocator(), "}\n");
        } else {
            try out.appendSlice(config.allocator(), entry.name);
            try out.appendSlice(config.allocator(), " = ");
            try value(config, out, entry.node.value, depth);
            try out.append(config.allocator(), '\n');
        }
    }
}

fn value(config: *api.Config, out: *std.ArrayList(u8), v: api.Value, depth: usize) api.Error!void {
    switch (v) {
        .string => |s| try quoted(config, out, s),
        .boolean => |b| try out.appendSlice(config.allocator(), if (b) "true" else "false"),
        .integer => |i| {
            var buf: [32]u8 = undefined;
            const text = std.fmt.bufPrint(&buf, "{d}", .{i}) catch unreachable;
            try out.appendSlice(config.allocator(), text);
        },
        .object => |obj| {
            try out.appendSlice(config.allocator(), "{ ");
            for (obj.entries.items, 0..) |entry, i| {
                if (i > 0) try out.appendSlice(config.allocator(), ", ");
                try out.appendSlice(config.allocator(), entry.name);
                try out.appendSlice(config.allocator(), " = ");
                try value(config, out, entry.node.value, depth + 1);
            }
            try out.appendSlice(config.allocator(), " }");
        },
        .array => |items| {
            if (items.len == 0) return out.appendSlice(config.allocator(), "[]");
            try out.appendSlice(config.allocator(), "[\n");
            for (items, 0..) |item, i| {
                try indent(config, out, depth + 1);
                try value(config, out, item.value, depth + 1);
                if (i + 1 < items.len) try out.append(config.allocator(), ',');
                try out.append(config.allocator(), '\n');
            }
            try indent(config, out, depth);
            try out.append(config.allocator(), ']');
        },
    }
}

fn quoted(config: *api.Config, out: *std.ArrayList(u8), text: []const u8) api.Error!void {
    try out.append(config.allocator(), '"');
    for (text) |ch| switch (ch) {
        '"' => try out.appendSlice(config.allocator(), "\\\""),
        '\\' => try out.appendSlice(config.allocator(), "\\\\"),
        '\n' => try out.appendSlice(config.allocator(), "\\n"),
        '\r' => try out.appendSlice(config.allocator(), "\\r"),
        '\t' => try out.appendSlice(config.allocator(), "\\t"),
        else => try out.append(config.allocator(), ch),
    };
    try out.append(config.allocator(), '"');
}
