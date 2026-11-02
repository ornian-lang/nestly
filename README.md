# Nestly

A reusable configuration parser and evaluator for **Zig 0.16.0 exactly**.
See [SPEC.md](SPEC.md) for the complete syntax and semantics and
[examples/Ornianfile](examples/Ornianfile) for the guide fixture.

```text
zig version                       # must print 0.16.0
zig fmt build.zig build.zig.zon test.zig src tests examples/main.zig
zig build
zig build test --summary all
zig build example
```

The library has no dependencies or runtime I/O. An embedding application supplies
source bytes and typed internal values, and handles files and diagnostic output
using its own I/O context. `zig build` installs a static library; Zig consumers
use the `nestly` module exposed by `build.zig`.

For a local package dependency, add `.nestly = .{ .path = "../nestly" }` to your
`build.zig.zon` dependencies, then wire the module into your executable:

```zig
const dep = b.dependency("nestly", .{ .target = target, .optimize = optimize });
exe.root_module.addImport("nestly", dep.module("nestly"));
```

```zig
const std = @import("std");
const nestly = @import("nestly");

pub fn main() !void {
    var config = try nestly.Config.init(std.heap.page_allocator,
        "env { root = \"$projectRoot\" }", "settings.nestly");
    defer config.deinit();
    try config.parse();
    try config.register("projectRoot", .{ .string = "/project" });
    try config.evaluate();
    const env = try config.root.?.get("env").?.value.asObject();
    const root = try env.get("root").?.value.asString();
    _ = root; // "/project", borrowed until config.deinit()
}
```

Ownership and API contracts:

| API | Contract |
| --- | --- |
| `Config.init(allocator, source, optional_name)` | Copies both byte buffers into a new arena. The allocator must outlive the configuration. Initialization failure frees everything; no configuration/diagnostic is returned. |
| `parse()` | Runs once. Builds `root`, whose direct members are sections. Input buffers can be released immediately after `init`. Strings before evaluation are decoded templates, not final values. |
| `register(name, Value)` | Allowed before or after parsing, before evaluation. Copies the name and recursively copies the typed value, including strings, nodes and objects. Replacing a name is allowed. Previous storage remains in the arena until `deinit`. Caller-supplied trees must contain valid readable pointers and slices; cyclic/deep trees fail at the depth limit. |
| `internal(name)` | Returns an optional borrowed typed value. Replacing a registration does not invalidate a previously returned value. |
| `evaluate()` | Runs once after parsing. Updates strings in place; only query final values after success. Failure can leave partial results. Both conditional branches are evaluated and checked. Registered strings are literal values and are never rescanned as templates. |
| `Object.get(name)` | Returns an optional borrowed read-only node for a direct member. No implicit path lookup occurs in the query API. |
| `Value.asString/asInteger/asBoolean/asArray/asObject()` | Typed accessors return `error.WrongType` on mismatch. All returned slices/pointers borrow arena storage. Integers and booleans are returned by value. |
| `diagnostic` | Optional first diagnostic, with category, source name, byte offset, one-based byte line/column, message, and relevant text when available. Slices last until `deinit`. Allocation failure uses a static message without further allocations. |
| `deinit()` | Frees all allocations, including partial parse/evaluation/registration data. Invalidates every borrowed value, pointer, slice, and diagnostic. Call once for each successful `init`, including after failure. |

Do not copy an initialized `Config`, mutate returned trees, or use one instance
concurrently. Multiple independent instances can be used concurrently with
appropriate backing allocators. Public implementation helpers (`allocator`,
`fail`, lexer/parser/evaluator entry points) are for library internals.

Failures in parsing, registration, or evaluation make the session terminal:
inspect `diagnostic` and call `deinit`. Invalid user input returns
`error.InvalidInput`, nesting/output limits return `error.ResourceLimit`, and
allocation failures return `error.OutOfMemory`. Wrong API ordering returns
`error.InvalidState`; this is a caller error and does not create a source
diagnostic. Fixing input or internals requires a new configuration.

Initial-version boundaries: ASCII names; byte strings without Unicode escape
syntax; signed i64 integers; no floats, null, arithmetic, logical operators,
functions, or array-index paths. Empty arrays have a distinct recursive type.
Limits are a 128-frame nesting budget for parsing/evaluation and 1 MiB per final
string. This is an initial implementation, not a production-readiness claim.

Tests cover the guide fixture, all value kinds and escapes, nested structures,
type rejection, scoped and forward lookups, conditionals, cycles, source
locations, ownership, allocation failures, limits, and deterministic malformed
byte inputs. Tests use Zig's testing allocator to detect leaks.
