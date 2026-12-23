local H = require("harness")
local parser = require("luanc.frontend.parser")

local function parse(src)
  return parser.parse(src, "test.lua")
end

local function first(node, kind)
  local found
  local ast = require("luanc.frontend.ast")
  ast.walk(node, function(n)
    if not found and n.kind == kind then found = n end
  end)
  return found
end

H.test("parser: locals, assignment and calls", function()
  local chunk = parse("local x, y = 1, 2\nx, y = y, x\nprint(x)")
  local stats = chunk.block.stats
  H.eq(stats[1].kind, "Local")
  H.eq(#stats[1].names, 2)
  H.eq(stats[1].names[2].name, "y")
  H.eq(stats[2].kind, "Assign")
  H.eq(#stats[2].targets, 2)
  H.eq(stats[3].kind, "CallStat")
  H.eq(stats[3].call.callee.name, "print")
end)

H.test("parser: precedence and associativity", function()
  local e = parse("return 1 + 2 * 3").block.stats[1].exprs[1]
  H.eq(e.kind, "BinOp"); H.eq(e.op, "+")
  H.eq(e.rhs.op, "*")
  e = parse("return 2^3^2").block.stats[1].exprs[1]
  H.eq(e.op, "^"); H.eq(e.rhs.op, "^")
  e = parse("return a or b and c").block.stats[1].exprs[1]
  H.eq(e.op, "or"); H.eq(e.rhs.op, "and")
  e = parse("return 1 .. 2 .. 3").block.stats[1].exprs[1]
  H.eq(e.op, ".."); H.eq(e.rhs.op, "..")
  e = parse("return 1 < 2 == true").block.stats[1].exprs[1]
  H.eq(e.op, "=="); H.eq(e.lhs.op, "<")
  e = parse("return -2^2").block.stats[1].exprs[1]
  H.eq(e.kind, "UnOp"); H.eq(e.op, "-"); H.eq(e.expr.kind, "BinOp")
  e = parse("return not a == b").block.stats[1].exprs[1]
  H.eq(e.op, "=="); H.eq(e.lhs.kind, "UnOp")
  e = parse("return a | b ~ c & d << 1 + 2").block.stats[1].exprs[1]
  H.eq(e.op, "|"); H.eq(e.rhs.op, "~"); H.eq(e.rhs.rhs.op, "&")
end)

H.test("parser: function statements", function()
  local chunk = parse("function a.b:c(x, ...) return x end")
  local st = chunk.block.stats[1]
  H.eq(st.kind, "FunctionStat")
  H.eq(st.is_method, true)
  H.eq(st.target.kind, "Index")
  H.eq(st.target.key.value, "c")
  H.eq(st.target.obj.key.value, "b")
  H.eq(st.func.params[1], "self")
  H.eq(st.func.params[2], "x")
  H.eq(st.func.is_vararg, true)
  local lf = parse("local function f(a) return a end").block.stats[1]
  H.eq(lf.kind, "LocalFunction")
  H.eq(lf.name, "f")
end)

H.test("parser: table constructors", function()
  local t = parse("return {1, x, [k] = v, name = 3, f(),}").block.stats[1].exprs[1]
  H.eq(t.kind, "Table")
  H.eq(#t.items, 5)
  H.eq(t.items[1].kind, "pos")
  H.eq(t.items[3].kind, "keyed")
  H.eq(t.items[4].kind, "named")
  H.eq(t.items[4].name, "name")
  H.eq(t.items[5].kind, "pos")
  H.eq(t.items[5].value.kind, "Call")
end)

H.test("parser: call argument forms", function()
  local stats = parse('f{1}\nf"x"\nf(1, 2)\na:b(3)').block.stats
  H.eq(stats[1].call.args[1].kind, "Table")
  H.eq(stats[2].call.args[1].kind, "String")
  H.eq(#stats[3].call.args, 2)
  H.eq(stats[4].call.method, "b")
  H.eq(stats[4].call.callee.name, "a")
end)

H.test("parser: control structures", function()
  local stats = parse([[
    if a then x() elseif b then y() else z() end
    while a do break end
    repeat a = a - 1 until a == 0
    for i = 1, 10, 2 do print(i) end
    for k, v in pairs(t) do print(k, v) end
    do local q = 1 end
  ]]).block.stats
  H.eq(stats[1].kind, "If")
  H.eq(#stats[1].clauses, 2)
  H.eq(stats[1].elseblock.kind, "Block")
  H.eq(stats[2].kind, "While")
  H.eq(stats[2].block.stats[1].kind, "Break")
  H.eq(stats[3].kind, "Repeat")
  H.eq(stats[4].kind, "NumericFor")
  H.eq(#stats[4].exprs, 3)
  H.eq(stats[5].kind, "GenericFor")
  H.eq(#stats[5].names, 2)
  H.eq(stats[6].kind, "Do")
end)

H.test("parser: goto, labels and attributes", function()
  local stats = parse([[
    ::top::
    local x <const> = 1
    local h <close> = f()
    goto top
  ]]).block.stats
  H.eq(stats[1].kind, "Label")
  H.eq(stats[2].names[1].attrib, "const")
  H.eq(stats[3].names[1].attrib, "close")
  H.eq(stats[4].kind, "Goto")
  H.fails(function() parse("local x <nope> = 1") end, "unknown attribute")
end)

H.test("parser: return placement", function()
  local chunk = parse("do return 1 end")
  H.eq(chunk.block.stats[1].block.stats[1].kind, "Return")
  parse("return")
  parse("return;")
  parse("return 1, 2;")
  H.fails(function() parse("do return 1 print(2) end") end, "'end' expected")
end)

H.test("parser: invalid assignments", function()
  H.fails(function() parse("(a) = 1") end, "cannot assign")
  H.fails(function() parse("f() = 1") end, "cannot assign")
  H.fails(function() parse("a + b = 1") end, "syntax error")
end)

H.test("parser: syntax errors", function()
  H.fails(function() parse("if x then") end, "'end' expected")
  H.fails(function() parse("local = 1") end, "<name> expected")
  H.fails(function() parse("x =") end, "unexpected symbol")
  H.fails(function() parse("function f( end") end, "<name> or '...' expected")
  H.fails(function() parse("a.()") end, "<name> expected")
  H.fails(function() parse("for i do end") end, "'=' or 'in' expected")
  H.fails(function() parse("repeat x = 1") end, "'until' expected")
  H.fails(function() parse("do end end") end, "<eof> expected")
  H.fails(function() parse("x = 1..2") end, "malformed number")
  H.fails(function() parse("f(") end, "unexpected symbol")
end)

H.test("parser: nesting limit", function()
  local src = "return " .. string.rep("(", 300) .. "1" .. string.rep(")", 300)
  H.fails(function() parse(src) end, "too many syntax levels")
end)

H.test("parser: chunk positions", function()
  local chunk = parse("\n\nlocal x = 1")
  H.eq(chunk.block.stats[1].line, 3)
  H.eq(chunk.block.stats[1].col, 1)
end)
