-- lexer/parser edge cases: long brackets, escapes, numerals, comments.
local long = [==[
  raw ]] still raw ]=] still raw
]==]
local s = "a\0b\255c\x41\u{20AC}\z
   continued"
local n = { 1, 0x10, 1.5, 1e10, .5, 0x1p4, 1 .. 2 }
--[[ block
comment ]]
-- short comment
local function f(a, ...)
  return a, ...
end
goto done
::done::
return f(1, 2, 3)
