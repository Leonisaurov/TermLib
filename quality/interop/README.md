# Interop lab (reserved space)

This directory is the audit space for the capabilities owned by the Interop
agent. Nothing here is tested until a verifiable implementation exists in a
published commit; there is deliberately no second SDK or engine here.

When an implementation lands, add cases for:

- C API surface (stack discipline, error handling, panic boundaries).
- Userdata: creation, metatables, equality, `__gc`, `__close`.
- Persistent references and their lifetime.
- Callbacks from native code into Lua and back.
- Resource lifecycle (files, threads, buffers) and GC of native objects.
- Shared modules (`package.cpath`, ABI compatibility, symbol visibility).
- LÖVE-Native prototypes: games must run through generated machine code, and
  the audit must prove there is no silent fallback to LuaJIT or PUC Lua
  (same method as `native/audit.lua`: ELF inspection, symbols, execve trace,
  embedded bytecode/source).

Every case will follow the lab rules: published commit, black-box observable,
minimal reproduction, explicit revision in the report.
