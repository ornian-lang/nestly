pub const Category = enum { lexing, parsing, type, lookup, cycle, resource };

/// All slices are borrowed from the configuration or static storage, until deinit.
pub const Diagnostic = struct {
    category: Category,
    source_name: []const u8,
    offset: usize,
    line: usize,
    column: usize,
    message: []const u8,
    relevant: []const u8,
};

pub const Error = error{ InvalidInput, OutOfMemory, ResourceLimit, InvalidState };
pub const Range = struct { start: usize, end: usize };
