const std = @import("std");
const Range = @import("diagnostic.zig").Range;

/// Slices and pointers returned by configuration queries belong to its arena.
pub const Value = union(enum) {
    string: []const u8,
    boolean: bool,
    integer: i64,
    array: []const *Node,
    object: *Object,

    /// Borrowed string contents until the owning configuration is deinitialized.
    pub fn asString(self: Value) error{WrongType}![]const u8 {
        return switch (self) {
            .string => |v| v,
            else => error.WrongType,
        };
    }
    /// Returns the integer by value, or WrongType.
    pub fn asInteger(self: Value) error{WrongType}!i64 {
        return switch (self) {
            .integer => |v| v,
            else => error.WrongType,
        };
    }
    /// Returns the boolean by value, or WrongType.
    pub fn asBoolean(self: Value) error{WrongType}!bool {
        return switch (self) {
            .boolean => |v| v,
            else => error.WrongType,
        };
    }
    /// Borrowed array and child nodes; callers must treat the nodes as read-only.
    pub fn asArray(self: Value) error{WrongType}![]const *Node {
        return switch (self) {
            .array => |v| v,
            else => error.WrongType,
        };
    }
    /// Borrowed object until the owning configuration is deinitialized.
    pub fn asObject(self: Value) error{WrongType}!*const Object {
        return switch (self) {
            .object => |v| v,
            else => error.WrongType,
        };
    }
    /// Mutable object, Pointer remains valid until the owning configuration is deinitialized.
    pub fn asObjectMut(self: Value) error{WrongType}!*Object {
        return switch (self) {
            .object => |v| v,
            else => error.WrongType,
        };
    }
};

pub const Node = struct {
    value: Value,
    offset: usize = 0,
    template: ?Range = null,
    scope: ?*Object = null,
    state: enum { fresh, visiting, done } = .fresh,
};

pub const Entry = struct { name: []const u8, node: *Node };

pub const Object = struct {
    parent: ?*Object = null,
    entries: std.ArrayList(Entry) = .empty,

    /// Borrowed read-only node; null means no direct member with this name.
    pub fn get(self: *const Object, name: []const u8) ?*const Node {
        for (self.entries.items) |entry| {
            if (std.mem.eql(u8, entry.name, name)) return entry.node;
        }
        return null;
    }

    /// Mutable direct member lookup. Pointer remains valid until Config.deinit.
    pub fn getMut(self: *Object, name: []const u8) ?*Node {
        for (self.entries.items) |entry| if (std.mem.eql(u8, entry.name, name)) return entry.node;
        return null;
    }
};

/// Structural array type comparison; callers bound nesting before invoking it.
pub fn compatible(a: Value, b: Value) bool {
    if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
    if (a == .array) {
        if (a.array.len == 0 or b.array.len == 0) return a.array.len == b.array.len;
        return compatible(a.array[0].value, b.array[0].value);
    }
    return true;
}
