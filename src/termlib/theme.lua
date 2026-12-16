-- TermLib: default theme.
-- A theme is a table of Style objects keyed by role. Applications may pass
-- their own theme table to app.new{ theme = ... }; missing roles fall back here.

local style = require("termlib.style")

local M = {}

local default = {
  text = style.new(""),
  muted = style.new("bright_black"),
  accent = style.new("cyan"),
  error = style.new("red"),
  success = style.new("green"),
  warning = style.new("yellow"),

  border = style.new("bright_black"),
  title = style.new("bold"),
  title_accent = style.new("bold cyan"),

  label = style.new(""),
  label_muted = style.new("bright_black"),

  button = style.new(""),
  button_focused = style.new("bold reverse"),
  button_active = style.new("bold"),

  input = style.new(""),
  input_focused = style.new(""),
  input_placeholder = style.new("bright_black"),
  input_cursor = style.new("reverse"),

  textarea = style.new(""),
  textarea_focused = style.new(""),

  list = style.new(""),
  list_selected = style.new("reverse"),
  list_selected_focused = style.new("bold reverse"),

  menu = style.new(""),
  menu_selected = style.new("reverse"),
  menu_hotkey = style.new("bold cyan"),

  table_header = style.new("bold underline"),
  table_row = style.new(""),
  table_selected = style.new("reverse"),
  table_selected_focused = style.new("bold reverse"),
  table_cell_focused = style.new("bold reverse underline"),

  progress = style.new("green"),
  progress_track = style.new("bright_black"),
  progress_label = style.new("bold"),

  checkbox = style.new(""),
  checkbox_checked = style.new("green"),

  spinner = style.new("cyan"),
  scrollbar = style.new("bright_black"),

  tab = style.new(""),
  tab_active = style.new("bold reverse"),

  tree = style.new(""),
  tree_selected = style.new("reverse"),
  tree_selected_focused = style.new("bold reverse"),

  form_label = style.new("bold"),
  form_error = style.new("bold red"),

  diff_add = style.new("green"),
  diff_del = style.new("red"),
  diff_context = style.new(""),

  notification_info = style.new(""),
  notification_success = style.new("green"),
  notification_warning = style.new("yellow"),
  notification_error = style.new("bold red"),

  log_trace = style.new("bright_black"),
  log_debug = style.new("cyan"),
  log_info = style.new(""),
  log_warn = style.new("yellow"),
  log_error = style.new("red"),
  log_fatal = style.new("bold red"),
  bookmark = style.new("bold yellow"),
  search_match = style.new("reverse"),

  radio = style.new(""),
  radio_selected = style.new("bold cyan"),

  select = style.new(""),
  select_focused = style.new("bold reverse"),

  slider = style.new("bright_black"),
  slider_focused = style.new("cyan"),
  slider_knob = style.new("bold cyan"),

  sparkline = style.new("green"),

  markdown_text = style.new(""),
  markdown_heading1 = style.new("bold cyan"),
  markdown_heading2 = style.new("bold"),
  markdown_heading3 = style.new("bold bright_black"),
  markdown_code = style.new("yellow"),
  markdown_quote = style.new("italic bright_black"),
  markdown_bullet = style.new(""),
  markdown_hr = style.new("bright_black"),

  editor = style.new(""),
  editor_focused = style.new(""),
  editor_gutter = style.new("bright_black"),
  editor_selection = style.new("reverse"),

  explorer = style.new(""),
  explorer_path = style.new("bold"),
  explorer_selected = style.new("reverse"),
  explorer_selected_focused = style.new("bold reverse"),
  explorer_dir = style.new("bold blue"),
}

--- Get a style by role name from the default theme.
function M.get(name)
  return default[name] or default.text
end

--- The default theme table (do not mutate globally; copy it instead).
function M.default()
  return default
end

--- Merge a user theme over the defaults, returning a new table.
function M.merge(overrides)
  local t = {}
  for k, v in pairs(default) do t[k] = v end
  if overrides then
    for k, v in pairs(overrides) do
      t[k] = v
    end
  end
  return t
end

M.styles = default

--- A high-contrast variant: no dim colors, bold borders, and focus/selection
-- states that also carry underline or reverse video, so they never depend on
-- color alone. Pass it as app.new{ theme = tui.theme.high_contrast() }.
function M.high_contrast()
  return M.merge{
    muted = style.new("bold"),
    border = style.new("bold"),
    title = style.new("bold underline"),
    label_muted = style.new("bold"),
    button_focused = style.new("bold reverse underline"),
    input_focused = style.new("underline"),
    list_selected = style.new("reverse underline"),
    list_selected_focused = style.new("bold reverse underline"),
    table_selected = style.new("reverse underline"),
    table_selected_focused = style.new("bold reverse underline"),
    table_cell_focused = style.new("bold reverse underline"),
    tab_active = style.new("bold reverse underline"),
    tree_selected = style.new("reverse underline"),
    tree_selected_focused = style.new("bold reverse underline"),
    editor_gutter = style.new("bold"),
    explorer_selected = style.new("reverse underline"),
    explorer_selected_focused = style.new("bold reverse underline"),
    log_trace = style.new("bold"),
    log_debug = style.new("bold cyan"),
    log_warn = style.new("bold yellow"),
    log_error = style.new("bold red"),
    log_fatal = style.new("bold reverse red"),
    search_match = style.new("reverse underline"),
    markdown_heading3 = style.new("bold"),
    markdown_quote = style.new("bold"),
    markdown_hr = style.new("bold"),
    slider = style.new("bold"),
  }
end

return M
