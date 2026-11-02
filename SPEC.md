# Nestly syntax and semantics

Nestly is a configuration library for Zig **0.16.0**. The root contains named
sections. Section bodies contain `name = value` assignments and `name { ... }`
children. Whitespace and `#` line comments separate tokens. Section commas are
optional (including trailing commas), accommodating the supplied examples.
Object literals `{ name = value, ... }` and arrays `[value, ...]` require commas
and allow a trailing comma. Keys and sections share one namespace; duplicates fail.

Names use ASCII letters, digits, `_`, `-`, and `:` and cannot start with a digit.
A colon belongs to the name. Values are double-quoted byte strings, booleans,
signed decimal i64 integers (optional `+` or `-`), arrays, and objects. No floats,
null, semicolons, quoted keys, or bare string values are supported. Strings cannot
contain physical CR/LF. Escapes are `\"`, `\\`, `\n`, `\r`, `\t`, and `\$`.
Unknown escapes, integer overflow, and missing delimiters fail.

Array types are recursive: `[1]` and `[2, 3]` are compatible; `[1]` and
`["x"]` are not. An empty array has its own type, compatible only with other
empty arrays. Objects share a kind regardless of their fields. Every element
at a given array level must have the same recursive type.

Strings evaluate after parsing, including forward references:

* `$name` reads a typed application-supplied internal value.
* `${a.b}` searches the containing object, then successive parents, for the first
  component `a`, then traverses `b`. Once a first component matches, that scope
  wins; an invalid remaining path does not fall back to an outer scope.
* `$(expression)` evaluates the expression below.
* `$$` and `\$` produce a literal dollar, never rescanned as interpolation.

Paths contain nonempty dot-separated names. Array indices are not paths.
Objects in arrays have their lexical containing object as parent. Direct and
indirect cycles fail. Strings substitute their contents, integers use base ten
without a leading plus, and booleans use `true`/`false`. Objects/arrays cannot be
substituted into strings. An isolated dollar or unsupported dollar form fails.

Expressions support `$name`, `${path}`, `true`, `false`, quoted strings,
parentheses, and right-associative `condition ? then : else`. Conditions must
be boolean. Both branches are evaluated and must have compatible recursive
types; consequently missing references or cycles in either branch fail. A colon
touching an internal name is part of that name: use spaces around the ternary
colon. Quoted expression strings support the same escapes/interpolation as other
strings. Expression strings inside a configuration string are written with
ordinary quotes, e.g. `choice = "$(true ? "yes" : "no")"`.

All input-dependent failures return errors and a structured first diagnostic.
Positions are one-based byte line/column coordinates in the original source.
Limits: a 128-frame structural/expression/reference nesting budget and 1 MiB per
evaluated string. Allocation failure is recoverable and categorized as resource
failure. No global mutable state or I/O is used by the library.

The version-specific authorities are the [Zig 0.16.0 reference](https://ziglang.org/documentation/0.16.0/)
