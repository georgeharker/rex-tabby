-- rex_tabby: Rex tab and window actions.
-- https://github.com/georgeharker/rex-tabby
--
-- Actions:
--   tab_new_after            New Tab After Current: a new tab right after the current one, in the
--                            current pane's working directory (Rex appends new tabs at the end).
--   window_new_pick_session  New Window with Session…: pick a session (or New Session) and open it
--                            in a new app window. session_id=<id> skips the picker.
--   tab_new_after_place      internal second step of tab_new_after.
--
-- opts.log          file a failed window_new_pick_session run appends to
--                   (default /tmp/rex-tabby.log)
-- opts.focus_delay  seconds to wait for the new window to take focus (default 0.5)
-- opts.rex          the rex executable (default: the running Rex server's own binary)
--
-- window_new_pick_session needs Remote Control on, in the app's Settings under General.

local M = {}

-- New tab placed directly after the current one (instead of at the end),
-- starting in the current pane's working directory.
local TERMINAL = "com.superlogical.terminal"

local function current_cwd(block_id)
  if not block_id then return nil end
  local r = rex.block.call(TERMINAL, "pwd", { block_id = block_id })
  if r and r.pwd then
    -- OSC 7 reports a file:// URL; strip scheme/host and decode %XX.
    local p = r.pwd:gsub("^file://[^/]*", "")
    return (p:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
  end
  local p = rex.block.call(TERMINAL, "process", { block_id = block_id })
  if p then
    return (p.foreground and p.foreground.cwd)
        or (p.ancestors and p.ancestors[1] and p.ancestors[1].cwd)
  end
end

-- New app window showing a session picked from a list (client.window.new opens a
-- window on the current session).
--
-- Actions queued from a config action apply to the window the action ran in, so
-- queueing client.window.new then session.select there would switch the ORIGINAL
-- window. Instead a detached `rex -C <app> do` process queues them; from there
-- they apply to the focused window, which is the new one once it opens.
--
-- Why not in-process (checked on Rex 1.0.1): config actions get no rex.after or
-- rex.sleep, and calling client.perform on the app from inside an action the app
-- is running deadlocks (the app answers requests one at a time) until it times out.

-- The rex CLI. Actions run with a bare PATH, but the server that runs them is the
-- rex binary itself, so ask for the parent's executable (looked up once).
local rex_cli_path
local function rex_cli(opts)
  if opts.rex then return opts.rex end
  if not rex_cli_path then
    local r = rex.exec{ "/bin/sh", "-c", 'ps -o comm= -p "$PPID"' }
    rex_cli_path = r and r.ok and r.stdout:gsub("%s+$", "") or nil
    if not rex_cli_path or rex_cli_path == "" then
      rex_cli_path = nil
      error("can't find the rex binary; set opts.rex", 0)
    end
  end
  return rex_cli_path
end

-- The detached process's output is seen by nothing, so a failing run (the CLI
-- can't connect, Remote Control is off, the script errors) appends its output to
-- the log, with the time. Successful runs log nothing.
-- Runs "$@" and, if it fails, appends a timestamped line with its output to $1.
local LOG_ON_FAIL = [[
log=$1; shift
out=$("$@" 2>&1) || printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$out" >> "$log"
]]

local PICK_OPEN_LUA = [[
rex.client.queue("client.window.new")
rex.sleep(rex.args.delay) -- let the new window open and take focus
if rex.args.choice == "__new__" then
  rex.client.queue("session.new")
else
  rex.client.queue("session.select", { session_id = rex.args.choice })
end
]]

function M.setup(opts)
  opts = opts or {}
  local log = opts.log or "/tmp/rex-tabby.log"
  local delay = opts.focus_delay or 0.5

  rex.action{
    name  = "tab_new_after",
    title = "New Tab After Current",
    category = "Tabs",
    run   = function(ctx)
      local view, err = rex.session.view{}
      if not view then error(err, 0) end

      -- The current window: the one holding the focused block, else the active one.
      local cur = view.active_window_id
      if ctx.block_id then
        local b = rex.session.describe_block{ block_id = ctx.block_id }
        if b and b.block and b.block.window_id then cur = b.block.window_id end
      end

      -- The window that follows it (nil if it's last).
      local next_id
      for i, w in ipairs(view.windows or {}) do
        if w.window_id == cur then
          next_id = view.windows[i + 1] and view.windows[i + 1].window_id
          break
        end
      end

      local w, err2 = rex.session.new_window{
        layout = rex.layout.block{
          flavor  = TERMINAL .. ".shell",
          options = { cwd = current_cwd(ctx.block_id) },
        },
      }
      if not w then error(err2, 0) end

      -- New windows are appended. The app hears about this one only after the
      -- action returns, and ignores a move or select it gets before that: a move
      -- leaves its tab bar one place off, a select is dropped. So hand both to a
      -- second action, queued to run once this one has returned.
      rex.session.focus_window{ window_id = w.window_id }
      rex.client.queue("tab_new_after_place",
        { window_id = w.window_id, before = next_id, session_id = ctx.session_id })
      return { window_id = w.window_id }
    end,
  }

  -- Second half of tab_new_after: move the new window in front of `before`, then
  -- show it. Config actions can't wait (no rex.sleep, and rex.on handlers in
  -- init.lua don't run yet), so each queued step is the delay.
  rex.action{
    name  = "tab_new_after_place",
    title = "Place New Tab (internal)",
    category = "Tabs",
    args  = { window_id = "string", before = "string?", session_id = "string?" },
    run   = function(_, args)
      if args.before then
        local _, err = rex.session.move_window{
          window_id = args.window_id, before_window_id = args.before,
        }
        if err ~= nil then error(err, 0) end
      end
      -- Queued from here, the select reaches the app a round trip later, after
      -- it has heard about the new window.
      if args.session_id then
        rex.client.queue("session.select", { session_id = args.session_id, window_id = args.window_id })
      end
    end,
  }

  rex.action{
    name  = "window_new_pick_session",
    title = "New Window with Session…",
    category = "Windows",
    args  = { session_id = "string?" },
    run   = function(ctx, args)
      -- The app to open the window in: the client that ran this, else the first app.
      local app
      local clients = rex.call("client.list", {})
      for _, c in ipairs(clients and clients.clients or {}) do
        if c.info and c.info.kind == "app" then
          if c.client_id == ctx.client_id or app == nil then app = c.client_id end
        end
      end
      if not app then error("no Rex app to open a window in", 0) end

      local choice = args and args.session_id
      if not choice then
        local list, err = rex.call("session.list")
        if not list then error(err, 0) end

        local items = {}
        for _, s in ipairs(list.sessions or {}) do
          items[#items + 1] = {
            id     = s.session_id,
            title  = s.label or s.session_id:sub(-6),
            icon   = "terminal",
            detail = (s.session_id == ctx.session_id) and "current" or nil,
          }
        end
        items[#items + 1] = { id = "__new__", title = "New Session", icon = "plus" }

        choice = rex.ui.pick{ title = "Open in New Window", items = items }
        if not choice then return end
      end

      local _, xerr = rex.exec.start(
        { "/bin/sh", "-c", LOG_ON_FAIL, "sh", log,
          rex_cli(opts), "-C", app, "do", "-e", PICK_OPEN_LUA,
          "--args", rex.json.encode({ choice = choice, delay = delay }) },
        { detach = true, stdout = false, stderr = false })
      if xerr ~= nil then error("window_new_pick_session: " .. tostring(xerr), 0) end
    end,
  }
end

return M
