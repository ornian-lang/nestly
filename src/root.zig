const std = @import("std");
const builtin = @import("builtin");
comptime {
    if (!std.mem.eql(u8, builtin.zig_version_string, "0.16.0"))
        @compileError("Nestly requires Zig 0.16.0 exactly");
}

pub const Value = @import("value.zig").Value;
pub const Node = @import("value.zig").Node;
pub const Object = @import("value.zig").Object;
pub const Diagnostic = @import("diagnostic.zig").Diagnostic;
pub const Category = @import("diagnostic.zig").Category;
pub const Error = @import("diagnostic.zig").Error;
pub const max_depth = 128;
pub const max_string_bytes = 1024 * 1024;

/// An owning, single-use parse/evaluation session. Do not copy after initialization.
/// Independent instances may run concurrently with suitable backing allocators.
pub const Config = struct {
    arena: std.heap.ArenaAllocator,
    source: []const u8,
    source_name: []const u8,
    root: ?*Object = null,
    diagnostic: ?Diagnostic = null,
    internals: std.ArrayList(struct { name: []const u8, value: Value }) = .empty,
    phase: enum { initialized, parsed, evaluating, evaluated, failed } = .initialized,

    /// Copies source/name. Caller retains the allocator; it must outlive deinit.
    /// On initialization allocation failure no Config exists and all memory is freed.
    pub fn init(backing_allocator: std.mem.Allocator, source: []const u8, source_name: ?[]const u8) Error!Config {
        var arena = std.heap.ArenaAllocator.init(backing_allocator);
        errdefer arena.deinit();
        const owned_source = try arena.allocator().dupe(u8, source);
        const owned_name = try arena.allocator().dupe(u8, source_name orelse "<memory>");
        return .{ .arena = arena, .source = owned_source, .source_name = owned_name };
    }

    /// Releases all source, tree, internal values, results, and diagnostics.
    pub fn deinit(self: *Config) void {
        self.arena.deinit();
        self.* = undefined;
    }

    /// Parse exactly once. Failed sessions remain valid only for diagnostics/deinit.
    pub fn parse(self: *Config) Error!void {
        if (self.phase != .initialized) return error.InvalidState;
        self.root = @import("parser.zig").parse(self) catch |err| {
            self.phase = .failed;
            self.resourceDiagnostic(err);
            return err;
        };
        self.phase = .parsed;
    }

    /// Deep-copies a typed value, including array/object children. Replaces a name.
    /// Registration is allowed before evaluation, including before parsing.
    /// Input nodes/objects must form a valid readable tree; no borrowed data is kept.
    pub fn register(self: *Config, name: []const u8, value: Value) Error!void {
        if (self.phase != .initialized and self.phase != .parsed) return error.InvalidState;
        self.registerImpl(name, value) catch |err| {
            self.phase = .failed;
            self.resourceDiagnostic(err);
            return err;
        };
    }

    fn registerImpl(self: *Config, name: []const u8, value: Value) Error!void {
        if (!@import("lexer.zig").validName(name)) return self.fail(.lookup, 0, "invalid internal name", "");
        const copy = try self.cloneValue(value, 0);
        for (self.internals.items) |*entry| {
            if (std.mem.eql(u8, entry.name, name)) {
                entry.value = copy;
                return;
            }
        }
        const owned_name = try self.allocator().dupe(u8, name);
        try self.internals.append(self.allocator(), .{ .name = owned_name, .value = copy });
    }

    /// Borrowed typed internal value; survives replacement but not deinit.
    pub fn internal(self: *const Config, name: []const u8) ?Value {
        for (self.internals.items) |entry| {
            if (std.mem.eql(u8, entry.name, name)) return entry.value;
        }
        return null;
    }

    /// Evaluate exactly once after parsing/registration. Query final values only
    /// after success. Failure may leave partial results; inspect diagnostic/deinit.
    pub fn evaluate(self: *Config) Error!void {
        if (self.phase != .parsed) return error.InvalidState;
        self.phase = .evaluating;
        @import("evaluator.zig").evaluate(self) catch |err| {
            self.phase = .failed;
            self.resourceDiagnostic(err);
            return err;
        };
        self.phase = .evaluated;
    }

    /// Replaces a value at a dotted object path, creating no implicit objects.
    /// Values are deep-copied. Can be called after parse or evaluate; evaluated
    /// strings remain literal values and are not re-evaluated.
    pub fn set(self: *Config, path: []const u8, value: Value) Error!void {
        if (self.root == null or self.phase == .failed or self.phase == .evaluating)
            return error.InvalidState;
        var parts = std.mem.splitScalar(u8, path, '.');
        var object = self.root.?;
        while (parts.next()) |part| {
            if (!@import("lexer.zig").validName(part)) return self.fail(.lookup, 0, "invalid update path", path);
            const next = parts.next() orelse {
                const copy = try self.cloneValue(value, 0);
                if (object.getMut(part)) |node| {
                    node.value = copy;
                    node.template = null;
                    node.state = .done;
                    return;
                }
                const name = try self.allocator().dupe(u8, part);
                const node = try self.allocator().create(Node);
                node.* = .{ .value = copy, .scope = object, .state = .done };
                try object.entries.append(self.allocator(), .{ .name = name, .node = node });
                return;
            };
            const child = object.getMut(part) orelse return self.fail(.lookup, 0, "update path parent not found", path);
            if (child.value != .object) return self.fail(.type, child.offset, "update path parent is not an object", path);
            object = child.value.object;
            // Preserve next component by handling traversal below.
            var remaining = std.ArrayList([]const u8).empty;
            try remaining.append(self.allocator(), next);
            while (parts.next()) |p| try remaining.append(self.allocator(), p);
            for (remaining.items[0 .. remaining.items.len - 1]) |p| {
                const intermediate = object.getMut(p) orelse return self.fail(.lookup, 0, "update path parent not found", path);
                if (intermediate.value != .object) return self.fail(.type, intermediate.offset, "update path parent is not an object", path);
                object = intermediate.value.object;
            }
            const leaf = remaining.items[remaining.items.len - 1];
            const copy = try self.cloneValue(value, 0);
            if (object.getMut(leaf)) |node| {
                node.value = copy;
                node.template = null;
                node.state = .done;
            } else {
                const name = try self.allocator().dupe(u8, leaf);
                const node = try self.allocator().create(Node);
                node.* = .{ .value = copy, .scope = object, .state = .done };
                try object.entries.append(self.allocator(), .{ .name = name, .node = node });
            }
            return;
        }
    }

    /// Removes a value by dotted path. Returns lookup/type errors for missing or
    /// non-object parents. Removed arena storage is reclaimed by deinit.
    pub fn remove(self: *Config, path: []const u8) Error!void {
        if (self.root == null or self.phase == .failed or self.phase == .evaluating) return error.InvalidState;
        var parts = std.mem.splitScalar(u8, path, '.');
        const first = parts.next() orelse return self.fail(.lookup, 0, "empty update path", path);
        var object = self.root.?;
        var part = first;
        while (parts.next()) |next| {
            if (!@import("lexer.zig").validName(part)) return self.fail(.lookup, 0, "invalid update path", path);
            const node = object.getMut(part) orelse return self.fail(.lookup, 0, "update path parent not found", path);
            if (node.value != .object) return self.fail(.type, node.offset, "update path parent is not an object", path);
            object = node.value.object;
            part = next;
        }
        if (!@import("lexer.zig").validName(part)) return self.fail(.lookup, 0, "invalid update path", path);
        for (object.entries.items, 0..) |entry, i| if (std.mem.eql(u8, entry.name, part)) {
            _ = object.entries.orderedRemove(i);
            return;
        };
        return self.fail(.lookup, 0, "update target not found", path);
    }

    /// Writes the current tree as valid Nestly text to path, replacing the file.
    pub fn writeUpdate(self: *Config, io: std.Io, path: []const u8) Error!void {
        return @import("writer.zig").writeUpdate(self, io, path);
    }

    /// Appends a copied value to an array at path.
    pub fn append(self: *Config, path: []const u8, value: Value) Error!void {
        const length = try self.arrayLength(path);
        return self.insert(path, length, value);
    }

    /// Inserts a copied value at index; index == length appends.
    pub fn insert(self: *Config, path: []const u8, index: usize, value: Value) Error!void {
        const node = try self.findMutable(path);
        if (node.value != .array) return self.fail(.type, node.offset, "update target is not an array", path);
        const old = node.value.array;
        if (index > old.len) return self.fail(.lookup, node.offset, "array index out of bounds", path);
        if (old.len > 0 and !@import("value.zig").compatible(old[0].value, value))
            return self.fail(.type, node.offset, "array element types differ", path);
        const items = try self.allocator().alloc(*Node, old.len + 1);
        @memcpy(items[0..index], old[0..index]);
        const added = try self.allocator().create(Node);
        added.* = .{ .value = try self.cloneValue(value, 0), .scope = node.scope, .state = .done };
        items[index] = added;
        @memcpy(items[index + 1 ..], old[index..]);
        node.value = .{ .array = items };
        node.template = null;
        node.state = .done;
    }

    /// Replaces an array element with a copied value.
    pub fn updateIndex(self: *Config, path: []const u8, index: usize, value: Value) Error!void {
        const node = try self.findMutable(path);
        if (node.value != .array) return self.fail(.type, node.offset, "update target is not an array", path);
        if (index >= node.value.array.len) return self.fail(.lookup, node.offset, "array index out of bounds", path);
        if (node.value.array.len > 1 and !@import("value.zig").compatible(node.value.array[if (index == 0) 1 else 0].value, value))
            return self.fail(.type, node.offset, "array element types differ", path);
        const added = try self.allocator().create(Node);
        added.* = .{ .value = try self.cloneValue(value, 0), .scope = node.scope, .state = .done };
        const items = try self.allocator().dupe(*Node, node.value.array);
        items[index] = added;
        node.value = .{ .array = items };
    }

    /// Removes an array element by index.
    pub fn removeIndex(self: *Config, path: []const u8, index: usize) Error!void {
        const node = try self.findMutable(path);
        if (node.value != .array) return self.fail(.type, node.offset, "update target is not an array", path);
        const old = node.value.array;
        if (index >= old.len) return self.fail(.lookup, node.offset, "array index out of bounds", path);
        const items = try self.allocator().alloc(*Node, old.len - 1);
        @memcpy(items[0..index], old[0..index]);
        @memcpy(items[index..], old[index + 1 ..]);
        node.value = .{ .array = items };
    }

    fn arrayLength(self: *Config, path: []const u8) Error!usize {
        const node = try self.findMutable(path);
        if (node.value != .array) return self.fail(.type, node.offset, "update target is not an array", path);
        return node.value.array.len;
    }

    fn findMutable(self: *Config, path: []const u8) Error!*Node {
        if (self.root == null or self.phase == .failed or self.phase == .evaluating) return error.InvalidState;
        var parts = std.mem.splitScalar(u8, path, '.');
        var object = self.root.?;
        var last: ?[]const u8 = null;
        while (parts.next()) |part| {
            if (!@import("lexer.zig").validName(part)) return self.fail(.lookup, 0, "invalid update path", path);
            if (last) |previous| {
                const parent = object.getMut(previous) orelse return self.fail(.lookup, 0, "update path parent not found", path);
                if (parent.value != .object) return self.fail(.type, parent.offset, "update path parent is not an object", path);
                object = parent.value.object;
            }
            last = part;
        }
        return object.getMut(last orelse return self.fail(.lookup, 0, "empty update path", path)) orelse
            self.fail(.lookup, 0, "update target not found", path);
    }

    /// Internal helper. Returned allocator borrows this unmoved Config's arena.
    pub fn allocator(self: *Config) std.mem.Allocator {
        return self.arena.allocator();
    }

    /// Internal helper. Message/relevant must borrow source or static storage.
    pub fn fail(self: *Config, category: Category, offset: usize, message: []const u8, relevant: []const u8) Error {
        self.recordDiagnostic(category, offset, message, relevant);
        return if (category == .resource) error.ResourceLimit else error.InvalidInput;
    }

    fn recordDiagnostic(self: *Config, category: Category, offset: usize, message: []const u8, relevant: []const u8) void {
        if (self.diagnostic == null) {
            const bounded = @min(offset, self.source.len);
            var line: usize = 1;
            var column: usize = 1;
            for (self.source[0..bounded]) |ch| {
                if (ch == '\n') {
                    line += 1;
                    column = 1;
                } else column += 1;
            }
            self.diagnostic = .{ .category = category, .source_name = self.source_name, .offset = bounded, .line = line, .column = column, .message = message, .relevant = relevant };
        }
    }

    fn resourceDiagnostic(self: *Config, err: Error) void {
        if (err == error.OutOfMemory) self.recordDiagnostic(.resource, 0, "allocation failed", "");
    }

    fn cloneValue(self: *Config, value: Value, depth: usize) Error!Value {
        if (depth >= max_depth) return self.fail(.resource, 0, "internal value nesting limit exceeded", "");
        const a = self.allocator();
        return switch (value) {
            .string => |v| .{ .string = try a.dupe(u8, v) },
            .boolean, .integer => value,
            .array => |items| blk: {
                const copy = try a.alloc(*Node, items.len);
                for (items, 0..) |item, i| {
                    copy[i] = try a.create(Node);
                    copy[i].* = .{ .value = try self.cloneValue(item.value, depth + 1), .state = .done };
                    if (i > 0 and !@import("value.zig").compatible(copy[0].value, copy[i].value))
                        return self.fail(.type, 0, "mixed internal array types", "");
                }
                break :blk .{ .array = copy };
            },
            .object => |obj| blk: {
                const copy = try a.create(Object);
                copy.* = .{};
                for (obj.entries.items) |entry| {
                    if (!@import("lexer.zig").validName(entry.name) or copy.get(entry.name) != null)
                        return self.fail(.type, 0, "invalid or duplicate internal object key", "");
                    const node = try a.create(Node);
                    node.* = .{ .value = try self.cloneValue(entry.node.value, depth + 1), .state = .done };
                    try copy.entries.append(a, .{ .name = try a.dupe(u8, entry.name), .node = node });
                }
                break :blk .{ .object = copy };
            },
        };
    }
};
