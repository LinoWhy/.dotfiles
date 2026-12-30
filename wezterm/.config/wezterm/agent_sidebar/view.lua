local wezterm = require("wezterm")

local M = {}

local function fg(hex)
  return string.format("38;2;%d;%d;%d", wezterm.color.parse(hex):srgba_u8())
end

local function bg(hex)
  return string.format(";48;2;%d;%d;%d", wezterm.color.parse(hex):srgba_u8())
end

local function alert_icon(symbol, hex)
  local color = wezterm.color.parse(hex):lighten(0.1)
  return { symbol, "1;" .. fg(hex), underline = string.format("4;58:2::%d:%d:%d", color:srgba_u8()) }
end

local provider_icons = {
  codex = { "", fg("#cad3f5") },
  claude = { "", fg("#d97757") },
  agy = { "", fg("#8aadf4") },
}
local subtext = fg("#b8c0e0") -- Macchiato Subtext1
local heading_style = "1;" .. subtext
local help_bg = bg("#363a4f") -- Macchiato Surface0
local active_bg = bg("#4d5d84") -- Macchiato Blue at 40% over Base
local active_fg = fg("#eff1f5")
local selected_style = bg("#b7bdf8") .. ";" .. fg("#181926")
local inactive_tab_style = fg("#a5adcb")
local blank = { " ", "0" }
local working_icon = { "", fg("#8aadf4") }
local alert_icons = {
  blocked = alert_icon("!", "#f5a97f"),
  done = alert_icon("✓", "#10b981"),
  error = alert_icon("×", "#ed8796"),
}

local shortcuts = {
  { "j/k  ↓/↑", "Move" },
  { "Enter / click", "Jump" },
  { "1-9", "Select by number" },
  { "p", "Toggle pin" },
  { "D", "Group by dir" },
  { "q", "Close sidebars" },
  { "Ctrl+1-9", "Global jump" },
  { "Ctrl+Shift+E", "Toggle" },
  { "Ctrl+Shift+HJKL", "Pane" },
}

function M.sort_agents(agents, grouped)
  table.sort(agents, function(a, b)
    if a.starred ~= b.starred then
      return a.starred
    end
    if grouped and a.host == b.host and a.cwd ~= b.cwd then
      return a.cwd < b.cwd
    end
    return a.order < b.order
  end)
end

local function starship_style(style, fallback)
  -- SGR 22 restores normal weight while keeping colors and italics.
  return style and style .. ";22" or fallback
end

local function directory_line(segments, indent, width)
  local line = {}
  for index = #segments, 1, -1 do
    local segment = segments[index]
    local text = segment[1]
    local cols = wezterm.column_width(text)
    if cols > width or (cols == width and index > 1) then
      text = "…" .. wezterm.truncate_left(text, width - 1)
    end
    table.insert(line, 1, { text, starship_style(segment[2], "2;36") })
    width = width - cols
    if width <= 0 then
      break
    end
  end
  table.insert(line, 1, { indent, "0" })
  return line
end

local function draw_help(entry, data, write_line)
  local width = math.min(entry.cols, 28)
  local height = math.min(#shortcuts, math.max(1, entry.rows - 2))
  local top = math.floor((entry.rows - height) / 2)
  local first = math.max(1, math.min(data.help_first, #shortcuts - height + 1))

  local function border(row, text, corner)
    local rule = string.rep("─", width - wezterm.column_width(text) - 1)
    write_line(row, { { text .. rule .. corner, "97" } }, help_bg, width)
  end
  if top > 0 then
    border(top, "╭─ Shortcuts ", "╮")
    border(top + height + 1, height < #shortcuts and "╰─ ?/q close  j/k ↕ " or "╰─ ?/q close ", "╯")
  end
  for row = 1, height do
    local shortcut = shortcuts[first + row - 1]
    local key, label = shortcut[1], shortcut[2]
    local gap = math.max(1, width - 4 - wezterm.column_width(key) - #label)
    write_line(top + row, {
      { "│ ", "97" },
      { key, "1;36" },
      { string.rep(" ", gap) .. label, "0" },
      { " │", "97" },
    }, help_bg, width)
  end
  return first
end

function M.draw(pane, entry, data, tab_title)
  local size = pane:get_dimensions()
  local pane_rows = size.viewport_rows
  entry.cols, entry.rows = size.cols, pane_rows
  local body_rows = pane_rows - (data.notice and 1 or 0)
  local grouped = data.grouped
  local agents = data.agents or {}
  local selection = data.focused_pane == entry.pane and data.selected

  local lines = {}
  local function add_line(segments, agent_id, style)
    local background = style or (agent_id and agent_id == data.active and active_bg)
    table.insert(lines, { segments = segments, agent_id = agent_id, background = background })
  end

  local function heading(prefix, label)
    local rule = string.rep("─", size.cols - wezterm.column_width(prefix .. label) - 1)
    return { { prefix, "33" }, { label, heading_style }, { " " .. rule, "90" } }
  end
  add_line(heading("★ ", "PINNED"))

  local function add_details(agent, indent, agent_id)
    local detail_width = size.cols - #indent
    local details = data.details[agent.detail_key] or {}
    add_line(directory_line(details.directory or { { agent.path } }, indent, detail_width), agent_id)
    local git = details.git
    if git then
      local status = git.status
      local head_width = status == "" and detail_width or detail_width - wezterm.column_width(status) - 1
      local git_line = { { indent, "0" } }
      if head_width > 0 then
        local head = wezterm.truncate_right(git.head, head_width)
        table.insert(git_line, { head, starship_style(git.head_style, "35") })
      end
      if status ~= "" then
        local separator = head_width > 0 and " " or ""
        table.insert(git_line, { separator .. status, starship_style(git.status_style, "33") })
      end
      add_line(git_line, agent_id)
    end
  end

  local detail_indent = size.cols >= 10 and "    " or ""
  local selected_start, selected_end = 1, 1
  local directory_start
  for index, agent in ipairs(agents) do
    local previous = agents[index - 1]
    local new_group = not previous or previous.starred ~= agent.starred or previous.host ~= agent.host
    local new_host = new_group and not agent.starred
    local new_directory = grouped and (new_group or previous.cwd ~= agent.cwd)
    if new_host or (index > 1 and (not grouped or new_directory)) then
      add_line({})
    end
    if new_host then
      add_line(heading("", agent.host.name:upper()))
    end
    if new_directory then
      directory_start = #lines + 1
      add_details(agent, "")
    end
    local active = agent.id == data.active
    local number = index <= 9 and index .. " " or "  "
    local title = agent.title ~= "" and agent.title or "Untitled"
    local alert = alert_icons[agent.alert] or blank
    local title_style = active and active_fg or "0"
    if alert.underline then
      title_style = title_style .. ";" .. alert.underline
    end
    add_line({
      agent.state == "working" and working_icon or alert,
      blank,
      { number, active and active_fg or subtext },
      provider_icons[agent.provider] or blank,
      blank,
      { title, title_style, is_title = true },
    }, agent.id, agent.id == selection and selected_style)
    local title_line = #lines
    if not grouped then
      add_details(agent, detail_indent, agent.id)
    end
    if agent.id == data.selected then
      selected_start = title_line
      if grouped and title_line - directory_start < body_rows then
        selected_start = directory_start
      end
      selected_end = #lines
    end
  end
  if #agents == 0 then
    add_line({ { data.agents and "No agents found" or "Finding agents…", "2" } })
  end

  local top_line = agents[1] and agents[1].id == data.selected and 1 or data.first or 1
  if selected_start < top_line then
    top_line = selected_start
    local previous_line = lines[top_line - 1]
    if
      selected_end - top_line + 1 < body_rows
      and previous_line
      and not previous_line.agent_id
      and previous_line.segments[1]
    then
      top_line = top_line - 1
    end
  elseif selected_end >= top_line + body_rows then
    top_line = math.min(selected_start, selected_end - body_rows + 1)
  end
  top_line = math.max(1, math.min(top_line, #lines - body_rows + 1))

  local frame_parts, row_agents = { "\27[?25l\27[0m\27[2J" }, {}
  local function write_line(row, segments, background, width)
    local remaining = width or size.cols
    local column = math.floor((size.cols - remaining) / 2) + 1
    table.insert(frame_parts, string.format("\27[%d;%dH", row, column))
    background = background or ""
    for _, segment in ipairs(segments) do
      local content = segment[1]:gsub("%c", " ")
      local text = wezterm.truncate_right(content, remaining)
      if segment.is_title and text ~= content then
        text = wezterm.truncate_right(text, remaining - 1) .. "…"
      end
      table.insert(frame_parts, "\27[0;" .. segment[2] .. background .. "m" .. text)
      remaining = remaining - wezterm.column_width(text)
      if remaining <= 0 then
        break
      end
    end
    if background ~= "" and remaining > 0 then
      table.insert(frame_parts, "\27[0" .. background .. "m" .. string.rep(" ", remaining))
    end
  end
  for row = 1, math.min(body_rows, #lines - top_line + 1) do
    local line = lines[top_line + row - 1]
    write_line(row, line.segments, line.background)
    row_agents[row] = line.agent_id or ""
  end
  local window = pane:window()
  local tabs = window:tabs_with_info()
  local top = body_rows - #tabs
  if top >= #lines + 2 then
    write_line(top, heading("", "TABS"))
    for index, info in ipairs(tabs) do
      local label = "  " .. tab_title(window, info.tab)
      local style = info.is_active and active_fg or inactive_tab_style
      write_line(top + index, { { label, style, is_title = true } }, info.is_active and active_bg)
    end
  end
  if data.notice then
    write_line(pane_rows, { { data.notice, "31" } })
  end
  entry.help_top = data.help_first and draw_help(entry, data, write_line)
  table.insert(frame_parts, "\27[0m")
  entry.hits = row_agents
  local frame = table.concat(frame_parts)
  if entry.frame ~= frame then
    entry.frame = frame
    pane:inject_output(frame)
    -- inject_output updates the terminal buffer without requesting a repaint.
    window:gui_window():perform_action(wezterm.action.Nop, pane)
  end
  return top_line
end

return M
