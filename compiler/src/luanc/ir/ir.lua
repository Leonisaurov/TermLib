-- LuaNC intermediate representation.
--
-- Design goals (see compiler/ARCHITECTURE.md):
--   * register/slot based, one basic-block CFG per Lua function;
--   * every instruction names its operands (dst/a/b/...), so dumps are
--     readable and optimizations can rewrite fields without opcode-specific
--     encoding knowledge;
--   * opcode metadata records may-fail, may-GC and control-flow properties,
--     which drives the verifier, --explain and later specialization;
--   * the representation does not depend on C or on any target: the C
--     backend is one consumer, and a future LLVM/WASM backend can consume
--     the same IR.
--
-- Instruction shape:
--   { op = "ADD", dst = 3, a = 1, b = 2, line = 7 }
--   { op = "JMP", target = <block object> }
-- Blocks are objects with an `id`; targets are stored by reference and
-- printed by id.

local M = {}

M.MAX_SLOTS = 1000 -- the registers live on the shared value stack, so the reference limit is not a hard one

-- fail: may raise a Lua error; gc: may allocate / trigger the GC;
-- term: ends a basic block; branch: has a jump target but falls through.
M.OPS = {
  MOVE = {},
  LOADK = {},
  LOADNIL = {},
  NEWTABLE = { gc = true },
  GETTABLE = { fail = true, gc = true },
  SETTABLE = { fail = true, gc = true },
  GETFIELD = { fail = true, gc = true },
  SETFIELD = { fail = true, gc = true },
  SETLIST = { fail = true, gc = true },
  GETUPVAL = {},
  SETUPVAL = {},
  NEWCELL = { gc = true },
  GETCELL = {},
  SETCELL = {},
  CLOSURE = { gc = true },
  ADD = { fail = true, gc = true },
  SUB = { fail = true, gc = true },
  MUL = { fail = true, gc = true },
  DIV = { fail = true, gc = true },
  IDIV = { fail = true, gc = true },
  MOD = { fail = true, gc = true },
  POW = { fail = true, gc = true },
  BAND = { fail = true, gc = true },
  BOR = { fail = true, gc = true },
  BXOR = { fail = true, gc = true },
  SHL = { fail = true, gc = true },
  SHR = { fail = true, gc = true },
  UNM = { fail = true, gc = true },
  BNOT = { fail = true, gc = true },
  NOT = {},
  LEN = { fail = true, gc = true },
  CONCAT = { fail = true, gc = true },
  EQ = { fail = true, gc = true },
  LT = { fail = true, gc = true },
  LE = { fail = true, gc = true },
  JMP = { term = true },
  JMPIF = { branch = true },
  JMPIFNOT = { branch = true },
  CALL = { fail = true, gc = true },
  TAILCALL = { fail = true, gc = true, term = true },
  RETURN = { term = true },
  VARARG = { gc = true },
  FORPREP = { fail = true, branch = true },
  FORLOOP = { branch = true },
  CLOSE = { fail = true, gc = true },
  TBC = { fail = true, gc = true },
  SCRUB = {},
  SCRUBCELL = {},
}

function M.is_terminator(op) return M.OPS[op] and M.OPS[op].term == true end
function M.is_branch(op) return M.OPS[op] and M.OPS[op].branch == true end
function M.may_fail(op) return M.OPS[op] and M.OPS[op].fail == true end
function M.may_gc(op) return M.OPS[op] and M.OPS[op].gc == true end

function M.new_function(id)
  return {
    id = id,
    params = 0,
    is_vararg = false,
    nslots = 0,
    upvalues = {},
    consts = {},
    constmap = {},
    blocks = {},
    has_cells = false,
    needs_top = false,
    slottypes = {},
    slotnames = {},  -- slot -> local name (debug.getlocal), last declaration wins
    name = nil,
  }
end

function M.new_block(id)
  return { id = id, instrs = {}, }
end

-- Iterate every instruction of a function in block order.
function M.each_instruction(fn, visit)
  for _, block in ipairs(fn.blocks) do
    for _, instr in ipairs(block.instrs) do
      visit(instr, block)
    end
  end
end

return M
