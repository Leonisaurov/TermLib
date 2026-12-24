-- Recursive-descent parser for the Lua 5.4 grammar.
--
-- Produces the plain-table AST documented in frontend/ast.lua.  It is a
-- single-error parser: the first syntax error raises a structured
-- diagnostic with file, line and column.  Error recovery is intentionally
-- left to later milestones (see docs/limitations.md).

local lexer = require("luanc.frontend.lexer")
local diagnostics = require("luanc.frontend.diagnostics")

local M = {}

local Parser = {}
Parser.__index = Parser

local BLOCK_FOLLOW = {
  ["else"] = true, ["elseif"] = true, ["end"] = true, ["until"] = true, eof = true,
}

-- Binding powers from the reference parser (lparser.c).  A larger `left`
-- binds tighter; `right` smaller than `left` makes the operator
-- right-associative.
local BINARY_PRIORITY = {
  ["or"] = { 1, 1 }, ["and"] = { 2, 2 },
  ["<"] = { 3, 3 }, [">"] = { 3, 3 }, ["<="] = { 3, 3 }, [">="] = { 3, 3 },
  ["~="] = { 3, 3 }, ["=="] = { 3, 3 },
  ["|"] = { 4, 4 }, ["~"] = { 5, 5 }, ["&"] = { 6, 6 },
  ["<<"] = { 7, 7 }, [">>"] = { 7, 7 },
  [".."] = { 9, 8 },
  ["+"] = { 10, 10 }, ["-"] = { 10, 10 },
  ["*"] = { 11, 11 }, ["/"] = { 11, 11 }, ["//"] = { 11, 11 }, ["%"] = { 11, 11 },
  ["^"] = { 14, 13 },
}
local UNARY_PRIORITY = 12
local MAX_DEPTH = 200 -- LUAI_MAXCCALLS equivalent for the recursive parser

local function node(kind, tok, fields)
  fields = fields or {}
  fields.kind = kind
  if tok then
    fields.line = tok.line
    fields.col = tok.col
  end
  return fields
end

-- The reference's token rendering (luaX_token2str):
--   * fixed tokens (keywords and symbols) are quoted: 'end', '(';
--   * names, numerals and strings keep their raw source text in quotes;
--   * <eof> and <name> are symbolic and unquoted;
--   * a non-printable byte is shown as '<\N>'.
local function token_error_text(text)
  return "'" .. text .. "'"
end

local function symbol_text(tag)
  return lexer.symbol_error_text(tag)
end

local function display(tok)
  if tok.tag == "eof" then return "<eof>" end
  if tok.tag == "name" then return token_error_text(tok.value) end
  if lexer.KEYWORDS[tok.tag] then return token_error_text(tok.tag) end
  if tok.tag == "number" then return token_error_text(tok.value.text) end
  if tok.tag == "string" then
    -- The raw text includes the delimiters, like the reference buffer.
    return token_error_text(tok.raw or tok.value)
  end
  return symbol_text(tok.tag)
end

-- The token name used by "X expected" messages (luaX_token2str without the
-- literal-text case): '<name>', '<eof>', 'end', '}'.
local function token_label(tag)
  if tag == "eof" then return "<eof>" end
  if tag == "name" then return "<name>" end
  if lexer.KEYWORDS[tag] then return token_error_text(tag) end
  return symbol_text(tag)
end

function M.new(tokens, chunkname)
  return setmetatable({
    tokens = tokens, i = 1, chunkname = chunkname or "=(source)", depth = 0,
    func_lines = {},
  }, Parser)
end

function Parser:peek(off)
  local tokens = self.tokens
  local i = self.i
  if off then return tokens[i + off] end
  return tokens[i]
end

function Parser:advance()
  local i = self.i
  local tok = self.tokens[i]
  self.i = i + 1
  return tok
end

function Parser:check(tag)
  return self.tokens[self.i].tag == tag
end

function Parser:accept(tag)
  local i = self.i
  local tok = self.tokens[i]
  if tok and tok.tag == tag then
    self.i = i + 1
    return tok
  end
  return nil
end

function Parser:error_near(tok, msg)
  diagnostics.raise("syntax", self.chunkname, tok.line, tok.col,
    msg .. " near " .. display(tok))
end

function Parser:expect(tag, extra)
  local i = self.i
  local tok = self.tokens[i]
  if tok.tag ~= tag then
    self:error_near(tok, token_label(tag) .. " expected" .. (extra or ""))
  end
  self.i = i + 1
  return tok
end

-- check_match of the reference: the "(to close X at line N)" complement is
-- only added when the opening token is on another line.
function Parser:expect_close(tag, open_tag, line)
  local tok = self:peek()
  if tok.tag == tag then return self:advance() end
  if line == tok.line then
    self:error_near(tok, token_label(tag) .. " expected")
  end
  self:error_near(tok, token_label(tag) .. " expected (to close " ..
    token_label(open_tag) .. " at line " .. tostring(line) .. ")")
end

function Parser:enter()
  self.depth = self.depth + 1
  if self.depth > MAX_DEPTH then
    self:error_near(self:peek(), "chunk has too many syntax levels")
  end
end

function Parser:leave()
  self.depth = self.depth - 1
end

-- chunk ::= block
function Parser:chunk()
  local block = self:block()
  if not self:check("eof") then
    self:expect("eof")
  end
  return node("Chunk", self.tokens[1], { block = block, source = self.chunkname })
end

-- block ::= {stat} [retstat]
function Parser:block()
  local depth = self.depth + 1
  self.depth = depth
  if depth > MAX_DEPTH then
    self:error_near(self.tokens[self.i], "chunk has too many syntax levels")
  end
  local stats = {}
  local tokens = self.tokens
  while not BLOCK_FOLLOW[tokens[self.i].tag] do
    local tag = tokens[self.i].tag
    if tag == ";" then
      self.i = self.i + 1
    elseif tag == "return" then
      stats[#stats + 1] = self:retstat()
      break
    else
      stats[#stats + 1] = self:statement()
    end
  end
  self.depth = depth - 1
  return node("Block", tokens[self.i], { stats = stats })
end

function Parser:retstat()
  local start = self:expect("return")
  local exprs = {}
  if not BLOCK_FOLLOW[self:peek().tag] and not self:check(";") then
    exprs = self:explist()
  end
  self:accept(";")
  return node("Return", start, { exprs = exprs })
end

function Parser:statement()
  local tok = self:peek()
  local tag = tok.tag
  if tag == "if" then return self:ifstat()
  elseif tag == "while" then return self:whilestat()
  elseif tag == "do" then
    local start = self:advance()
    local b = self:block()
    self:expect_close("end", "do", start.line)
    return node("Do", start, { block = b })
  elseif tag == "for" then return self:forstat()
  elseif tag == "repeat" then return self:repeatstat()
  elseif tag == "function" then return self:funcstat()
  elseif tag == "local" then return self:localstat()
  elseif tag == "::" then return self:labelstat()
  elseif tag == "break" then
    local start = self:advance()
    return node("Break", start, {})
  elseif tag == "goto" then
    local start = self:advance()
    local name = self:expect("name")
    return node("Goto", start, { name = name.value })
  end
  return self:exprstat()
end

function Parser:ifstat()
  local start = self:expect("if")
  local clauses = {}
  local cond = self:exp()
  self:expect("then")
  clauses[#clauses + 1] = { kind = "IfClause", cond = cond, block = self:block() }
  while self:check("elseif") do
    self:advance()
    local c = self:exp()
    self:expect("then")
    clauses[#clauses + 1] = { kind = "IfClause", cond = c, block = self:block() }
  end
  local elseblock
  if self:check("else") then
    self:advance()
    elseblock = self:block()
  end
  self:expect_close("end", "if", start.line)
  return node("If", start, { clauses = clauses, elseblock = elseblock })
end

function Parser:whilestat()
  local start = self:expect("while")
  local cond = self:exp()
  self:expect("do")
  local b = self:block()
  self:expect_close("end", "while", start.line)
  return node("While", start, { cond = cond, block = b })
end

function Parser:repeatstat()
  local start = self:expect("repeat")
  local b = self:block()
  self:expect_close("until", "repeat", start.line)
  local cond = self:exp()
  return node("Repeat", start, { block = b, cond = cond })
end

function Parser:forstat()
  local start = self:expect("for")
  local name = self:expect("name").value
  if self:check("=") then
    self:advance()
    local e1 = self:exp()
    self:expect(",")
    local e2 = self:exp()
    local e3
    if self:accept(",") then e3 = self:exp() end
    self:expect("do")
    local b = self:block()
    self:expect_close("end", "for", start.line)
    return node("NumericFor", start, { name = name, exprs = { e1, e2, e3 }, block = b })
  elseif not (self:check(",") or self:check("in")) then
    self:error_near(self:peek(), "'=' or 'in' expected")
  end
  local names = { name }
  while self:accept(",") do
    names[#names + 1] = self:expect("name").value
  end
  self:expect("in")
  local exprs = self:explist()
  self:expect("do")
  local b = self:block()
  self:expect_close("end", "for", start.line)
  return node("GenericFor", start, { names = names, exprs = exprs, block = b })
end

function Parser:funcname()
  local start = self:peek()
  local target = node("Name", start, { name = self:expect("name").value })
  while self:check(".") do
    local dot = self:advance()
    local name = self:expect("name")
    target = node("Index", dot, { obj = target, key = node("String", name, { value = name.value }) })
  end
  local is_method = false
  if self:check(":") then
    local colon = self:advance()
    local name = self:expect("name")
    target = node("Index", colon, { obj = target, key = node("String", name, { value = name.value }) })
    is_method = true
  end
  return target, is_method, start
end

function Parser:funcstat()
  local start = self:expect("function")
  local target, is_method = self:funcname()
  local func = self:funcbody(start)
  if is_method then
    table.insert(func.params, 1, "self")
  end
  return node("FunctionStat", start, { target = target, is_method = is_method, func = func })
end

function Parser:localstat()
  local start = self:expect("local")
  if self:check("function") then
    self:advance()
    local name = self:expect("name").value
    local func = self:funcbody(start)
    return node("LocalFunction", start, { name = name, func = func })
  end
  local names = {}
  repeat
    local nt = self:expect("name")
    local attrib
    if self:accept("<") then
      local at = self:expect("name")
      attrib = at.value
      if attrib ~= "const" and attrib ~= "close" then
        self:error_near(at, "unknown attribute '" .. attrib .. "'")
      end
      self:expect(">")
    end
    names[#names + 1] = { name = nt.value, attrib = attrib, line = nt.line, col = nt.col }
    if #names > 200 then
      local frown = self.func_lines[#self.func_lines]
      self:error_near(self:peek(), "too many local variables (limit is 200)" ..
        (frown and (" in function at line " .. tostring(frown)) or ""))
    end
  until not self:accept(",")
  local exprs = {}
  if self:accept("=") then
    exprs = self:explist()
  end
  return node("Local", start, { names = names, exprs = exprs })
end

function Parser:labelstat()
  local start = self:expect("::")
  local name = self:expect("name").value
  self:expect("::")
  return node("Label", start, { name = name })
end

function Parser:exprstat()
  local start = self:peek()
  local e = self:suffixedexp()
  if self:check("=") or self:check(",") then
    local targets = { self:checkvar(e) }
    while self:accept(",") do
      targets[#targets + 1] = self:checkvar(self:suffixedexp())
      -- The reference's recursive assignment parser exhausts its C-call
      -- budget near 200 targets; keep the same bounded-language contract
      -- with an explicit diagnostic instead of a stack overflow.
      if #targets > 197 then
        self:error_near(self:peek(), "chunk has too many syntax levels")
      end
    end
    self:expect("=")
    local exprs = self:explist()
    return node("Assign", start, { targets = targets, exprs = exprs })
  elseif e.kind == "Call" then
    return node("CallStat", start, { call = e })
  end
  self:error_near(self:peek(), "syntax error")
end

function Parser:checkvar(e)
  if e.kind == "Name" or e.kind == "Index" then return e end
  self:error_near(self:peek(), "cannot assign to this expression")
end

function Parser:explist()
  local list = { self:exp() }
  while self:accept(",") do
    list[#list + 1] = self:exp()
  end
  return list
end

-- exp ::= subexpr(0)
function Parser:exp()
  return self:subexpr(0)
end

function Parser:subexpr(limit)
  local depth = self.depth + 1
  self.depth = depth
  local tokens = self.tokens
  local i = self.i
  local tok = tokens[i]
  if depth > MAX_DEPTH then
    self:error_near(tok, "chunk has too many syntax levels")
  end
  local e
  local tag = tok.tag
  if tag == "not" or tag == "-" or tag == "#" or tag == "~" then
    self.i = i + 1
    e = node("UnOp", tok, { op = tag, expr = self:subexpr(UNARY_PRIORITY) })
    i = self.i
  else
    e = self:simpleexp()
    i = self.i
  end
  while true do
    local op = tokens[i]
    local prio = BINARY_PRIORITY[op.tag]
    if not prio or prio[1] <= limit then break end
    self.i = i + 1
    local rhs = self:subexpr(prio[2])
    i = self.i
    e = node("BinOp", op, { op = op.tag, lhs = e, rhs = rhs })
  end
  self.depth = depth - 1
  self.i = i
  return e
end

function Parser:simpleexp()
  local i = self.i
  local tok = self.tokens[i]
  local tag = tok.tag
  if tag == "number" then
    self.i = i + 1
    return node("Number", tok, { value = tok.value })
  elseif tag == "string" then
    self.i = i + 1
    return node("String", tok, { value = tok.value })
  elseif tag == "nil" then
    self.i = i + 1
    return node("Nil", tok, {})
  elseif tag == "true" then
    self.i = i + 1
    return node("True", tok, {})
  elseif tag == "false" then
    self.i = i + 1
    return node("False", tok, {})
  elseif tag == "..." then
    self.i = i + 1
    return node("Vararg", tok, {})
  elseif tag == "function" then
    self.i = i + 1
    return self:funcbody(tok)
  elseif tag == "{" then
    return self:constructor()
  end
  return self:suffixedexp()
end

function Parser:funcbody(start)
  local open = self:expect("(")
  local params, is_vararg = {}, false
  if not self:check(")") then
    repeat
      if self:check("...") then
        self:advance()
        is_vararg = true
        break
      elseif not self:check("name") then
        self:error_near(self:peek(), "<name> or '...' expected")
      end
      params[#params + 1] = self:expect("name").value
    until not self:accept(",")
  end
  self:expect_close(")", "(", open.line)
  self.func_lines[#self.func_lines + 1] = start.line
  local body = self:block()
  self.func_lines[#self.func_lines] = nil
  self:expect_close("end", "function", start.line)
  return node("Function", start, { params = params, is_vararg = is_vararg, body = body })
end

function Parser:constructor()
  local start = self:expect("{")
  local items = {}
  while not self:check("}") do
    if self:check("[") then
      local pos = self:advance()
      local key = self:exp()
      self:expect("]")
      self:expect("=")
      items[#items + 1] = node("keyed", pos, { key = key, value = self:exp() })
    elseif self:check("name") and self:peek(1).tag == "=" then
      local nt = self:advance()
      self:advance()
      items[#items + 1] = node("named", nt, { name = nt.value, value = self:exp() })
    else
      local pos = self:peek()
      items[#items + 1] = node("pos", pos, { value = self:exp() })
    end
    if not (self:check(",") or self:check(";")) then break end
    self:advance()
  end
  self:expect_close("}", "{", start.line)
  return node("Table", start, { items = items })
end

function Parser:primaryexp()
  local i = self.i
  local tok = self.tokens[i]
  local tag = tok.tag
  if tag == "name" then
    self.i = i + 1
    return node("Name", tok, { name = tok.value })
  elseif tag == "(" then
    self.i = i + 1
    local e = self:exp()
    self:expect(")")
    return node("Paren", tok, { expr = e })
  end
  self:error_near(tok, "unexpected symbol")
end

function Parser:suffixedexp()
  local e = self:primaryexp()
  local tokens = self.tokens
  while true do
    local i = self.i
    local tok = tokens[i]
    local tag = tok.tag
    if tag == "." then
      self.i = i + 1
      local name = self:expect("name")
      e = node("Index", tok, { obj = e, key = node("String", name, { value = name.value }) })
    elseif tag == "[" then
      self.i = i + 1
      local key = self:exp()
      self:expect("]")
      e = node("Index", tok, { obj = e, key = key })
    elseif tag == ":" then
      self.i = i + 1
      local name = self:expect("name")
      e = node("Call", tok, { callee = e, method = name.value, args = self:funcargs() })
    elseif tag == "(" or tag == "{" or tag == "string" then
      e = node("Call", tok, { callee = e, args = self:funcargs() })
    else
      return e
    end
  end
end

function Parser:funcargs()
  local tok = self:peek()
  if tok.tag == "(" then
    self:advance()
    local args = {}
    if not self:check(")") then args = self:explist() end
    self:expect_close(")", "(", tok.line)
    return args
  elseif tok.tag == "{" then
    return { self:constructor() }
  elseif tok.tag == "string" then
    self:advance()
    return { node("String", tok, { value = tok.value }) }
  end
  self:error_near(tok, "function arguments expected")
end

-- Parse a complete chunk.
function M.parse(source, chunkname, opts)
  local tokens = lexer.tokenize(source, chunkname, opts)
  local parser = M.new(tokens, chunkname)
  return parser:chunk()
end

M.Parser = Parser
M.display = display

return M
