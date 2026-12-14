-- Real LSP integration check against an installed language server.
--
--   lua tests/lsp_real.lua [server]      -- default: lua-language-server
--
-- It starts the server, negotiates initialize, opens a document with a
-- syntax error, waits for its diagnostics, fixes it, asks for completion,
-- hover and definition, then shuts the server down. Exit code 1 on failure.
-- This is an on-demand integration script (not part of tests/run.lua): it
-- needs the server binary and takes tens of seconds.

local script = arg and arg[0] or ""
local root = script:match("^(.*)[/\\]tests[/\\][^/\\]*$") or "."
if root == "" then root = "." end
package.path = root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. package.path

local util = require("termlib.util")
local lsp = require("termlib.lsp")

local server = arg and arg[1] or "lua-language-server"
local work = root .. "/build/lsp-real"
os.execute("mkdir -p " .. util.shell_quote(work .. "/project"))
local file = work .. "/sample.lua"
local function write(path, data)
  local handle = assert(io.open(path, "wb"))
  handle:write(data)
  handle:close()
end
local function read(path)
  local handle = assert(io.open(path, "rb"))
  local data = handle:read("*a")
  handle:close()
  return data
end
write(file, "local function add(a, b)\n  return a + b\nend\n\nlocal total = \n")

local diagnostics = {}
local client = lsp.new{
  command = { server },
  rootdir = work,
  name = "lua-language-server",
  on_diagnostic = function(uri, list) diagnostics[uri] = list end,
}

local failures = 0
local function check(name, value, detail)
  if value then
    print("PASS " .. name)
  else
    failures = failures + 1
    print("FAIL " .. name .. (detail and (": " .. tostring(detail)) or ""))
  end
end

local initialized
client:initialize(function(err, result)
  initialized = { err = err, result = result }
end)
check("initialize", client:wait_for(function() return initialized end, 30)
  and not initialized.err, initialized and initialized.err and initialized.err.message)
print("position encoding: " .. tostring(client.encoding))

client:did_open(file, "lua", read(file))
local uri = lsp.uri(file)
local saw_error = client:wait_for(function()
  local list = diagnostics[uri]
  return list and #list > 0 and list
end, 30)
check("diagnostics for the syntax error", saw_error, "no diagnostics received")

-- Fix the document and ask for language features at a real position.
local fixed = "local function add(a, b)\n  return a + b\nend\n\nlocal total = add(1, 2)\nprint(total)\n"
client:did_change(file, fixed)
local line, character = client:position(fixed, fixed:find("add(1, 2)", 1, true) - 1)

local completion
local completion_id = client:completion(file, line, character + 2, function(err, result)
  completion = { err = err, result = result }
end)
check("completion request", completion_id ~= nil)
check("completion result", client:wait_for(function() return completion end, 30)
  and completion.result ~= nil, completion and completion.err and completion.err.message)

local hover
client:hover(file, line, character, function(err, result) hover = { err = err, result = result } end)
check("hover result", client:wait_for(function() return hover end, 30)
  and hover.result ~= nil, hover and hover.err and hover.err.message)

local definition
client:definition(file, line, character, function(err, result)
  definition = { err = err, result = result }
end)
local answered = client:wait_for(function() return definition end, 30)
check("definition request answered", answered and not definition.err,
  definition and definition.err and definition.err.message)
-- Navigation must point at the declaration of `add`, not merely return
-- something: same document, line 1 (0-based 0), on the `add` name.
local location = definition and definition.result
if type(location) == "table" and location[1] then location = location[1] end
local target_line = location and location.range and location.range.start and location.range.start.line
check("definition navigates to the declaration",
  location ~= nil and location.uri == uri and target_line == 0,
  location and (tostring(location.uri) .. " line " .. tostring(target_line)) or "no location")

-- Cancellation: a request cancelled before the answer must not run its callback.
local cancelled_ran = false
local cancel_id = client:references(file, 3, 2, function() cancelled_ran = true end)
client:cancel(cancel_id)
client:wait_for(function() return cancelled_ran end, 1) -- give the server time to answer
check("cancelled request", not cancelled_ran)

client:shutdown(5)
check("server stopped", not client:alive_check())

print(string.format("lsp real: %d failures", failures))
os.exit(failures == 0 and 0 or 1)
