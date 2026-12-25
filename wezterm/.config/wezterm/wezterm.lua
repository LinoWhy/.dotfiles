local wezterm = require("wezterm")
local act = wezterm.action
local c = wezterm.config_builder()

local platform_modules = {
  ["x86_64-pc-windows-msvc"] = "windows",
  ["aarch64-apple-darwin"] = "macos",
  ["x86_64-unknown-linux-gnu"] = "linux",
}
local platform = require(platform_modules[wezterm.target_triple])
local switch_ime = platform.switch_ime
local tmux_windows = require("tmux_windows")
local agent_sidebar = require("agent_sidebar")
agent_sidebar.setup()

wezterm.on("gui-startup", function(cmd)
  local tab, pane, window = wezterm.mux.spawn_window(cmd or {})
  window:gui_window():maximize()
  switch_ime("EN")
end)

wezterm.on("gui-attached", function()
  switch_ime("EN")
end)

wezterm.on("user-var-changed", function(_, _, name, value)
  if name == "wez_ime" then
    switch_ime(value)
  end
end)

wezterm.on("open-uri", function(window, _, uri)
  if uri:find("^file:") then
    local url = wezterm.url.parse(uri)
    local path = url and url.file_path
    if path and #path > 0 then
      window:copy_to_clipboard(path, "Clipboard")
    end
    return false
  end
end)

local function tab_action(action)
  return wezterm.action_callback(function(window, pane)
    window:perform_action(action, pane)
    agent_sidebar.sync(window)
    switch_ime("EN")
  end)
end

local function switch_pane_and_ime(direction)
  return wezterm.action_callback(function(window, pane)
    window:perform_action(act.ActivatePaneDirection(direction), pane)
    if window:active_pane():pane_id() ~= pane:pane_id() then
      switch_ime("EN")
    end
  end)
end

local function quick_select(window, pane)
  switch_ime("EN")
  window:perform_action(act.QuickSelect, pane)
end

local use_color_scheme = true
local function toggle_color_scheme()
  return wezterm.action_callback(function(window, _)
    use_color_scheme = not use_color_scheme
    local overrides = window:get_config_overrides() or {}
    if use_color_scheme then
      overrides.color_scheme = c.color_scheme
      overrides.colors = c.colors
    else
      overrides.color_scheme = nil
      overrides.colors = wezterm.color.get_default_colors()
    end
    window:set_config_overrides(overrides)
  end)
end

local function toggle_tab_bar()
  return wezterm.action_callback(function(window, _)
    c.enable_tab_bar = not c.enable_tab_bar
    window:set_config_overrides({ enable_tab_bar = c.enable_tab_bar })
  end)
end

-- Common settings
c.default_prog = { "zsh", "-l" }
c.scrollback_lines = 9999
c.max_fps = 120

-- Appearance
c.color_scheme = "Catppuccin Macchiato"
c.enable_tab_bar = false
c.tab_bar_at_bottom = false
c.hide_tab_bar_if_only_one_tab = false
c.use_fancy_tab_bar = false
c.tab_max_width = 60
c.show_new_tab_button_in_tab_bar = false
c.colors = {
  tab_bar = {
    background = "#24273a",
    inactive_tab = {
      bg_color = "#24273a",
      fg_color = "#cad3f5",
    },
  },
}

c.window_decorations = "NONE"
c.window_padding = {
  left = 1,
  right = 1,
  top = 0,
  bottom = 0,
}
c.window_content_alignment = {
  horizontal = "Center",
  vertical = "Center",
}

-- Font
c.font = wezterm.font_with_fallback({
  {
    family = "Recursive Mono Casual Static Freeze",
    weight = "Medium",
  },
  { family = "Symbols Nerd Font Mono", scale = 0.75 },
  "Noto Color Emoji",
  { family = "HYTangMeiRen", scale = 1.1 }, -- use 45W
  { family = "LXGW WenKai GB", scale = 1.1 },
})
c.font_size = 11
c.cell_width = 1.0

c.warn_about_missing_glyphs = false
c.adjust_window_size_when_changing_font_size = false
c.allow_square_glyphs_to_overflow_width = "Never"
c.use_cap_height_to_scale_fallback_fonts = true

-- Keybindings
c.disable_default_key_bindings = true
local keys = {
  -- spawn & close
  { key = "N", mods = "SHIFT|CTRL", action = act.SpawnWindow },
  { key = "T", mods = "SHIFT|CTRL", action = tab_action(act.SpawnTab("CurrentPaneDomain")) },
  { key = "W", mods = "SHIFT|CTRL", action = act.CloseCurrentTab({ confirm = false }) },
  -- tab navigate
  { key = "Tab", mods = "CTRL", action = tab_action(act.ActivateTabRelative(1)) },
  { key = "Tab", mods = "SHIFT|CTRL", action = tab_action(act.ActivateTabRelative(-1)) },
  { key = "E", mods = "SHIFT|CTRL", action = wezterm.action_callback(agent_sidebar.toggle) },
  -- copy & paste
  { key = "C", mods = "SHIFT|CTRL", action = act.CopyTo("Clipboard") },
  { key = "V", mods = "SHIFT|CTRL", action = act.PasteFrom("Clipboard") },
  -- pane & navigate
  { key = "_", mods = "SHIFT|CTRL", action = act.SplitVertical({ domain = "CurrentPaneDomain" }) },
  { key = "|", mods = "SHIFT|CTRL", action = act.SplitHorizontal({ domain = "CurrentPaneDomain" }) },
  { key = "H", mods = "SHIFT|CTRL", action = switch_pane_and_ime("Left") },
  { key = "L", mods = "SHIFT|CTRL", action = switch_pane_and_ime("Right") },
  { key = "K", mods = "SHIFT|CTRL", action = switch_pane_and_ime("Up") },
  { key = "J", mods = "SHIFT|CTRL", action = switch_pane_and_ime("Down") },
  -- command palette
  { key = "P", mods = "SHIFT|CTRL", action = act.ActivateCommandPalette },
  -- font size
  { key = "=", mods = "CTRL", action = act.IncreaseFontSize },
  { key = "-", mods = "CTRL", action = act.DecreaseFontSize },
  { key = "0", mods = "CTRL", action = act.ResetFontSize },
  -- toggle full screen
  { key = "Enter", mods = "ALT", action = act.ToggleFullScreen },
  -- toggle color scheme
  { key = "R", mods = "SHIFT|CTRL", action = toggle_color_scheme() },
  { key = "B", mods = "SHIFT|CTRL", action = toggle_tab_bar() },
  -- quick select
  { key = "Q", mods = "SHIFT|CTRL", action = wezterm.action_callback(quick_select) },
}
c.enable_kitty_keyboard = true

for number = 1, 9 do
  table.insert(keys, {
    key = "phys:" .. number,
    mods = "CTRL",
    action = wezterm.action_callback(function(window)
      agent_sidebar.jump_to_number(window, number)
    end),
  })
end
c.keys = keys

-- Additional quick select patterns
c.quick_select_patterns = {
  '"[^"]+"', -- signle quote included
  "'[^']+'", -- double quote included
  "(?<=\\()[^()]+(?=\\))", -- parentheses
}

-- tmux_windows.setup(c)

-- Platform specific settings
platform.setup(c)

return c
