local wezterm = require("wezterm")

local M = {}
local pin_prefix = "agent_sidebar_pin_"

local function shell_quote(value)
  return "'" .. value:gsub("'", "'\\''") .. "'"
end

local function read_file(path)
  local file = assert(io.open(path, "r"))
  local content = file:read("*a")
  file:close()
  return content
end

local scan_command = "exec sh -ec " .. shell_quote(read_file(wezterm.config_dir .. "/agent_sidebar/scan_tmux.sh"))

local function run_shell(host, command)
  command = "set -e\nunset TMUX\n" .. command
  local args
  if host.socket then
    -- Never fall back to a new connection when the foreground SSH session ends.
    args = { "ssh", "-T", "-F", "/dev/null", "-S", host.socket, "-oProxyCommand=false", "--", host.name, command }
  else
    args = { os.getenv("SHELL") or "/bin/sh", "-lc", command }
  end
  local ok, output, err = wezterm.run_child_process(args)
  if not ok then
    error(err, 0)
  end
  return output
end

local function ssh_sockets()
  local _, output = wezterm.run_child_process({ "lsof", "-nP", "-a", "-c", "/^ssh$/", "-U", "-Fpdn" })
  local by_pid, sockets = {}, {}
  local pid, device
  for tag, value in output:gmatch("(.)([^\n]*)\n") do
    if tag == "p" then
      pid = tonumber(value)
    elseif tag == "d" then
      device = value
    elseif tag == "n" and value:sub(1, 2) == "->" then
      by_pid[pid] = value:sub(3)
    elseif tag == "n" then
      -- macOS reports the master's original cm-%C.<random> name before rename.
      sockets[device] = value:match("^(.+/cm%-%x+)")
    end
  end
  for client, peer in pairs(by_pid) do
    by_pid[client] = sockets[peer]
  end
  return by_pid
end

local function hosts()
  local local_host = { name = "local", prefix = "local:", panes = {} }
  local result, by_socket = { local_host }, {}
  local sockets

  local function add_pane(pane)
    local vars = pane:get_user_vars()
    if vars.agent_sidebar == "1" then
      return
    end
    local host = local_host
    local hostname = pane:get_title():match("^ .* @(.+)$")
    local tty
    if hostname then
      sockets = sockets or ssh_sockets()
      local process = pane:get_foreground_process_info()
      local socket = process and sockets[process.pid]
      if not socket then
        return
      end
      host = by_socket[socket]
      if not host then
        local name = (process.argv[2] or ""):match("^[^-].*") or hostname
        host = { name = name, socket = socket, prefix = socket .. ":", panes = {} }
        by_socket[socket] = host
        table.insert(result, host)
      end
      tty = vars.tmux_tty
    else
      tty = pane:get_tty_name()
    end
    table.insert(host.panes, { pane = pane:pane_id(), client = tty })
  end

  for _, window in ipairs(wezterm.mux.all_windows()) do
    for _, tab in ipairs(window:tabs()) do
      for _, pane in ipairs(tab:panes()) do
        add_pane(pane)
      end
    end
  end
  return result
end

local function add_agent(agents, host, agent)
  agent.id = host.prefix .. (agent.tmux_pane or "pane:" .. agent.location.pane)
  agent.host = host
  agent.order = #agents + 1
  agent.pin_key = host.prefix .. agent.owner_key
  agent.detail_key = host.prefix .. agent.cwd
  agent.path = agent.cwd
  local home = host.home
  if home and home ~= "" and (agent.cwd == home or agent.cwd:sub(1, #home + 1) == home .. "/") then
    agent.path = "~" .. agent.cwd:sub(#home + 1)
  end
  table.insert(agents, agent)
  return agent.id
end

local providers = { codex = "codex", antigravity = "agy", claude = "claude" }

local function find_agent(process)
  if not process then
    return
  end
  local name = (process.executable or ""):match("[^/]+$") or process.name
  if name == "ssh" or name == "tmux" then
    return
  end
  local provider = providers[name] or providers[process.name]
  if provider then
    return process, provider
  end
  for _, child in pairs(process.children or {}) do
    local agent, kind = find_agent(child)
    if agent then
      return agent, kind
    end
  end
end

local function local_agent(target)
  local pane = wezterm.mux.get_pane(target.pane)
  local process, provider = find_agent(pane and pane:get_foreground_process_info())
  if not process then
    return
  end
  local cwd = pane:get_current_working_dir()
  if type(cwd) == "string" and cwd:match("^file:") then
    cwd = wezterm.url.parse(cwd)
  end
  local path = type(cwd) == "string" and cwd or (cwd and cwd.file_path) or process.cwd or ""
  return {
    location = target,
    provider = provider,
    title = pane:get_title(),
    cwd = path:gsub("^(.+)/$", "%1"),
    owner_key = process.pid .. ":" .. (process.start_time or target.pane),
    state = "",
  }
end

local function parse_agents(host, output, agents, agent_ids)
  local session_by_tty, agent_rows = {}, {}
  for line in output:gmatch("[^\n]+") do
    local fields = {}
    for value in (line .. "\t"):gmatch("(.-)\t") do
      table.insert(fields, value)
    end
    if fields[1] == "home" then
      host.home = fields[2]
      host.has_starship = fields[3] ~= ""
    elseif fields[1] == "client" then
      session_by_tty[fields[2]] = fields[3]
    elseif fields[1]:match("^%%%d+$") and #fields >= 6 then
      table.insert(agent_rows, fields)
    end
  end

  local by_session, first = {}, nil
  local direct = {}
  local ids = {}
  for _, target in ipairs(host.panes) do
    local session = session_by_tty[target.client]
    if session then
      -- Clients on the same tmux server share its pane IDs.
      agent_ids[target.pane] = ids
      by_session[session] = by_session[session] or target
      first = first or target
    elseif not host.socket then
      local agent = local_agent(target)
      if agent then
        table.insert(direct, agent)
      end
    end
  end
  if first then
    for _, row in ipairs(agent_rows) do
      local pane_id, session_id, provider, title = row[1], row[2], row[3], row[4]
      local cwd, owner_key, state = row[5], row[6], row[7]
      ids[pane_id] = add_agent(agents, host, {
        tmux_pane = pane_id,
        location = by_session[session_id] or first,
        provider = provider,
        title = title,
        state = state,
        cwd = cwd,
        owner_key = owner_key,
      })
    end
  end
  for _, agent in ipairs(direct) do
    agent_ids[agent.location.pane] = { direct = add_agent(agents, host, agent) }
  end
end

function M.scan()
  local agents, agent_ids = {}, {}
  for _, host in ipairs(hosts()) do
    local ok, output = pcall(run_shell, host, scan_command)
    if ok then
      parse_agents(host, output, agents, agent_ids)
    elseif not host.socket then
      error(output)
    end
  end
  for _, agent in ipairs(agents) do
    agent.starred = agent.owner_key ~= "" and wezterm.GLOBAL[pin_prefix .. agent.pin_key] == true
  end
  return agents, agent_ids
end

function M.current(pane, agent_ids)
  if pane then
    local ids = agent_ids[pane:pane_id()]
    local subpane = pane:get_user_vars().tmux_pane
    return ids and (ids.direct or ids[subpane]), subpane
  end
end

local function parse_git(head, status)
  local function parse(output)
    local text = output:gsub("\27%[[%d;:]*m", ""):match("^%s*(.-)%s*$")
    local style = output:match("^%s*\27%[([%d;:]+)m")
    return text, style
  end
  local name, head_style = parse(head)
  if name ~= "" then
    local state, status_style = parse(status)
    return { head = name, head_style = head_style, status = state, status_style = status_style }
  end
end

local function parse_details(directory, head, status)
  local output = directory:match("^%s*(.-)%s*$")
  local segments, start, style = {}, 1, "0"
  for first, sgr, after in output:gmatch("()\27%[([%d;:]*)m()") do
    if first > start then
      table.insert(segments, { output:sub(start, first - 1), style })
    end
    style = (sgr == "" or sgr == "0") and "0" or style .. ";" .. sgr
    start = after
  end
  if start <= #output then
    table.insert(segments, { output:sub(start), style })
  end
  return { directory = segments[1] and segments or nil, git = parse_git(head, status) }
end

local function read_details(host, paths)
  return run_shell(host, "set +e\nfor dir in " .. table.concat(paths, " ") .. [=[; do
    directory=$(starship module directory --path "$dir" --logical-path "$dir")
    head=$(starship module git_branch --path "$dir")
    if [ -z "$head" ]; then
      head=$(starship module git_commit --path "$dir")
    fi
    state=
    if [ -n "$head" ]; then
      state=$(starship module git_status --path "$dir")
    fi
    printf '%s\0%s\0%s\0%s\0' "$dir" "$directory" "$head" "$state"
  done]=])
end

function M.details(agents, cache)
  local details, pending = {}, {}
  local now = os.time()
  for _, agent in ipairs(agents) do
    local host, key = agent.host, agent.detail_key
    if host.has_starship and agent.cwd ~= "" and not details[key] then
      local cached = cache[key] or {}
      details[key] = cached
      if now >= (cached.expires_at or 0) then
        pending[host] = pending[host] or {}
        table.insert(pending[host], shell_quote(agent.cwd))
      end
    end
  end
  local updated = false
  for host, paths in pairs(pending) do
    local ok, output = pcall(read_details, host, paths)
    if ok then
      for cwd, directory, head, status in output:gmatch("(.-)%z(.-)%z(.-)%z(.-)%z") do
        local item = parse_details(directory, head, status)
        item.expires_at = os.time() + 30
        details[host.prefix .. cwd] = item
        updated = true
      end
    end
  end
  return details, updated
end

function M.jump(window, agent)
  local target = agent.location
  local pane = wezterm.mux.get_pane(target.pane)
  if not pane then
    return false
  end
  local changed = window:active_pane():pane_id() ~= target.pane
  if agent.tmux_pane then
    changed = changed or pane:get_user_vars().tmux_pane ~= agent.tmux_pane
    run_shell(
      agent.host,
      "tmux switch-client -c " .. shell_quote(target.client) .. " -t " .. shell_quote(agent.tmux_pane)
    )
  else
    local live = local_agent(target)
    if not live or live.owner_key ~= agent.owner_key then
      return false
    end
  end
  local target_window = pane:window()
  local other_window = window:window_id() ~= target_window:window_id()
  if other_window then
    wezterm.mux.set_active_workspace(target_window:get_workspace())
  end
  pane:activate()
  if other_window then
    target_window:gui_window():focus()
  end
  return true, changed, pane:get_user_vars().tmux_pane
end

function M.toggle_star(agent)
  assert(agent.owner_key ~= "")
  local key = pin_prefix .. agent.pin_key
  local starred = not wezterm.GLOBAL[key]
  wezterm.GLOBAL[key] = starred or nil
  return starred
end

return M
