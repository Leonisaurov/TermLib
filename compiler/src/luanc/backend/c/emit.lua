-- C backend for LuaNC.
--
-- Lowers each verified IR function to a C function with direct control
-- flow (labels/gotos mirror the CFG), real C arithmetic calls into the
-- runtime, and no opcode dispatch loop.  The generated translation unit
-- includes luanc_rt.h and is linked against luanc_rt.c + luanc_lib.c.

local ir = require("luanc.ir.ir")
local types = require("luanc.analysis.types")

local M = {}
-- Version of the Native Dynamic ABI (entry points, value layout and state
-- fields a loaded module may use).  Bump it on any incompatible change.
M.DYNABI = "luanc-dynamic-4"

-- Content signature of the runtime sources this compiler emits against.
-- Every dynamic module exports it (lnc_dynruntime) and the host checks it
-- before using the module: a host and a module from different runtimes are
-- never mixed.
local runtime_sig
function M.runtime_signature()
  if not runtime_sig then
    local signature = require("luanc.backend.c.signature")
    runtime_sig = signature.runtime(M.runtime_dir, signature.SOURCES)
  end
  return runtime_sig
end

-- Location of the C runtime sources that generated executables link
-- against.  Resolved without the `debug` library so a self-hosted
-- (compiled) compiler works: LUANC_RUNTIME_DIR overrides, then layouts
-- relative to the executable - a repository checkout (tools/, tests/ and
-- benchmarks/ sit one level below src/) or an installed prefix
-- (bin/luanc with share/luanc/runtime) - and finally the current
-- directory's src/.  The first candidate that actually contains the
-- header wins, so an installation is relocatable.
local function executable_path(name)
  if name:find("/", 1, true) or name:find("\\", 1, true) then return name end
  for dir in (os.getenv("PATH") or ""):gmatch("[^:]+") do
    local cand = dir .. "/" .. name
    local f = io.open(cand, "rb")
    if f then f:close(); return cand end
  end
  return name
end

local function find_runtime_dir()
  local env = os.getenv("LUANC_RUNTIME_DIR")
  if env and env ~= "" then return env end
  local candidates = {}
  local self = arg and arg[0]
  if self then
    local dir = executable_path(self):match("^(.*)[/\\][^/\\]*$") or "."
    candidates[#candidates + 1] = dir .. "/../src/luanc/backend/c/runtime"
    candidates[#candidates + 1] = dir .. "/../share/luanc/runtime"
  end
  candidates[#candidates + 1] = "src/luanc/backend/c/runtime"
  for _, cand in ipairs(candidates) do
    local f = io.open(cand .. "/luanc_rt.h", "rb")
    if f then f:close(); return cand end
  end
  return candidates[1] or "src/luanc/backend/c/runtime"
end
M.runtime_dir = find_runtime_dir()

-- C string literal for arbitrary bytes.  Octal escapes are used for
-- anything non-printable: they are exact (three digits) and avoid the
-- greedy \x problem and trigraphs.
local function cstring(bytes)
  local out = { '"' }
  for i = 1, #bytes do
    local b = bytes:byte(i)
    if b == 34 then out[#out + 1] = '\\"'
    elseif b == 92 then out[#out + 1] = "\\\\"
    elseif b == 10 then out[#out + 1] = "\\n"
    elseif b == 13 then out[#out + 1] = "\\r"
    elseif b == 9 then out[#out + 1] = "\\t"
    elseif b >= 32 and b < 127 and b ~= 63 then out[#out + 1] = string.char(b)
    else out[#out + 1] = string.format("\\%03o", b) end
  end
  out[#out + 1] = '"'
  return table.concat(out)
end

local function c_int(text)
  if text:match("^0[xX]") then
    local digits = text:sub(3):gsub("[^%x]", "")
    if #digits > 16 then digits = digits:sub(-16) end
    digits = digits:gsub("^0+", "")
    if digits == "" then digits = "0" end
    return "(int64_t)UINT64_C(0x" .. digits:upper() .. ")"
  end
  local digits = text:gsub("^0+", "")
  if digits == "" then digits = "0" end
  return "INT64_C(" .. digits .. ")"
end

local function c_num(entry)
  local t = entry.text
  local v = entry.value
  if v == math.huge then return "(double)INFINITY" end
  if v ~= v then return "(double)NAN" end
  if v == 0 then return "0.0" end
  if t:match("^%.") then t = "0" .. t end
  if t:match("%.$") then t = t .. "0" end
  if t:match("^0[xX]") then
    if not t:find("[pP]") then t = t .. "p0" end
  elseif not t:find("[%.eE]") then
    t = t .. ".0"
  end
  return t
end

local function constexpr(c, fnid)
  if c.kind == "nil" then return "lnc_nilv()" end
  if c.kind == "bool" then return "lnc_boolv(" .. (c.value and 1 or 0) .. ")" end
  if c.kind == "int" then return "lnc_intv(" .. c_int(c.text) .. ")" end
  if c.kind == "num" then return "lnc_numv(" .. c_num(c) .. ")" end
  if c.kind == "str" then
    return string.format("lnc_newstr(S, %s, %d)", cstring(c.value), #c.value)
  end
  error("unknown constant kind " .. tostring(c.kind))
end

local function fnname(id) return "lnc_fn" .. id end

-- Source identity of a closure created at an entry point (the same fields
-- the CLOSURE instruction sets), for debug.getinfo/debug.traceback.
local function setmeta(varexpr, fid)
  local irfn = M._functions and M._functions[fid + 1]
  if not irfn then return "" end
  return string.format(
    "((lnc_closure *)(%s).u.gc)->source = %s; ((lnc_closure *)(%s).u.gc)->linedefined = %d;",
    varexpr, cstring(irfn.source or "?"), varexpr, irfn.line or 0)
end
local function kname(id) return "lnc_k" .. id end

-- Constant pools -----------------------------------------------------------
-- The machine code is shared between runtime states; the constants are not
-- (a string belongs to one state's heap).  The runtime keeps one pool set per
-- state (lnc_aot_pool), so one executable runs the same AOT program on any
-- number of independent states and frees each state's pools at close.
-- Constant pools are created on first use of each function: a state that
-- runs a few functions does not pay for every pool of the program.  The pools
-- are per state (lnc_aot_pool), so each state creates exactly the pools of the
-- functions it runs; the constants keep their identity (strings are interned
-- per state, so the same constant is the same object whenever it is created).
local function pool_init(id) return "lnc_pool" .. id end
local function emit_pool_init(w, fn, npool)
  w(string.format("static void %s(lnc_state *S) {", pool_init(fn.id)))
  w(string.format("  lnc_value *k = lnc_aot_pool(S, %d, %d, %d);", fn.id, npool, #fn.consts + 1))
  for i, c in ipairs(fn.consts) do
    w(string.format("  k[%d] = %s;", i, constexpr(c, fn.id)))
  end
  w("}")
end

local function sig(fn)
  return string.format(
    "static int %s(lnc_state *S, lnc_closure *cl, lnc_value *args, int nargs, lnc_value *out, int outcap)",
    fnname(fn.id))
end

local ARITH_RT = {
  ADD = "lnc_add", SUB = "lnc_sub", MUL = "lnc_mul", DIV = "lnc_div",
  IDIV = "lnc_idiv", MOD = "lnc_mod", POW = "lnc_pow", BAND = "lnc_band",
  BOR = "lnc_bor", BXOR = "lnc_bxor", SHL = "lnc_shl", SHR = "lnc_shr",
  UNM = "lnc_unm", BNOT = "lnc_bnot", LEN = "lnc_len",
}

local function emit_function(fn, out, opts)
  local w = function(s) out[#out + 1] = s end
  -- Type-proven specializations are optimizations: -O0 emits the generic
  -- checked path for every operation.
  local specialize = (opts.optimize or 1) >= 1
  -- Register windows live on the runtime's shared value stack, so
  -- all-results calls can expand beyond the static frame size.  The
  -- trailing margin is therefore zero: nslots is the static bound, the
  -- stack is the dynamic one.
  local framesize = fn.nslots
  w(sig(fn) .. " {")
  if fn.is_vararg then
    w(string.format("  int extra_ = nargs - %d; if (extra_ < 0) extra_ = 0;", fn.params))
    w(string.format("  int fsize_ = %d + extra_;", framesize))
    w("  lnc_value *r = lnc_stack_alloc(S, fsize_);")
  else
    w(string.format("  lnc_value *r = lnc_stack_alloc(S, %d);", framesize))
  end
  if fn.has_cells then
    -- Cells are indexed by local slot only: the static size is exact
    -- even for vararg functions (no VLA in generated code).
    w(string.format("  lnc_upval *cells[%d];", framesize > 0 and framesize or 1))
  end
  w("  lnc_frame fr;")
  if fn.needs_top then w("  int top = 0;") end
  w("  (void)cl; (void)args; (void)nargs; (void)out; (void)outcap;")
  if fn.needs_top then w("  (void)top;") end
  if fn.is_vararg then
    w("  lnc_initregs(r, fsize_);")
  else
    w(string.format("  lnc_initregs(r, %d);", framesize))
  end
  w(string.format("  lnc_setparams(r, %d, args, nargs);", fn.params))
  if fn.has_cells then w("  memset(cells, 0, sizeof(cells));") end
  if fn.has_cells then
    local ncell = framesize > 0 and framesize or 1
    if fn.is_vararg then
      w(string.format("  lnc_pushframe(S, &fr, r, fsize_, cells, %d);", ncell))
    else
      w(string.format("  lnc_pushframe(S, &fr, r, %d, cells, %d);", framesize, ncell))
    end
  else
    if fn.is_vararg then
      w("  lnc_pushframe(S, &fr, r, fsize_, NULL, 0);")
    else
      w(string.format("  lnc_pushframe(S, &fr, r, %d, NULL, 0);", framesize))
    end
  end
  -- Identity of the running function for debug.getinfo/debug.traceback.
  w("  fr.cl = cl;")
  -- The pool of this function for this state: machine code is shared, the
  -- constants are not.  Native Dynamic keeps process-wide static pools (the
  -- module is bound to its host state by design).
  local k = opts.dynamic and kname(fn.id) or "K"
  if not opts.dynamic and #fn.consts > 0 then
    w(string.format("  if (!S->aot_pools || !S->aot_pools[%d]) %s(S);", fn.id, pool_init(fn.id)))
    w(string.format("  lnc_value *K = S->aot_pools[%d];", fn.id))
  end
  if fn.env_slot then w(string.format("  r[%d] = lnc_tablev(S->globals);", fn.env_slot)) end

  -- Every may-fail instruction records its position: a called function (or
  -- a metamethod) overwrites S->where, so the value from the last instruction
  -- of this function cannot be assumed to survive.  Deduplicating by line
  -- here made an error inside a later call report the line of the last
  -- failing instruction of an earlier callee.
  local function setwhere(instr)
    if instr.line then
      w(string.format("  S->where = %s;", cstring(fn.source:gsub("^@", "") .. ":" .. instr.line)))
    end
  end

  for _, block in ipairs(fn.blocks) do
    w(string.format("L%d: ;", block.id))
    for _, instr in ipairs(block.instrs) do
      local op = instr.op
      if ir.may_fail(op) then setwhere(instr) end
      if op == "MOVE" then
        w(string.format("  r[%d] = r[%d];", instr.dst, instr.src))
      elseif op == "LOADK" then
        w(string.format("  r[%d] = %s[%d];", instr.dst, k, instr.k))
      elseif op == "LOADNIL" then
        w(string.format("  r[%d] = lnc_nilv();", instr.dst))
      elseif op == "NEWTABLE" then
        w(string.format("  r[%d] = lnc_newtable(S);", instr.dst))
      elseif op == "GETTABLE" then
        w(string.format("  r[%d] = lnc_gettable(S, r[%d], r[%d]);", instr.dst, instr.obj, instr.key))
      elseif op == "SETTABLE" then
        w(string.format("  lnc_settable(S, r[%d], r[%d], r[%d]);", instr.table, instr.key, instr.value))
      elseif op == "GETFIELD" then
        w(string.format("  r[%d] = lnc_getfield(S, r[%d], %s[%d]);", instr.dst, instr.obj, k, instr.k))
      elseif op == "SETFIELD" then
        w(string.format("  lnc_setfield(S, r[%d], %s[%d], r[%d]);", instr.obj, k, instr.k, instr.src))
      elseif op == "GETUPVAL" then
        w(string.format("  r[%d] = cl->upvals[%d]->v;", instr.dst, instr.index - 1))
      elseif op == "SETUPVAL" then
        w(string.format("  cl->upvals[%d]->v = r[%d];", instr.index - 1, instr.src))
      elseif op == "NEWCELL" then
        local src = instr.src and string.format("r[%d]", instr.src) or "lnc_nilv()"
        w(string.format("  cells[%d] = lnc_newupval(S, %s);", instr.dst, src))
      elseif op == "GETCELL" then
        w(string.format("  r[%d] = cells[%d]->v;", instr.dst, instr.cell))
      elseif op == "SETCELL" then
        w(string.format("  cells[%d]->v = r[%d];", instr.cell, instr.src))
      elseif op == "CLOSURE" then
        local target = M._functions[instr.fid + 1]
        local nup = target and #target.upvalues or 0
        w(string.format("  { lnc_closure *nc = (lnc_closure *)lnc_newclosure(S, %s, %d).u.gc;",
          fnname(instr.fid), nup))
        for i, uv in ipairs(target.upvalues) do
          if uv.from_local ~= nil then
            w(string.format("    nc->upvals[%d] = cells[%d];", i - 1, uv.from_local))
          else
            w(string.format("    nc->upvals[%d] = cl->upvals[%d];", i - 1, uv.from_upvalue - 1))
          end
        end
        w(string.format("    nc->source = %s; nc->linedefined = %d;",
          cstring(target.source or "?"), target.line or 0))
        w(string.format("    nc->nparams = %d; nc->isvararg = %d;",
          target.params or 0, target.is_vararg and 1 or 0))
        if nup > 0 then w(string.format("    nc->upnames = lnc_upn%d;", instr.fid)) end
        w(string.format("    r[%d] = lnc_closurev(nc); }", instr.dst))
      elseif ARITH_RT[op] then
        local spec = specialize and types.classify(instr) or nil
        if spec == "int-arithmetic" and (op == "ADD" or op == "SUB" or op == "MUL") then
          local sym = op == "ADD" and "+" or op == "SUB" and "-" or "*"
          w(string.format("  r[%d] = lnc_intv((int64_t)((uint64_t)r[%d].u.i %s (uint64_t)r[%d].u.i));",
            instr.dst, instr.a, sym, instr.b))
        elseif spec == "int-arithmetic" and (op == "BAND" or op == "BOR" or op == "BXOR") then
          local sym = op == "BAND" and "&" or op == "BOR" and "|" or "^"
          w(string.format("  r[%d] = lnc_intv((int64_t)((uint64_t)r[%d].u.i %s (uint64_t)r[%d].u.i));",
            instr.dst, instr.a, sym, instr.b))
        elseif spec == "int-arithmetic" and op == "UNM" then
          w(string.format("  r[%d] = lnc_intv((int64_t)(0 - (uint64_t)r[%d].u.i));", instr.dst, instr.a))
        elseif op == "UNM" or op == "BNOT" or op == "LEN" then
          w(string.format("  r[%d] = %s(S, r[%d]);", instr.dst, ARITH_RT[op], instr.a))
        else
          w(string.format("  r[%d] = %s(S, r[%d], r[%d]);", instr.dst, ARITH_RT[op], instr.a, instr.b))
        end
      elseif op == "NOT" then
        w(string.format("  r[%d] = lnc_boolv(!lnc_truthy(r[%d]));", instr.dst, instr.a))
      elseif op == "EQ" then
        if specialize and types.classify(instr) == "int-comparison" then
          w(string.format("  r[%d] = lnc_boolv(r[%d].u.i == r[%d].u.i);", instr.dst, instr.a, instr.b))
        else
          w(string.format("  r[%d] = lnc_boolv(lnc_equal(S, r[%d], r[%d]));", instr.dst, instr.a, instr.b))
        end
      elseif op == "LT" then
        if specialize and types.classify(instr) == "int-comparison" then
          w(string.format("  r[%d] = lnc_boolv(r[%d].u.i < r[%d].u.i);", instr.dst, instr.a, instr.b))
        else
          w(string.format("  r[%d] = lnc_boolv(lnc_lt(S, r[%d], r[%d]));", instr.dst, instr.a, instr.b))
        end
      elseif op == "LE" then
        if specialize and types.classify(instr) == "int-comparison" then
          w(string.format("  r[%d] = lnc_boolv(r[%d].u.i <= r[%d].u.i);", instr.dst, instr.a, instr.b))
        else
          w(string.format("  r[%d] = lnc_boolv(lnc_le(S, r[%d], r[%d]));", instr.dst, instr.a, instr.b))
        end
      elseif op == "CONCAT" then
        w(string.format("  r[%d] = lnc_concat(S, r[%d], r[%d]);", instr.dst, instr.a, instr.b))
      elseif op == "JMP" then
        if instr.close_to then
          setwhere(instr)
          w(string.format("  lnc_close_to(S, &fr, %d);", instr.close_to))
        end
        w(string.format("  goto L%d;", instr.target.id))
      elseif op == "JMPIF" then
        w(string.format("  if (lnc_truthy(r[%d])) goto L%d;", instr.cond, instr.target.id))
      elseif op == "JMPIFNOT" then
        w(string.format("  if (!lnc_truthy(r[%d])) goto L%d;", instr.cond, instr.target.id))
      elseif op == "CALL" then
        local nargs = instr.nargs >= 0 and tostring(instr.nargs)
          or string.format("top - %d - 1", instr.base)
        w(string.format("  { int n_ = lnc_call(S, &r[%d], %s, %d); (void)n_;", instr.base, nargs, instr.nres))
        if instr.nres == -1 then w(string.format("    top = %d + n_;", instr.base)) end
        w("  }")
      elseif op == "TAILCALL" then
        local nargs = instr.nargs >= 0 and tostring(instr.nargs)
          or string.format("top - %d - 1", instr.base)
        w(string.format("  lnc_tailcall(S, &r[%d], %s);", instr.base, nargs))
        w("  lnc_popframe(S, &fr);")
        w("  return -1;")
      elseif op == "RETURN" then
        local count = instr.n >= 0 and tostring(instr.n) or string.format("top - %d", instr.base)
        -- Pop before copying: with all-results returns the destination
        -- window can extend over this frame's own register area.
        w("  lnc_popframe(S, &fr);")
        w(string.format("  return lnc_return(out, outcap, &r[%d], %s);", instr.base, count))
      elseif op == "VARARG" then
        w(string.format("  { int n_ = lnc_vararg(S, args, nargs, %d, &r[%d], %d, (fsize_ - %d)); (void)n_;",
          fn.params, instr.dst, instr.n, instr.dst))
        if instr.n == -1 then w(string.format("    top = %d + n_;", instr.dst)) end
        w("  }")
      elseif op == "FORPREP" then
        w(string.format("  if (!lnc_forprep(S, &r[%d])) goto L%d;", instr.base, instr.target.id))
      elseif op == "FORLOOP" then
        w(string.format("  if (lnc_fornext(S, &r[%d])) goto L%d;", instr.base, instr.target.id))
      elseif op == "SETLIST" then
        local count = instr.count >= 0 and tostring(instr.count) or string.format("top - %d", instr.base)
        w(string.format("  lnc_setlist(S, r[%d], %d, &r[%d], %s);", instr.table, instr.start, instr.base, count))
      elseif op == "TBC" then
        w(string.format("  lnc_tbc_register(S, &fr, %d, %d);", instr.slot, instr.iscell and 1 or 0))
      elseif op == "CLOSE" then
        w(string.format("  lnc_close_to(S, &fr, %d);", instr.level))
      elseif op == "SCRUB" then
        if instr.count == 1 then
          w(string.format("  r[%d] = lnc_nilv();", instr.base))
        else
          w(string.format("  { int i_; for (i_ = 0; i_ < %d; i_++) r[%d + i_] = lnc_nilv(); }",
            instr.count, instr.base))
        end
      elseif op == "SCRUBCELL" then
        -- The local left its scope: its cell must stop being a GC root from
        -- this frame (closures that still capture it keep their reference).
        w(string.format("  cells[%d] = NULL;", instr.slot))
      else
        error("C backend: unhandled IR opcode " .. tostring(op))
      end
    end
    if block.next and block.next.id ~= block.id + 1 then
      w(string.format("  goto L%d;", block.next.id))
    end
  end
  w("  lnc_popframe(S, &fr);")
  w("  return 0;")
  w("}")
end

-- Upvalue names, for debug.getupvalue: one static array per function that
-- has upvalues, emitted before any definition that may create it.  In a
-- multi-unit build a closure can target a function of another unit; the
-- array is static, so the referencing unit emits its own copy.
local function emit_upnames(w, fns)
  local ids, seen = {}, {}
  for _, fn in ipairs(fns) do
    if fn.upvalues and #fn.upvalues > 0 then seen[fn.id] = true end
    for _, block in ipairs(fn.blocks or {}) do
      for _, instr in ipairs(block.instrs) do
        if instr.op == "CLOSURE" and instr.fid then
          local target = M._functions[instr.fid + 1]
          if target and target.upvalues and #target.upvalues > 0 then
            seen[instr.fid] = true
          end
        end
      end
    end
  end
  for id in pairs(seen) do ids[#ids + 1] = id end
  table.sort(ids)
  for _, id in ipairs(ids) do
    local names = {}
    for i, uv in ipairs(M._functions[id + 1].upvalues) do names[i] = cstring(uv.name or "") end
    w(string.format("static const char *const lnc_upn%d[] = { %s };",
      id, table.concat(names, ", ")))
  end
  w("")
end

function M.emit(lowered, opts)
  opts = opts or {}
  M._functions = lowered.functions
  local out = {}
  local w = function(s) out[#out + 1] = s end
  w("/* Generated by LuaNC (Lua Native Compiler). Do not edit. */")
  w("/* source: " .. tostring(lowered.source) .. " */")
  w('#include "luanc_rt.h"')
  w("#include <string.h>")
  w("#include <stdio.h>")
  w("#include <stdlib.h>")
  w("#include <math.h>")
  if opts.interop then w('#include "luanc/lnc_host.h"') end
  w("")
  for _, fn in ipairs(lowered.functions) do w(sig(fn) .. ";") end
  w("")
  emit_upnames(w, lowered.functions)
  w("")
  if opts.dynamic then
    -- Native Dynamic pools are process-wide statics bound to the host state:
    -- they are initialized once, eagerly (documented limitation).
    w("static void lnc_init_constants(lnc_state *S) {")
    for _, fn in ipairs(lowered.functions) do
      if #fn.consts > 0 then
        w(string.format("  lnc_value *k%d = lnc_aot_pool(S, %d, %d, %d);",
          fn.id, fn.id, #lowered.functions, #fn.consts + 1))
        for i, c in ipairs(fn.consts) do
          w(string.format("  k%d[%d] = %s;", fn.id, i, constexpr(c, fn.id)))
        end
      end
    end
    w("}")
    w("")
  else
    for _, fn in ipairs(lowered.functions) do
      if #fn.consts > 0 then emit_pool_init(w, fn, #lowered.functions) end
    end
    w("")
  end
  for _, fn in ipairs(lowered.functions) do
    emit_function(fn, out, opts)
    w("")
  end
  w("int main(int argc, char **argv) {")
  w("  lnc_state *S = lnc_newstate();")
  w("  int code;")
  w("  lnc_openlibs(S);")
  if opts.interop then w("  lnc_interop_open(S);") end
  w("  lnc_setargs(S, argc, argv);")
  if opts.dynamic then w("  lnc_init_constants(S);") end
  for _, mod in ipairs(lowered.modules or {}) do
    w(string.format("  { lnc_value m_ = lnc_newclosure(S, %s, 0);", fnname(mod.fnid)))
    w("    " .. setmeta("m_", mod.fnid))
    w(string.format("    lnc_register_module(S, %s, m_); }", cstring(mod.name)))
  end
  w("  {")
  w("    lnc_value base[2];")
  w(string.format("    base[0] = lnc_newclosure(S, %s, 0);", fnname(lowered.functions[1].id)))
  w("    " .. setmeta("base[0]", lowered.functions[1].id))
  w("    lnc_callmain(S, base, 0, 0);")
  w("  }")
  w("  fflush(stdout);")
  w("  code = S->exit_code;")
  w("  lnc_closestate(S);")
  w("  return code;")
  w("}")
  return table.concat(out, "\n") .. "\n"
end

-- Separate compilation: one translation unit per module -----------------
--
-- The driver records `lowered.units` in module order (the entry module
-- first, `name = nil`).  Each unit exports
--
--   void      lnc_unit_<i>_init(lnc_state *S);  -- constant pools as roots
--   lnc_value lnc_unit_<i>_open(lnc_state *S);  -- module loader closure
--
-- and the entry unit also defines main(), which initializes every unit and
-- registers every module before running the main chunk.  A unit depends on
-- nothing but the runtime ABI, so it can be compiled and cached alone.

local function unit_init(i) return "lnc_unit_" .. i .. "_init" end
local function unit_open(i) return "lnc_unit_" .. i .. "_open" end

local function emit_unit(lowered, fns, index, units, opts)
  local out = {}
  local w = function(s) out[#out + 1] = s end
  -- CLOSURE emission resolves the target function's upvalue layout by id.
  M._functions = lowered.functions
  w("/* source: " .. tostring(lowered.source) .. " (unit " .. index .. ") */")
  w('#include "luanc_rt.h"')
  w("#include <string.h>")
  w("#include <stdio.h>")
  w("#include <stdlib.h>")
  w("#include <math.h>")
  if opts.interop then w('#include "luanc/lnc_host.h"') end
  w("")
  for _, fn in ipairs(fns) do w(sig(fn) .. ";") end
  w("")
  emit_upnames(w, fns)
  local has_pools = false
  for _, fn in ipairs(fns) do
    if #fn.consts > 0 then has_pools = true end
  end
  local any_pools = false
  for _, fn in ipairs(lowered.functions) do
    if #fn.consts > 0 then any_pools = true end
  end
  local dynamic = opts.dynamic
  if dynamic then
    -- Native Dynamic: the module is bound to its host state, so the pools
    -- stay process-wide static arrays (documented limitation).
    for _, fn in ipairs(fns) do
      if #fn.consts > 0 then
        w(string.format("static lnc_value %s[%d];", kname(fn.id), #fn.consts + 1))
      end
    end
  end
  w("")
  if dynamic then
    w(string.format("void %s(lnc_state *S) {", unit_init(index)))
    for _, fn in ipairs(fns) do
      if #fn.consts > 0 then
        w(string.format("  lnc_addroot(S, %s, %d);", kname(fn.id), #fn.consts + 1))
        for i, c in ipairs(fn.consts) do
          w(string.format("  %s[%d] = %s;", kname(fn.id), i, constexpr(c, fn.id)))
        end
      end
    end
    w("}")
  else
    for _, fn in ipairs(fns) do
      if #fn.consts > 0 then emit_pool_init(w, fn, #lowered.functions) end
    end
    -- Empty, but kept: hosts and tests may call the unit init by name.
    w(string.format("void %s(lnc_state *S) { (void)S; }", unit_init(index)))
  end
  w("")
  if index == 0 then
    for j = 1, #units do
      w(string.format("void %s(lnc_state *S);", unit_init(j - 1)))
      if j > 1 then w(string.format("lnc_value %s(lnc_state *S);", unit_open(j - 1))) end
    end
    w("")
  end
  for _, fn in ipairs(fns) do
    emit_function(fn, out, opts)
    w("")
  end
  if index > 0 then
    w(string.format("lnc_value %s(lnc_state *S) {", unit_open(index)))
    -- `units` is 1-based like every Lua array; `index` is the C-side 0-based
    -- unit number.
    w(string.format("  lnc_value m_ = lnc_newclosure(S, %s, 0);", fnname(units[index + 1].fnid)))
    w("  " .. setmeta("m_", units[index + 1].fnid))
    w("  return m_;")
    w("}")
    w("")
  elseif opts.dynamic then
    -- Native Dynamic module entry (G4.3): the host executable exports the
    -- runtime symbols, so this shared object only builds closures on the
    -- host state - one heap, one GC, one globals table.  The entry convention
    -- is the loader's: the compiled chunk is `function(_ENV) return
    -- function(...) <chunk> end end`, so calling it with the environment
    -- returns the loaded chunk.
    w('const char *lnc_dynabi(void) { return "' .. M.DYNABI .. '"; }')
    w('const char *lnc_dynruntime(void) { return "' .. M.runtime_signature() .. '"; }')
    w("")
    w("void lnc_dyninit(lnc_state *S) {")
    w("  " .. unit_init(0) .. "(S);")
    w("}")
    w("")
    w("int lnc_dynopen(lnc_state *S, lnc_value env, lnc_value *out) {")
    w("  lnc_value base[2];")
    w(string.format("  base[0] = lnc_newclosure(S, %s, 0);", fnname(units[1].fnid)))
    w("  " .. setmeta("base[0]", units[1].fnid))
    w("  base[1] = env;")
    w("  lnc_call(S, base, 1, 1);")
    w("  *out = base[0];")
    w("  return base[0].tag == LNC_TFUNC ? 0 : 1;")
    w("}")
    w("")
  else
    -- The program as a function of the state: a host (or a test) can run the
    -- same AOT code on several independent states, in any order.
    w("int lnc_aot_run(lnc_state *S) {")
    for j = 2, #units do
      w(string.format("  lnc_register_module(S, %s, %s(S));",
        cstring(units[j].name), unit_open(j - 1)))
    end
    w("  {")
    w("    lnc_value base[2];")
    w(string.format("    base[0] = lnc_newclosure(S, %s, 0);", fnname(lowered.functions[1].id)))
    w("    " .. setmeta("base[0]", lowered.functions[1].id))
    w("    lnc_callmain(S, base, 0, 0);")
    w("  }")
    w("  return S->exit_code;")
    w("}")
    w("")
    if not opts.embed then
      w("int main(int argc, char **argv) {")
      w("  lnc_state *S = lnc_newstate();")
      w("  int code;")
      w("  lnc_openlibs(S);")
      if opts.interop then w("  lnc_interop_open(S);") end
      w("  lnc_setargs(S, argc, argv);")
      w("  code = lnc_aot_run(S);")
      w("  fflush(stdout);")
      w("  lnc_closestate(S);")
      w("  return code;")
      w("}")
    end
  end
  return table.concat(out, "\n") .. "\n"
end

-- Returns { { name = <module name or nil>, code = <C text> }, ... }.
function M.units(lowered, opts)
  local units = lowered.units
  if (not units or #units <= 1) and not (opts and opts.dynamic) then
    return { { name = nil, code = M.emit(lowered, opts) } }
  end
  units = units or { { name = nil, fnid = 0, count = #lowered.functions } }
  local out = {}
  for index, u in ipairs(units) do
    local fns = {}
    for _, fn in ipairs(lowered.functions) do
      if fn.id >= u.fnid and fn.id < u.fnid + u.count then fns[#fns + 1] = fn end
    end
    out[index] = { name = u.name, code = emit_unit(lowered, fns, index - 1, units, opts) }
  end
  return out
end

return M
