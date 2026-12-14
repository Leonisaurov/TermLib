-- TermLib: terminal capability detection and protocol policy.
--
-- Detection is a conservative guess from the environment, never a claim that
-- a terminal was tested: a capability is only enabled for terminals known to
-- implement it, and every guess can be overridden explicitly. The policy for
-- protocols that move data out of the application (OSC 52 clipboard) is deny
-- by default.
--
--   local caps = require("termlib.caps").detect()
--   caps.osc8            -- hyperlinks understood
--   caps.osc52           -- "deny" | "allow"
--   caps.kitty_keyboard  -- kitty keyboard protocol
--   caps.focus_events    -- focus in/out reporting

local M = {}

local function env_getter(env)
  if type(env) == "function" then return env end
  if type(env) == "table" then return function(name) return env[name] end end
  return function(name) return os.getenv(name) end
end

local TRUE_COLOR_PROGRAMS = {
  ["WezTerm"] = true, ["iTerm.app"] = true, ["vscode"] = true,
  ["ghostty"] = true, ["kitty"] = true, ["foot"] = true,
}

local KITTY_PROGRAMS = {
  ["WezTerm"] = true, ["ghostty"] = true, ["kitty"] = true,
  ["foot"] = true, ["contour"] = true,
}

local OSC8_PROGRAMS = {
  ["WezTerm"] = true, ["iTerm.app"] = true, ["vscode"] = true,
  ["ghostty"] = true, ["kitty"] = true, ["foot"] = true,
}

--- Detect capabilities. `env` is an environment table/function (defaults to
-- os.getenv); `overrides` wins over every guess.
function M.detect(env, overrides)
  local get = env_getter(env)
  local term = get("TERM") or ""
  local lower = term:lower()
  local program = get("TERM_PROGRAM") or ""
  local tmux = get("TMUX") ~= nil or lower:match("^tmux") ~= nil
  local screen = lower:match("^screen") ~= nil
  local dumb = term == "dumb"
  local multiplexer = tmux or screen

  local truecolor = get("COLORTERM") == "truecolor" or get("COLORTERM") == "24bit"
    or lower:find("direct", 1, true) ~= nil or TRUE_COLOR_PROGRAMS[program] == true
  local colors
  if dumb then
    colors = "plain"
  elseif truecolor then
    colors = "truecolor"
  elseif lower:find("256color", 1, true) or TRUE_COLOR_PROGRAMS[program] then
    colors = "256"
  else
    colors = "16"
  end

  local kitty = not multiplexer and not dumb and (
    get("KITTY_WINDOW_ID") ~= nil
    or KITTY_PROGRAMS[program] == true
    or lower:find("kitty", 1, true) ~= nil
    or lower:find("ghostty", 1, true) ~= nil
    or lower:find("foot", 1, true) ~= nil)

  local focus = not multiplexer and not dumb and (
    KITTY_PROGRAMS[program] == true or program == "iTerm.app")

  local vte = tonumber(get("VTE_VERSION") or "") or 0
  local osc8 = not dumb and (
    OSC8_PROGRAMS[program] == true or vte >= 6200
    or lower:find("kitty", 1, true) ~= nil
    or lower:find("ghostty", 1, true) ~= nil)

  local osc52 = "deny"
  if get("TERMLIB_OSC52") == "allow" then osc52 = "allow" end

  local caps = {
    term = term,
    program = program,
    multiplexer = multiplexer,
    plain = dumb,
    colors = colors,
    truecolor = colors == "truecolor",
    bracketed_paste = not dumb,
    sgr_mouse = not dumb,
    kitty_keyboard = kitty,
    focus_events = focus,
    osc8 = osc8,
    osc52 = osc52,
    termux = get("TERMUX_VERSION") ~= nil,
    kitty_window = get("KITTY_WINDOW_ID") ~= nil,
    vte_version = vte,
  }
  for key, value in pairs(overrides or {}) do caps[key] = value end
  return caps
end

--- One-line summary for diagnostics and bug reports.
function M.summary(caps)
  local flags = {}
  for _, name in ipairs({ "truecolor", "kitty_keyboard", "focus_events", "osc8" }) do
    if caps[name] then flags[#flags + 1] = name end
  end
  return string.format("term=%s program=%s colors=%s osc52=%s %s",
    caps.term ~= "" and caps.term or "?", caps.program ~= "" and caps.program or "?",
    caps.colors, caps.osc52, table.concat(flags, ","))
end

return M
