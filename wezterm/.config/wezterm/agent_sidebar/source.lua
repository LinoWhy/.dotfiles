local wezterm = require("wezterm")

local M = {}
local scan_command = [=[
printf 'home\t%s\t%s\n' "$HOME" "$(command -v starship)"
tmux -u list-clients -F 'client	#{client_tty}	#{session_id}'
"$HOME/.config/tmux/scripts/agents/list"
]=]

local function shell_quote(value)
  return "'" .. value:gsub("'", "'\\''") .. "'"
end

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
  local local_host = { name = "local", panes = {} }
  local result, by_socket = { local_host }, {}
  local sockets

  local function add_pane(pane)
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
        local name = process.argv[2]:match("^[^-].*") or hostname
        host = { name = name, socket = socket, panes = {} }
        by_socket[socket] = host
        table.insert(result, host)
      end
      tty = pane:get_user_vars().tmux_tty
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

local function parse_agents(host, output, agents, agent_ids)
  host.prefix = (host.socket or "local") .. ":"
  local home, session_by_tty, agent_rows = nil, {}, {}
  for line in output:gmatch("[^\n]+") do
    local fields = {}
    for value in (line .. "\t"):gmatch("(.-)\t") do
      table.insert(fields, value)
    end
    if fields[1] == "home" then
      home = fields[2]
      host.has_starship = fields[3] ~= ""
    elseif fields[1] == "client" then
      session_by_tty[fields[2]] = fields[3]
    elseif fields[1]:match("^%%%d+$") and #fields >= 7 then
      table.insert(agent_rows, fields)
    end
  end

  local by_session, first = {}, nil
  local ids = {}
  for _, target in ipairs(host.panes) do
    local session = session_by_tty[target.client]
    if session then
      -- Clients on the same tmux server share its pane IDs.
      agent_ids[target.pane] = ids
      by_session[session] = by_session[session] or target
      first = first or target
    end
  end
  for _, row in ipairs(agent_rows) do
    local pane_id, session_id, provider, title, cwd, owner_key, saved_key, state = table.unpack(row)
    local display_path = cwd
    if cwd == home or cwd:sub(1, #home + 1) == home .. "/" then
      display_path = "~" .. cwd:sub(#home + 1)
    end
    ids[pane_id] = host.prefix .. pane_id
    table.insert(agents, {
      id = ids[pane_id],
      order = #agents + 1,
      host = host,
      tmux_pane = pane_id,
      location = by_session[session_id] or first,
      provider = provider,
      title = title,
      state = state,
      cwd = cwd,
      path = display_path,
      detail_key = host.prefix .. cwd,
      pin_key = host.prefix .. owner_key,
      owner_key = owner_key,
      starred = owner_key ~= "" and saved_key == owner_key,
    })
  end
end

function M.scan()
  local agents, agent_ids = {}, {}
  for _, host in ipairs(hosts()) do
    local ok, output = pcall(run_shell, host, scan_command)
    if ok then
      parse_agents(host, output, agents, agent_ids)
    elseif not host.socket
      and not output:match("^no server running on ")
      and not output:match("^error connecting to .+ %(No such file or directory%)")
    then
      error(output)
    end
  end
  return agents, agent_ids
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
  if not target then
    return false
  end
  local pane = wezterm.mux.get_pane(target.pane)
  if not pane then
    return false
  end
  run_shell(agent.host, "tmux switch-client -c " .. shell_quote(target.client) .. " -t " .. shell_quote(agent.tmux_pane))
  local target_window = pane:window()
  local other_window = window:window_id() ~= target_window:window_id()
  if other_window then
    wezterm.mux.set_active_workspace(target_window:get_workspace())
  end
  pane:activate()
  if other_window then
    target_window:gui_window():focus()
  end
  return true
end

function M.toggle_star(agent)
  assert(agent.owner_key ~= "")
  local result = run_shell(agent.host, ([=[
pane=%s
key=%s
if [ "$(tmux display-message -p -t "$pane" '#{@agent_picker_starred}')" = "$key" ]; then
    tmux set-option -p -t "$pane" -u @agent_picker_starred
    echo 0
else
    tmux set-option -p -t "$pane" @agent_picker_starred "$key"
    echo 1
fi
]=]):format(shell_quote(agent.tmux_pane), shell_quote(agent.owner_key)))
  return result == "1\n"
end

return M
