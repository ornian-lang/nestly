# Nestly

Nestly helps developers manage application configuration without turning settings files into a mess of copy-pasted values and environment-specific hacks. It reads a small, structured configuration language and evaluates templates, conditional expressions, and scoped lookups so teams can define relationships between values instead of repeating them. The result is cleaner config files that stay honest about where data comes from and what shape they have.

## Description

Nestly is a zero-dependency configuration library for Zig that turns human-readable config files into typed, evaluated data structures. It supports hierarchical sections, string interpolation, boolean conditions, and scoped references, all with precise source diagnostics when something goes wrong. Whether you are wiring up build settings, feature flags, or deployment metadata, Nestly keeps configuration declarative and self-contained.

## Features

- **Hierarchical configuration**: nest sections and key-value pairs as deep as you need.
- **String interpolation**: pull in internal values with `$name`, configuration paths with `${a.b}`, and expressions with `$(...)`.
- **Typed values**: strings, booleans, signed 64-bit integers, arrays, and objects with structural type checking.
- **Conditional expressions**: write `condition ? then : else` with both branches type checked.
- **Scoped lookups**: references search the current object first, then walk up through parents.
- **Cycle detection**: catches direct and indirect reference loops before they hang the process.
- **First-class diagnostics**: every failure includes category, source name, byte offset, and line/column information.
- **No runtime I/O**: the host application supplies source bytes and handles all file and output concerns.
- **No global state**: independent sessions can run concurrently with their own allocators.

## Installation

- Clone the repository:

```bash
git clone <repository-url>
```

- Move into the project folder:

```bash
cd nestly
```

- Make sure you have Zig 0.16.0 installed:

```bash
zig version
```

The output must be `0.16.0`.

- Build the static library:

```bash
zig build
```

- Run the full test suite:

```bash
zig build test --summary all
```

## Usage

A minimal embedding looks like this:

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
    std.debug.print("root = {s}\n", .{root});
}
```

You can also run the bundled example:

```bash
zig build example
```

For the complete grammar, value rules, and interpolation semantics, see [SPEC.md](./SPEC.md).

## API Documentation

### `Config.init(allocator, source, source_name)`

Creates a new configuration session. It copies the source bytes and optional name into an arena owned by the returned `Config`. The allocator must outlive the configuration.

```zig
var config = try nestly.Config.init(std.heap.page_allocator, source, "app.conf");
defer config.deinit();
```

### `Config.parse()`

Parses the source into a tree of sections and values. Call exactly once.

```zig
try config.parse();
```

### `Config.register(name, value)`

Supplies an internal value that templates can reference with `$name`. Values are deep-copied into the arena. Call before `evaluate`.

```zig
try config.register("projectRoot", .{ .string = "/project" });
```

### `Config.internal(name)`

Returns an optional borrowed view of a registered internal value.

```zig
const value = config.internal("projectRoot") orelse return error.MissingInternal;
```

### `Config.evaluate()`

Resolves templates, references, and expressions in place. Query final values only after this succeeds.

```zig
try config.evaluate();
```

### In-memory updates and write-back

`Config.set(path, value)` replaces or adds a value at a dotted object path;
`remove(path)` removes a key. Arrays support `append`, `insert`, `updateIndex`,
and `removeIndex`. Values are copied into the configuration arena and arrays
enforce the same recursive homogeneous-type rule as parsing.

`writeUpdate(io, path)` serializes the complete tree and atomically replaces the
destination. Pass the host application's `std.Io`; Nestly does not create a
global I/O context. It writes normalized four-space formatting, so comments and
the source's original whitespace are not retained.

```zig
try config.append("config.origin.remotes", .{ .object = remote });
try config.set("config.root", .{ .string = "$projectRoot" });
try config.writeUpdate(io, "config.nestly");
```

Run `zig build update-example` for a complete example that writes
`zig-out/config.nestly`.

### `Config.deinit()`

Frees every allocation owned by the session, including partial results and diagnostics. Invalidates all borrowed pointers and slices.

### `Object.get(name)`

Looks up a direct member of an object. Returns an optional borrowed node or `null`.

```zig
const node = config.root.?.get("env") orelse return error.MissingSection;
const env = try node.value.asObject();
```

### `Value.asString()`, `Value.asInteger()`, `Value.asBoolean()`, `Value.asArray()`, `Value.asObject()`

Typed accessors return the underlying value, or `error.WrongType` on mismatch. Strings, arrays, and objects are borrowed from the arena. Integers and booleans are returned by value.

```zig
const root = try env.get("root").?.value.asString();
const count = try config.root.?.get("count").?.value.asInteger();
```

### `Diagnostic`

When a call fails, the first diagnostic is available at `config.diagnostic`. It contains the category, source name, byte offset, one-based line and column, message, and relevant text.

```zig
if (config.diagnostic) |d| {
    std.debug.print("{s}:{d}:{d}: {s}\n", .{ d.source_name, d.line, d.column, d.message });
}
```

## Technologies Used

| Technology       | Description                                              | Link                                                        |
| ---------------- | -------------------------------------------------------- | ----------------------------------------------------------- |
| Zig              | Systems programming language used for the implementation | [ziglang.org](https://ziglang.org/)                         |
| Zig Build System | Native build and package management                      | [Zig Build System](https://ziglang.org/learn/build-system/) |

## Contributing

Contributions are welcome. Start by reading [SPEC.md](./SPEC.md) to understand the grammar, then open an issue or pull request with a clear description of the change. Please make sure `zig build test` passes before submitting.

## Badges

[![Zig](https://img.shields.io/badge/Zig-F7A41D?style=for-the-badge&logo=zig&logoColor=white)](https://ziglang.org/)

[![Readme was generated by Dokugen](https://img.shields.io/badge/Readme%20was%20generated%20by-Dokugen-brightgreen)](https://dokugen.samueltuoyo.com)
