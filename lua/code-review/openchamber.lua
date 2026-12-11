local M = {}

local git = require("code-review.git")

local last_session_id
local busy = false

---@param message string
local function fail(message)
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

--- Pick a session and send it the text
---@param text string Prompt to send
---@param on_sent fun() Called after OpenChamber accepted the prompt
function M.send(text, on_sent)
  if busy then
    vim.notify("OpenChamber: a send is already in progress", vim.log.levels.WARN)
    return
  end
  busy = true

  local cwd = vim.fn.getcwd()
  list_sessions(git.get_git_root(cwd) or cwd, function(sessions, everywhere)
    if #sessions == 0 then
      return fail("no sessions found")
    end

    for index, session in ipairs(sessions) do
      if session.id == last_session_id then
        table.insert(sessions, 1, table.remove(sessions, index))
        break
      end
    end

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
      if not session then
        busy = false
        return
      end

      run({ "send", "--session", session.id, "--dir", session.directory, "--prompt", text }, function()
        busy = false
        last_session_id = session.id
        on_sent()
        vim.notify("Sent to " .. (session.title or session.id))
      end)
    end)
  end)
end

return M
