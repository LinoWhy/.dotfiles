local wezterm = require("wezterm")

local source = require("agent_sidebar.source")
local view = require("agent_sidebar.view")

local M = {}
local data = { grouped = true, details = {}, agent_ids = {} }
local agents_by_id = {}
local alert_prefix = "agent_sidebar_alert_"
local alert_states = { done = true, blocked = true, error = true }
local pins_during_scan
local next_poll
local input_script = wezterm.config_dir .. "/agent_sidebar/forward_input.sh"
local no_client = "No matching tmux client"
local moves = { j = 1, k = -1, ["\27[B"] = 1, ["\27[A"] = -1 }

local function window_key(window)
  return "agent_sidebar_window_" .. window:window_id()
end

local function find_panes(tab, entry)
  if not entry then
    return nil, tab:active_pane()
  end
  local sidebar, work
  for _, pane in ipairs(tab:panes()) do
    if pane:pane_id() == entry.pane then
      sidebar = pane
    elseif not work or pane:pane_id() == entry.work then
      work = pane
    end
  end
  local active_pane = tab:active_pane()
  if active_pane and (not sidebar or active_pane:pane_id() ~= sidebar:pane_id()) then
    return sidebar, active_pane
  end
  return sidebar, work
end

local function live_entry(window, tab)
  local state = wezterm.GLOBAL[window_key(window)]
  local entry = state and state.open and tab and state.tabs[tostring(tab:tab_id())]
  if entry and entry.pane and not entry.sent then
    return entry
  end
end

local function redraw(origin)
  local function draw(window)
    local entry = live_entry(window, window:active_tab())
    local sidebar = entry and wezterm.mux.get_pane(entry.pane)
    if sidebar then
      local first = view.draw(sidebar, entry, data)
      if window == origin then
        data.first, data.help_first = first, entry.help_top
      end
    end
  end

  if origin then
    draw(origin)
  end
  for _, window in ipairs(wezterm.mux.all_windows()) do
    if not origin or window:window_id() ~= origin:window_id() then
      draw(window)
    end
  end
end

local function apply_stars(agents, changes)
  for _, agent in ipairs(agents) do
    local starred = changes[agent.pin_key]
    if starred ~= nil then
      agent.starred = starred
    end
  end
end

local function agent_index(agents, id)
  for index, agent in ipairs(agents) do
    if agent.id == id then
      return index
    end
  end
end

local function update_alert(agent)
  local key = alert_prefix .. agent.id
  local last = wezterm.GLOBAL[key] or {}
  local owner = agent.owner_key ~= "" and agent.owner_key or last.owner
  if last.owner and owner ~= last.owner then
    last = {}
  end

  local state = agent.state
  if not state or state == "" then
    state = last.state
  end
  agent.alert = last.alert
  if state ~= last.state and alert_states[state] then
    agent.alert = state
  end
  if state ~= last.state or owner ~= last.owner then
    wezterm.GLOBAL[key] = { owner = owner, state = state, alert = agent.alert }
  end
end

local function mark_read(id)
  local key = alert_prefix .. id
  local last = wezterm.GLOBAL[key]
  if last and last.alert then
    last.alert = nil
    wezterm.GLOBAL[key] = last
  end
  local visible = agents_by_id[id]
  if visible then
    visible.alert = nil
  end
end

local function follow(window, entry)
  if not entry then
    return
  end
  local pane = window:active_pane()
  local focused = pane:pane_id()
  local focus_changed = focused ~= data.focused_pane
  if data.focused_pane and focus_changed and not window:is_focused() then
    return
  end
  local browsing = focused == entry.pane
  if browsing then
    pane = wezterm.mux.get_pane(entry.work)
  else
    entry.work = focused
  end

  local ids = data.agent_ids[entry.work]
  local tmux_pane = pane and pane:get_user_vars().tmux_pane
  local active = ids and ids[tmux_pane]
  -- Discovering an agent during a scan doesn't mean the user entered its pane.
  if active and not browsing and data.focused_pane and (focus_changed or tmux_pane ~= data.tmux_pane) then
    mark_read(active)
  end
  data.focused_pane, data.tmux_pane = focused, tmux_pane
  local selected = not browsing and active or data.selected
  if focus_changed or active ~= data.active or selected ~= data.selected then
    data.active, data.selected = active, selected
    return true
  end
end

local function scan_agents()
  local agents, agent_ids = source.scan()
  agents_by_id = {}
  for _, agent in ipairs(agents) do
    agents_by_id[agent.id] = agent
    update_alert(agent)
  end
  apply_stars(agents, pins_during_scan)
  view.sort_agents(agents, data.grouped)
  data.agents, data.agent_ids = agents, agent_ids
  for _, window in ipairs(wezterm.gui.gui_windows()) do
    follow(window, live_entry(window, window:active_tab()))
  end
  local selected = agents_by_id[data.selected]
  if not selected then
    data.selected = agents[1] and agents[1].id
    data.first = 1
  end
  if data.notice ~= no_client or not selected or selected.location then
    data.notice = nil
  end
  redraw()
  return source.details(agents, data.details)
end

local function refresh()
  if pins_during_scan then
    return
  end
  -- Idle windows can stop emitting update-status. Only the latest timer may poll.
  local function poll()
    if next_poll ~= poll then
      return
    end
    next_poll = nil
    for _, window in ipairs(wezterm.mux.all_windows()) do
      if live_entry(window, window:active_tab()) then
        return refresh()
      end
    end
  end
  next_poll = poll
  -- A scan can return a snapshot taken before a pin finished writing.
  pins_during_scan = {}
  wezterm.time.call_after(0, function()
    local ok, details, needs_redraw = pcall(scan_agents)
    pins_during_scan = nil
    wezterm.time.call_after(5, poll)
    if ok then
      data.details = details
      if needs_redraw then
        redraw()
      end
    else
      wezterm.log_error("Agent sidebar: " .. tostring(details))
      data.notice = "Scan failed"
      redraw()
    end
  end)
end

local function sync_tab(window, state, tab, is_active)
  local tab_id = tab:tab_id()
  local tab_key = tostring(tab_id)
  local entry = state.tabs[tab_key]
  if entry and not entry.pane then
    return -- Another callback is inside pane:split for this tab.
  end
  local cols = tab:get_size().cols
  local should_open = is_active and state.open and cols > 64
  if not entry and not should_open then
    return
  end
  local width = math.max(18, math.min(28, (cols - 1) // 5))
  local sidebar, work_pane = find_panes(tab, entry)
  if not sidebar then
    if not (should_open and work_pane) then
      state.tabs[tab_key] = nil
      return
    end
    state.tabs[tab_key] = { work = work_pane:pane_id() }
    local ok, split_result = pcall(work_pane.split, work_pane, {
      direction = "Left",
      size = width,
      domain = "DefaultDomain",
      cwd = wezterm.home_dir,
      args = { input_script },
    })
    if not ok then
      state.tabs[tab_key] = nil
      wezterm.log_error("Agent sidebar: " .. tostring(split_result))
      return
    end
    sidebar = split_result
    state.tabs[tab_key].pane = sidebar:pane_id()
    local active_tab = window:active_tab()
    is_active = active_tab and active_tab:tab_id() == tab_id
    if is_active then
      work_pane:activate()
    end
  end
  entry = state.tabs[tab_key]
  if work_pane and entry.work ~= work_pane:pane_id() then
    entry.work = work_pane:pane_id()
  end
  if not should_open or not work_pane then
    if is_active and work_pane and tab:active_pane():pane_id() == sidebar:pane_id() then
      work_pane:activate()
    end
    if not entry.sent and sidebar:get_user_vars().agent_sidebar == "1" then
      -- Only this helper's PTY receives the exit byte, including on hidden tabs.
      sidebar:send_text("\29")
      entry.sent = true
    end
  elseif is_active and not entry.sent then
    if entry.tab_cols ~= cols or state.active_tab ~= tab_id then
      -- perform_action can yield to update-status before the split moves.
      state.active_tab, entry.tab_cols = tab_id, cols
      local delta = width - sidebar:get_dimensions().cols
      if delta ~= 0 then
        -- With nested splits, AdjustPaneSize moves the divider nearest the active pane.
        local restore = #tab:panes() > 2 and tab:active_pane()
        if restore then
          sidebar:activate()
        end
        local direction = delta > 0 and "Right" or "Left"
        window:perform_action(wezterm.action.AdjustPaneSize({ direction, math.abs(delta) }), sidebar)
        if restore then
          restore:activate()
        end
      end
    end
    if follow(window, entry) then
      redraw(window)
    else
      view.draw(sidebar, entry, data)
    end
    if not next_poll then
      refresh()
    end
  end
end

function M.sync(window)
  local state_key = window_key(window)
  local state = wezterm.GLOBAL[state_key]
  if not state then
    return
  end
  local active_tab = window:active_tab()
  if state.open then
    if active_tab then
      sync_tab(window, state, active_tab, true)
    end
    return
  end

  local has_sidebars = false
  for _, tab in ipairs(window:mux_window():tabs()) do
    local tab_id = tab:tab_id()
    sync_tab(window, state, tab, active_tab and tab_id == active_tab:tab_id())
    has_sidebars = has_sidebars or state.tabs[tostring(tab_id)] ~= nil
  end
  if not state.open and not has_sidebars then
    wezterm.GLOBAL[state_key] = nil
  end
end

function M.toggle(window)
  local state_key = window_key(window)
  if not wezterm.GLOBAL[state_key] then
    wezterm.GLOBAL[state_key] = { tabs = {} }
  end
  local state = wezterm.GLOBAL[state_key]
  state.open = not state.open
  state.active_tab = nil
  if state.open then
    refresh()
  end
  M.sync(window)
end

local function jump(window, agent)
  local pane = window:active_pane()
  local tmux_pane = pane:get_user_vars().tmux_pane
  if not source.jump(window, agent) then
    return false
  end
  local target = agent.location.pane
  if pane:pane_id() ~= target or tmux_pane ~= agent.tmux_pane then
    mark_read(agent.id)
  end
  -- The tmux pane update can arrive after WezTerm focuses the target.
  data.active, data.focused_pane = agent.id, target
  data.tmux_pane = wezterm.mux.get_pane(target):get_user_vars().tmux_pane
  return true
end

local function jump_from_list(window, agent)
  data.help_first = nil
  data.notice = nil
  data.selected = agent.id
  local ok, jumped = pcall(jump, window, agent)
  if not (ok and jumped) then
    data.notice = agent.location and "Jump failed" or no_client
  end
  redraw(window)
  return ok and jumped
end

local function handle_input(window, entry, input)
  local delta = moves[input]
  if input == "?" or data.help_first then
    if not data.help_first then
      data.help_first = 1
    elseif input == "?" or input == "q" then
      data.help_first = nil
    elseif delta then
      data.help_first = (entry.help_top or data.help_first) + delta
    else
      return
    end
    redraw(window)
    return
  end
  if input == "q" then
    M.toggle(window)
    return true
  end
  if input == "D" then
    data.grouped = not data.grouped
    view.sort_agents(data.agents or {}, data.grouped)
    data.notice = nil
    redraw(window)
    return
  end

  local clicked_row = input:match("^\27%[<0;%d+;(%d+)M$")
  local number = input:match("^[1-9]$") and tonumber(input)
  local should_jump = clicked_row or input == "\r"
  if not (number or delta or should_jump or input == "p") then
    return
  end
  local id = data.selected
  if clicked_row then
    id = entry.hits and entry.hits[tonumber(clicked_row)]
  end
  local agents = data.agents or {}
  local selected_index = number or agent_index(agents, id)
  local agent = agents[selected_index]
  if not agent then
    return
  end
  if should_jump then
    local jumped = jump_from_list(window, agent)
    if not jumped then
      refresh()
    end
    return jumped
  end
  data.notice = nil
  if number then
    data.selected = agent.id
  elseif delta then
    data.selected = agents[math.max(1, math.min(#agents, selected_index + delta))].id
  else
    local ok, starred = pcall(source.toggle_star, agent)
    if ok then
      local changes = pins_during_scan or {}
      changes[agent.pin_key] = starred
      apply_stars(data.agents, changes)
      view.sort_agents(data.agents, data.grouped)
    else
      data.notice = "Pin failed"
    end
  end
  redraw(window)
end

function M.jump_to_number(window, number)
  if live_entry(window, window:active_tab()) then
    local agent = data.agents and data.agents[number]
    return agent and jump_from_list(window, agent)
  end

  pcall(function()
    local agents = source.scan()
    view.sort_agents(agents, data.grouped)
    local agent = agents[number]
    if agent then
      update_alert(agent)
      jump(window, agent)
    end
  end)
end

local function update_status(window, pane)
  local state = wezterm.GLOBAL[window_key(window)]
  if not state then
    return
  end
  local tab = window:active_tab()
  local tab_id = tab and tab:tab_id()
  local entry = state.open and tab_id == state.active_tab and state.tabs[tostring(tab_id)]
  local sidebar = entry and entry.pane and not entry.sent and wezterm.mux.get_pane(entry.pane)
  -- Moving a split divider doesn't emit window-resized.
  local size = sidebar and sidebar:get_dimensions()
  if not size or size.cols ~= entry.cols or size.viewport_rows ~= entry.rows then
    M.sync(window)
  elseif pane:pane_id() ~= data.focused_pane and follow(window, entry) then
    redraw(window)
  end
end

function M.setup()
  wezterm.on("user-var-changed", function(window, pane, name, value)
    if name == "tmux_pane" then
      if follow(window, live_entry(window, window:active_tab())) then
        redraw(window)
      end
      return
    end
    if name == "agent_sidebar" and value == "1" then
      M.sync(window)
      return
    end
    if name ~= "agent_sidebar_input" then
      return
    end
    local entry = live_entry(window, pane:tab())
    if not entry or entry.pane ~= pane:pane_id() then
      return
    end
    data.focused_pane = entry.pane

    -- A PTY read can contain several keys or part of a mouse report.
    local buffer = (entry.partial or "") .. value
    entry.partial = nil
    while #buffer > 0 do
      local event = buffer:match("^\27%[[0-?]*[ -/]*[@-~]")
      if not event and (buffer == "\27" or buffer:match("^\27%[[0-?]*[ -/]*$")) then
        entry.partial = buffer
        return
      end
      event = event or buffer:sub(1, 1)
      if handle_input(window, entry, event) then
        return
      end
      buffer = buffer:sub(#event + 1)
    end
  end)
  wezterm.on("update-status", update_status)
  wezterm.on("window-resized", M.sync)
  wezterm.on("window-config-reloaded", M.sync)
end

return M
