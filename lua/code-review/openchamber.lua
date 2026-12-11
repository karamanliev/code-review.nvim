local M = {}

local git = require("code-review.git")

local targets = {}
local busy = false

---@param message string
local function fail(message)
  -- A failed send may mean the remembered session is gone, so ask again next time
  if busy then
    targets = {}
  end
  busy = false
  vim.notify("OpenChamber: " .. message, vim.log.levels.ERROR)
end

--- Run an `openchamber session` command and decode its JSON output
---@param args string[]
---@param callback fun(data: table)
local function run(args, callback)
  local cmd = vim.list_extend({ "openchamber", "session" }, args)
  table.insert(cmd, "--json")

  local ok, err = pcall(
    vim.system,
    cmd,
    { text = true, timeout = 30000 },
    vim.schedule_wrap(function(result)
      if result.code ~= 0 then
        local output = vim.trim(result.stderr or "")
        if output == "" then
          output = vim.trim(result.stdout or "")
        end
        return fail(output ~= "" and output or ("command exited with code " .. result.code))
      end

      local decoded, data = pcall(vim.json.decode, result.stdout)
      if not decoded or type(data) ~= "table" then
        return fail("could not read the command output")
      end
      callback(data)
    end)
  )

  if not ok then
    fail(tostring(err))
  end
end

--- List recent sessions of a directory, or of every directory when it has none
---@param directory string
---@param callback fun(sessions: table[], everywhere: boolean)
local function list_sessions(directory, callback)
  run({ "list", "--dir", directory, "--limit", "10" }, function(data)
    if data.sessions and #data.sessions > 0 then
      return callback(data.sessions, false)
    end
    run({ "list", "--limit", "10" }, function(all)
      callback(all.sessions or {}, true)
    end)
  end)
end

---@return string directory Git root of the current directory, or the directory itself
local function current_directory()
  local cwd = vim.fn.getcwd()
  return git.get_git_root(cwd) or cwd
end

--- Ask which of the sessions to use and remember the answer for the directory
---@param directory string
---@param sessions table[]
---@param everywhere boolean Whether the sessions come from every directory
---@param callback fun(session: table?)
local function choose(directory, sessions, everywhere, callback)
  vim.ui.select(sessions, {
    prompt = "Send to session:",
    format_item = function(session)
      local title = session.title or session.id
      if everywhere then
        return string.format("%s (%s)", title, vim.fn.fnamemodify(session.directory, ":t"))
      end
      return title
    end,
  }, function(session)
    if session then
      targets[directory] = session
    end
    callback(session)
  end)
end

--- The remembered session of the current directory
---@return table?
function M.target()
  return targets[current_directory()]
end

--- Forget every remembered session
function M.reset()
  targets = {}
  busy = false
end

--- Pick the session that later sends go to
function M.pick()
  local directory = current_directory()
  list_sessions(directory, function(sessions, everywhere)
    if #sessions == 0 then
      return fail("no sessions found")
    end
    choose(directory, sessions, everywhere, function() end)
  end)
end

--- Send the text to the remembered session, asking for one when there is none
---@param text string Prompt to send
---@param on_sent fun() Called after OpenChamber accepted the prompt
function M.send(text, on_sent)
  if busy then
    vim.notify("OpenChamber: a send is already in progress", vim.log.levels.WARN)
    return
  end
  busy = true

  local directory = current_directory()
  local function deliver(session)
    if not session then
      busy = false
      return
    end

    run({ "send", "--session", session.id, "--dir", session.directory, "--prompt", text }, function()
      busy = false
      on_sent()
      vim.notify("Sent to " .. (session.title or session.id))
    end)
  end

  if targets[directory] then
    return deliver(targets[directory])
  end

  list_sessions(directory, function(sessions, everywhere)
    if #sessions == 0 then
      return fail("no sessions found")
    end
    if #sessions == 1 and not everywhere then
      targets[directory] = sessions[1]
      return deliver(sessions[1])
    end
    choose(directory, sessions, everywhere, deliver)
  end)
end

return M
