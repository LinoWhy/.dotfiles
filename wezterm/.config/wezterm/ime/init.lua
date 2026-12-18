local M = {}
local wezterm = require("wezterm")
local listener = wezterm.config_dir .. "/ime/input-source.swift"
local watch_source = [[
set -eu
bin="$HOME/Library/Caches/wezterm/input-source"
if [ ! -x "$bin" ] || [ "$1" -nt "$bin" ]; then
  mkdir -p "$(dirname "$bin")"
  /usr/bin/swiftc -O "$1" -o "$bin.$$"
  mv -f "$bin.$$" "$bin"
fi
exec "$bin" "$2"
]]

-- DECSCUSR cursor shapes.
local codes = {
  Default = 0,
  BlinkingBlock = 1,
  SteadyBlock = 2,
  BlinkingUnderline = 3,
  SteadyUnderline = 4,
  BlinkingBar = 5,
  SteadyBar = 6,
}

local function set_cursor(window, pane, code)
  pane:inject_output("\x1b[" .. code .. " q")
  window:perform_action(wezterm.action.Nop, pane) -- Repaint even on an idle pane.
end

local function update_cursor(window, pane)
  local state = wezterm.GLOBAL
  local key = "ime_caret_" .. window:window_id()
  local saved = state[key]
  if state.ime_source:match("^im%.rime%.inputmethod%.Squirrel%.") then
    if saved or not window:is_focused() then
      return
    end
    state[key] = { pane = pane:pane_id(), code = codes[pane:get_cursor_position().shape] }
    set_cursor(window, pane, codes.BlinkingBar)
  elseif saved then
    state[key] = nil
    local original = wezterm.mux.get_pane(saved.pane)
    if original then
      set_cursor(window, original, saved.code)
    end
  end
end

local function listen()
  local state = wezterm.GLOBAL
  if state.ime_waiting then
    return
  end
  state.ime_waiting = true
  local cmd = { "/bin/sh", "-c", watch_source, "sh", listener, state.ime_source or "" }
  local ran, ok, output, err = pcall(wezterm.run_child_process, cmd)
  state.ime_waiting = false
  local source = ran and ok and output:match("%S+")
  if not source then
    return wezterm.log_error("IME listener failed: " .. tostring(err or ok))
  end

  state.ime_source = source
  -- Let the current configuration handle changes after a reload.
  for _, win in ipairs(wezterm.gui.gui_windows()) do
    local active = win:active_pane()
    if active then
      win:perform_action(wezterm.action.EmitEvent("ime-source-changed"), active)
    end
  end
end

function M.setup(config)
  config.cursor_thickness = config.cursor_thickness or "1pt"
  wezterm.on("window-config-reloaded", listen)
  wezterm.on("ime-source-changed", update_cursor)
  wezterm.on("ime-source-changed", listen)
end

return M
