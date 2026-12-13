-- TermLib: minimal LSP client in pure Lua (optional, reusable).
--
-- The standard Lua library has no bidirectional pipe or poll(2), so the
-- transport uses ordinary POSIX facilities: the language server reads its
-- stdin from a FIFO that the client holds open, and its stdout/stderr are
-- appended to log files that the client tails. Everything is asynchronous:
-- `client:poll()` reads whatever arrived, never blocking the event loop.
--
--   local lsp = require("termlib.lsp")
--   local client = lsp.new{
--     command = { "lua-language-server" },
--     rootdir = "/path/to/project",
--     on_diagnostic = function(uri, diagnostics) ... end,
--   }
--   client:initialize(function(err, result) ... end)
--   client:did_open("/path/file.lua", "lua", text)
--   -- from the app loop (timer):
--   client:poll()
--   client:completion(uri, line, character, function(err, result) ... end)
--   client:shutdown()
--
-- Positions are converted explicitly: LSP uses 0-based lines and either
-- UTF-16 code units (default) or UTF-8 bytes, negotiated at initialize.

local json = require("termlib.json")
local util = require("termlib.util")

local M = {}

local counter = 0

--- Shell command success across Lua 5.1 (numeric status) and 5.2+.
local function exec_ok(cmd)
  local a, _, c = os.execute(cmd)
  if type(a) == "number" then return a == 0 end
  return a == true and (c == nil or c == 0)
end
M.exec_ok = exec_ok

--- Absolute, normalized path (termlib.util has no cwd helper of its own).
local function absolute(path)
  path = tostring(path)
  local joined
  if path:sub(1, 1) == "/" then
    joined = path
  else
    local pwd = (util.exec_capture("pwd") or "."):gsub("%s+$", "")
    joined = util.join(pwd, path)
  end
  -- Collapse "." components: a rootUri ending in "/." is a different
  -- workspace for some servers (lua-language-server then ignores documents).
  joined = joined:gsub("/%./", "/")
  joined = joined:gsub("/%.$", "")
  joined = joined:gsub("//+", "/")
  if joined == "" then joined = "/" end
  return joined
end
M.absolute = absolute

-- ---------------------------------------------------------------------------
-- position encoding
-- ---------------------------------------------------------------------------

local function utf8_codepoints(s)
  local list = {}
  local i = 1
  while i <= #s do
    local byte = s:byte(i)
    local length = 1
    local codepoint = byte
    if byte >= 0xF0 then
      length, codepoint = 4, byte % 0x08
    elseif byte >= 0xE0 then
      length, codepoint = 3, byte % 0x10
    elseif byte >= 0xC0 then
      length, codepoint = 2, byte % 0x20
    end
    for j = 1, length - 1 do
      local next_byte = s:byte(i + j)
      if not next_byte then length = j; break end
      codepoint = codepoint * 0x40 + (next_byte % 0x40)
    end
    list[#list + 1] = codepoint
    i = i + length
  end
  return list
end

--- UTF-16 code units of a UTF-8 string.
function M.utf16_len(s)
  local units = 0
  for _, codepoint in ipairs(utf8_codepoints(s)) do
    units = units + (codepoint > 0xFFFF and 2 or 1)
  end
  return units
end

--- 0-based { line, character } for a 0-based byte offset.
function M.position_at(text, offset, encoding)
  offset = math.max(0, math.min(offset, #text))
  local prefix = text:sub(1, offset)
  local line = 0
  local line_start = 0
  for position in prefix:gmatch("()\n") do
    line = line + 1
    line_start = position
  end
  local column = text:sub(line_start + 1, offset)
  local character = encoding == "utf-8" and #column or M.utf16_len(column)
  return line, character
end

--- 0-based byte offset for a 0-based { line, character } position.
function M.offset_at(text, line, character, encoding)
  local start = 0
  for _ = 1, line do
    local found = text:find("\n", start + 1, true)
    if not found then return #text end
    start = found
  end
  local index = start + 1
  local units = 0
  while index <= #text and units < character do
    local byte = text:byte(index)
    local length = 1
    local codepoint = byte
    if byte >= 0xF0 then
      length, codepoint = 4, byte % 0x08
    elseif byte >= 0xE0 then
      length, codepoint = 3, byte % 0x10
    elseif byte >= 0xC0 then
      length, codepoint = 2, byte % 0x20
    end
    for j = 1, length - 1 do
      local next_byte = text:byte(index + j)
      if not next_byte then length = j; break end
      codepoint = codepoint * 0x40 + (next_byte % 0x40)
    end
    local step = encoding == "utf-8" and length or (codepoint > 0xFFFF and 2 or 1)
    if units + step > character then break end
    units = units + step
    index = index + length
  end
  return index - 1
end

--- file:// URI for an absolute path (no escaping beyond %XX of specials).
function M.uri(path)
  path = absolute(path)
  return "file://" .. path:gsub("[^%w%-%._~/]", function(char)
    return string.format("%%%02X", char:byte())
  end)
end

function M.path_from_uri(uri)
  local path = tostring(uri):gsub("^file://", "")
  return (path:gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end))
end

-- ---------------------------------------------------------------------------
-- client
-- ---------------------------------------------------------------------------

local Client = {}
Client.__index = Client

--- Start a language server.
-- opts: command (list or string), rootdir, capabilities, initialization_options,
-- on_diagnostic(uri, diagnostics), on_notification(method, params),
-- sessiondir, env (table of extra environment variables), name.
function M.new(opts)
  opts = opts or {}
  if type(opts.command) == "string" then opts.command = { opts.command } end
  if not opts.command or #opts.command == 0 then
    error("termlib.lsp: opts.command is required", 2)
  end
  counter = counter + 1
  local name = (opts.name or "lsp"):gsub("[^%w_.-]", "_")
  local rootdir = absolute(opts.rootdir or ".")
  local sessiondir = opts.sessiondir
    or util.join(rootdir, "build/lsp", name .. "-" .. tostring(os.time()) .. "-" .. tostring(counter))
  local self = setmetatable({
    opts = opts,
    rootdir = rootdir,
    sessiondir = sessiondir,
    inpath = util.join(sessiondir, "stdin.fifo"),
    outpath = util.join(sessiondir, "stdout.log"),
    errpath = util.join(sessiondir, "stderr.log"),
    pidpath = util.join(sessiondir, "pid"),
    next_id = 0,
    pending = {},
    handlers = {},
    buffer = "",
    read_offset = 0,
    diagnostics = {},
    encoding = "utf-16",
    capabilities = {},
    stopped = false,
  }, Client)
  self:start()
  return self
end

M.Client = Client

local function read_file(path)
  local handle = io.open(path, "rb")
  if not handle then return nil end
  local data = handle:read("*a")
  handle:close()
  return data
end

function Client:start()
  os.execute("mkdir -p " .. util.shell_quote(self.sessiondir))
  os.remove(self.inpath)
  if not exec_ok("mkfifo " .. util.shell_quote(self.inpath)) then
    error("termlib.lsp: cannot create " .. self.inpath, 0)
  end
  local out = assert(io.open(self.outpath, "wb"))
  out:close()
  local err = assert(io.open(self.errpath, "wb"))
  err:close()

  local command = {}
  for _, part in ipairs(self.opts.command) do command[#command + 1] = util.shell_quote(part) end
  local env = ""
  for key, value in pairs(self.opts.env or {}) do
    env = env .. "export " .. key .. "=" .. util.shell_quote(value) .. "; "
  end
  local inner = env .. "exec " .. table.concat(command, " ")
    .. " < " .. util.shell_quote(self.inpath)
    .. " >> " .. util.shell_quote(self.outpath)
    .. " 2>> " .. util.shell_quote(self.errpath)
  local setsid = exec_ok("command -v setsid >/dev/null 2>&1") and "setsid " or ""
  os.execute(setsid .. "sh -c " .. util.shell_quote(inner)
    .. " < /dev/null > /dev/null 2>&1 & echo $! > " .. util.shell_quote(self.pidpath))
  local pid = (read_file(self.pidpath) or ""):match("%d+")
  self.pid = tonumber(pid)

  -- O_RDWR on a FIFO never blocks: the client is also a reader, so the
  -- server never sees EOF while the session is alive.
  self.pipe = assert(io.open(self.inpath, "r+"))
end

function Client:alive()
  if not self.pid or self.stopped then return false end
  return exec_ok("kill -0 " .. tostring(self.pid) .. " 2>/dev/null")
end

local function frame(message)
  local body = json.encode(message)
  return "Content-Length: " .. #body .. "\r\n\r\n" .. body
end

function Client:write(message)
  if not self.pipe or self.stopped then return false end
  local data = frame(message)
  if os.getenv("TERMLIB_LSP_DEBUG") then
    local handle = io.open(util.join(self.sessiondir, "requests.log"), "ab")
    if handle then
      handle:write(data, "\n")
      handle:close()
    end
  end
  local ok = pcall(function()
    self.pipe:write(data)
    self.pipe:flush()
  end)
  return ok
end

--- Send a request; `callback(err, result)` runs from poll().
function Client:request(method, params, callback)
  self.next_id = self.next_id + 1
  local id = self.next_id
  self.pending[id] = { method = method, callback = callback }
  self:write({ jsonrpc = "2.0", id = id, method = method, params = params or json.null })
  return id
end

function Client:notify(method, params)
  return self:write({ jsonrpc = "2.0", method = method, params = params })
end

--- Cancel an in-flight request (the server may still answer it).
function Client:cancel(id)
  local pending = self.pending[id]
  if not pending then return end
  pending.cancelled = true
  self:notify("$/cancelRequest", { id = id })
end

function Client:on(method, handler)
  self.handlers[method] = handler
end

local function dispatch(self, message)
  if type(message) ~= "table" then return end
  if message.id ~= nil and (message.result ~= nil or message.error ~= nil) then
    local pending = self.pending[message.id]
    self.pending[message.id] = nil
    if pending and pending.callback and not pending.cancelled then
      pending.callback(message.error, message.result)
    end
    return
  end
  if message.method then
    if message.method == "textDocument/publishDiagnostics" then
      local params = message.params or {}
      self.diagnostics[params.uri] = params.diagnostics or {}
      if self.opts.on_diagnostic then
        self.opts.on_diagnostic(params.uri, params.diagnostics or {}, params.version)
      end
      return
    end
    local handler = self.handlers[message.method]
    if handler then return handler(message.params) end
    if self.opts.on_notification then return self.opts.on_notification(message.method, message.params) end
    -- A server-to-client request (e.g. window/workDoneProgress/create) still
    -- needs a reply, otherwise the server can block waiting for it.
    if message.id ~= nil then
      self:write({ jsonrpc = "2.0", id = message.id, result = json.null })
    end
  end
end

--- Read whatever the server wrote since the last poll and dispatch complete
-- messages. Never blocks. Returns the number of messages dispatched.
function Client:poll()
  local handle = io.open(self.outpath, "rb")
  if not handle then return 0 end
  handle:seek("set", self.read_offset)
  local data = handle:read("*a") or ""
  handle:close()
  self.read_offset = self.read_offset + #data
  if data == "" then return 0 end
  self.buffer = self.buffer .. data
  local count = 0
  while true do
    local header_end = self.buffer:find("\r\n\r\n", 1, true)
    if not header_end then break end
    local header = self.buffer:sub(1, header_end - 1)
    local length = tonumber(header:match("[Cc]ontent%-[Ll]ength:%s*(%d+)"))
    if not length then
      -- Unparseable framing: drop the header and continue.
      self.buffer = self.buffer:sub(header_end + 4)
    else
      local body = self.buffer:sub(header_end + 4, header_end + 4 + length - 1)
      if #body < length then break end
      self.buffer = self.buffer:sub(header_end + 4 + length)
      local ok, message = pcall(json.decode, body)
      if ok then dispatch(self, message) end
      count = count + 1
    end
  end
  return count
end

--- Blocking helper for scripts and tests: poll until `predicate()` is true
-- or the timeout (seconds) expires. Returns the predicate value.
function Client:wait_for(predicate, timeout)
  local deadline = os.time() + (timeout or 10)
  while os.time() <= deadline do
    self:poll()
    local value = predicate()
    if value then return value end
    os.execute("sleep 0.05")
  end
  self:poll()
  return predicate()
end

-- ---------------------------------------------------------------------------
-- LSP lifecycle
-- ---------------------------------------------------------------------------

function Client:initialize(callback)
  local capabilities = self.opts.capabilities or {
    textDocument = {
      synchronization = { dynamicRegistration = false },
      completion = { completionItem = { snippetSupport = false } },
      hover = { contentFormat = { "plaintext", "markdown" } },
      definition = {},
      references = {},
      publishDiagnostics = { versionSupport = true },
    },
    general = { positionEncodings = { "utf-16", "utf-8" } },
    workspace = { workspaceFolders = false },
  }
  return self:request("initialize", {
    processId = json.null,
    rootUri = M.uri(self.rootdir),
    rootPath = self.rootdir,
    capabilities = capabilities,
    initializationOptions = self.opts.initialization_options or json.null,
    clientInfo = { name = "termlib-lsp" },
  }, function(err, result)
    if result then
      self.capabilities = result.capabilities or {}
      local encoding = self.capabilities.positionEncoding
      if encoding == "utf-8" or encoding == "utf-16" then self.encoding = encoding end
      self:notify("initialized", {})
    end
    if callback then callback(err, result) end
  end)
end

--- 0-based LSP position for a byte offset in `text`.
function Client:position(text, offset)
  return M.position_at(text, offset, self.encoding)
end

function Client:offset(text, line, character)
  return M.offset_at(text, line, character, self.encoding)
end

function Client:_did_open_documents() self.documents = self.documents or {} end

function Client:did_open(path, language_id, text)
  self:_did_open_documents()
  local uri = M.uri(path)
  self.documents[uri] = { text = text, version = 1, language = language_id }
  self:notify("textDocument/didOpen", {
    textDocument = { uri = uri, languageId = language_id, version = 1, text = text },
  })
  return uri
end

function Client:did_change(path, text, version)
  self:_did_open_documents()
  local uri = M.uri(path)
  local entry = self.documents[uri]
  version = version or ((entry and entry.version or 0) + 1)
  self.documents[uri] = { text = text, version = version }
  self:notify("textDocument/didChange", {
    textDocument = { uri = uri, version = version },
    contentChanges = { { text = text } }, -- full sync
  })
end

function Client:did_save(path)
  self:notify("textDocument/didSave", { textDocument = { uri = M.uri(path) } })
end

function Client:did_close(path)
  self:_did_open_documents()
  local uri = M.uri(path)
  self.documents[uri] = nil
  self:notify("textDocument/didClose", { textDocument = { uri = uri } })
end

local function text_document_request(client, method, path, line, character, callback, extra)
  local params = {
    textDocument = { uri = M.uri(path) },
    position = { line = line, character = character },
  }
  for key, value in pairs(extra or {}) do params[key] = value end
  return client:request(method, params, callback)
end

function Client:completion(path, line, character, callback)
  return text_document_request(self, "textDocument/completion", path, line, character, callback)
end

function Client:hover(path, line, character, callback)
  return text_document_request(self, "textDocument/hover", path, line, character, callback)
end

function Client:definition(path, line, character, callback)
  return text_document_request(self, "textDocument/definition", path, line, character, callback)
end

function Client:references(path, line, character, callback, include_declaration)
  return text_document_request(self, "textDocument/references", path, line, character, callback,
    { context = { includeDeclaration = include_declaration ~= false } })
end

function Client:diagnostics_for(path)
  return self.diagnostics[M.uri(path)] or {}
end

--- Graceful shutdown, then terminate the process group.
function Client:shutdown(timeout)
  if self.stopped then return end
  local finished = false
  if self.pipe then
    self:request("shutdown", json.null, function() finished = true end)
    self:wait_for(function() return finished end, timeout or 2)
    self:notify("exit", json.null)
    pcall(function() self.pipe:close() end)
    self.pipe = nil
  end
  if self.pid then
    local deadline = os.time() + 2
    while self:alive_check() and os.time() <= deadline do os.execute("sleep 0.05") end
    if self:alive_check() then
      os.execute("kill -TERM -- -" .. tostring(self.pid) .. " 2>/dev/null")
      os.execute("sleep 0.1")
      os.execute("kill -KILL -- -" .. tostring(self.pid) .. " 2>/dev/null")
    end
  end
  self.stopped = true
end

function Client:alive_check()
  if not self.pid then return false end
  return exec_ok("kill -0 " .. tostring(self.pid) .. " 2>/dev/null")
end

--- Stop and start again with the same options (documents are reopened by
-- the caller, as the protocol requires).
function Client:restart()
  self:shutdown(1)
  self.stopped = false
  self.pending = {}
  self.buffer = ""
  self.read_offset = 0
  self.next_id = 0
  self.diagnostics = {}
  self:start()
  self:initialize()
  for uri, entry in pairs(self.documents or {}) do
    self:notify("textDocument/didOpen", {
      textDocument = { uri = uri, languageId = entry.language or "plaintext",
        version = entry.version, text = entry.text },
    })
  end
end

return M
