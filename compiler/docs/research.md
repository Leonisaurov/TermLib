# Research notes

What was studied before designing LuaNC, what was taken from each source,
and under which category. Code was not copied from any of these projects;
the implementation is original (MIT, same as TermLib).

Category legend:
**inspiration** - shapes the design without being reused;
**conceptual reference** - a model to understand or validate an approach;
**reused dependency** - actually linked or vendored (none today);
**original** - written for LuaNC;
**discarded** - considered and rejected, with the reason.

## Bun AOT (Bun 1.5)

Sources: <https://bun.com/docs/compiler/aot>,
<https://bun.com/docs/compiler>, <https://bun.com/blog/release-notes/bun-v1.5.0>,
<https://github.com/oven-sh/bun>, <https://github.com/oven-sh/WebKit>.

Findings:

- AOT means doing at build time what the JIT would do at run time:
  whole-program reachability, type information, machine code, no JIT in the
  produced executable.
- Types come from the language (TypeScript) and from inference; an
  `--explain` report lists the code that stayed on a slow path, worst
  first, with a fix for each entry.
- Where the compiler cannot prove a property it keeps a lookup/check
  instead of assuming it; hardening flags re-enable checks as a safeguard
  against compiler bugs.
- Trade-offs are explicit: longer builds, no cache between builds, untyped
  code can be slower than under the JIT, dynamic code from strings is
  interpreted unless disallowed.
- Classification: **inspiration** for the product philosophy (whole
  program, explain, explicit trade-offs, "never silently change
  semantics") and for the `--explain` UX. **Discarded** as an architecture
  to copy: JavaScript/TypeScript semantics, object shapes, its runtime and
  machine-code infrastructure do not map onto Lua. LuaNC instead uses a
  slot IR, a Lua-value runtime and a C backend first.

## LuaAOT 5.4 (hugomg/lua-aot-5.4)

Sources: <https://github.com/hugomg/lua-aot-5.4>, the COL A paper
<https://doi.org/10.1016/j.cola.2022.101151>.

Findings:

- It is a modified Lua 5.4 distribution plus `luaot`, which compiles Lua
  bytecode to C ("partial evaluation of the reference interpreter"):
  jumps become C `goto`s, each opcode becomes its C implementation, and
  the C compiler then optimizes. Output is a C module loaded by the Lua
  runtime; it reports roughly 2x over interpreted Lua on numeric
  benchmarks, below LuaJIT and Pallene.
- Classification: **conceptual reference** for the "bytecode to C with
  direct gotos" idea and for measuring against interpreted Lua. It also
  confirmed a key constraint: an AOT compiler that still relies on the
  Lua runtime for values, GC and calls only removes dispatch overhead.
- **Discarded** as a dependency or base: LuaNC must own its IR, must not
  be a repackaging of another compiler, and its strict mode must not
  contain the Lua VM. LuaNC goes further by lowering from its own AST and
  providing its own native runtime services.

## Pallene

Source: <https://github.com/pallene-lang/pallene>.

Findings:

- A statically typed sister language to Lua, compiled AOT to C modules
  loaded through `require`; the focus is predictable performance for
  numeric code with Lua interop.
- Classification: **conceptual reference** for typed specialization,
  C emission and Lua/C interop boundaries. **Discarded** as the user
  model: Pallene requires a typed dialect; LuaNC's premise is that the
  user writes conventional Lua with no required annotations. Pallene's
  strict no-AI policy also means its code could not be used even as a
  source of patches.

## LuaJIT

Source: <https://luajit.org/>.

Findings: a tracing JIT with its own fast VM; excellent reference for
performance expectations and for platform coverage without a JIT (it has
interpreter-only builds). Classification: **conceptual reference** for
performance and for what dynamic Lua workloads can cost; **discarded** as
a component because LuaNC must not ship a JIT or its VM, and its internals
are not a Lua-native codebase to embed.

## Reference Lua (PUC-Rio) 5.4

Sources: <https://www.lua.org/source/>, <https://www.lua.org/manual/>.

Findings: the authoritative semantics for numbers, metamethods, upvalues,
multiple results, errors, coroutines, patterns and the standard library.
LuaNC's lexer/parser behavior (numeral state machine, error rules, binding
powers) and runtime arithmetic follow the documented and observed behavior,
re-implemented from scratch.

Classification: **conceptual reference** and **behavioral oracle** (the
`lua5.4` binary used by differential tests). No Lua source file is copied
into LuaNC; the C runtime is original. The official interpreter remains a
development dependency for tests only - strict-mode executables do not
contain or link it.

## luastatic

Source: <https://github.com/ers35/luastatic>.

Findings: bundles the Lua interpreter and your script into one executable
(mode "bundle" in LuaNC's vocabulary). Classification: **conceptual
reference** for mode A. It is explicitly not AOT and LuaNC will not present
it as such.

## Other influences

- LLVM/WASM backends are kept as future consumers of the same IR; no LLVM
  dependency is introduced now (availability and build cost).
- The C backend was chosen first for portability, toolchain availability
  (gcc/clang, cross compilers), inspectability and integration with
  luamake's existing C toolchain handling.
