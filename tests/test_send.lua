local cr = require("code-review")
local state = require("code-review.state")
local formatter = require("code-review.formatter")
local original = {}
local comments, deleted, commands, replies, selected, notifications

local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      require("code-review.openchamber").reset()
      original.get_comments = state.get_comments
      original.delete_comment = state.delete_comment
      original.system = vim.system
      original.select = vim.ui.select
      original.notify = vim.notify
      comments = {
        { id = "one", file = "a.lua", line_start = 1, line_end = 1, comment = "First", context_lines = { "a" } },
        { id = "two", file = "b.lua", line_start = 2, line_end = 2, comment = "Second", context_lines = { "b" } },
      }
      deleted, commands, replies, selected, notifications = {}, {}, {}, nil, {}
      state.get_comments = function()
        return comments
      end
      state.delete_comment = function(id)
        table.insert(deleted, id)
        return true
      end
      vim.system = function(cmd, _, on_exit)
        table.insert(commands, cmd)
        on_exit(table.remove(replies, 1))
      end
      vim.ui.select = function(items, opts, callback)
        selected = { items = items, opts = opts, callback = callback }
      end
      vim.notify = function(message, level)
        table.insert(notifications, { message = message, level = level })
      end
    end,
    post_case = function()
      state.get_comments = original.get_comments
      state.delete_comment = original.delete_comment
      vim.system = original.system
      vim.ui.select = original.select
      vim.notify = original.notify
    end,
  },
})

local function reply(data)
  return { code = 0, stdout = vim.json.encode(data), stderr = "" }
end

local function flush()
  vim.wait(50)
end

local session = { id = "ses_1", title = "Review", directory = "/repo" }
local other = { id = "ses_2", title = "Other", directory = "/repo" }

T["sends every comment to the picked session and removes them"] = function()
  replies = { reply({ sessions = { session, other } }), reply({}) }
  cr.send()
  flush()
  selected.callback(selected.items[1])
  flush()
  MiniTest.expect.equality(commands[2], {
    "openchamber",
    "session",
    "send",
    "--session",
    "ses_1",
    "--dir",
    "/repo",
    "--prompt",
    formatter.format(comments),
    "--json",
  })
  MiniTest.expect.equality(deleted, { "one", "two" })
end

T["keeps comments and forgets the session when sending fails"] = function()
  replies = { reply({ sessions = { session, other } }), { code = 1, stdout = "", stderr = "Error: nope" } }
  cr.send()
  flush()
  selected.callback(selected.items[1])
  flush()
  MiniTest.expect.equality(deleted, {})
  MiniTest.expect.equality(notifications[1].level, vim.log.levels.ERROR)
  MiniTest.expect.equality(require("code-review.openchamber").target(), nil)
end

T["asks for the session only once"] = function()
  replies = { reply({ sessions = { session, other } }), reply({}), reply({}) }
  cr.send()
  flush()
  selected.callback(other)
  flush()
  selected = nil
  cr.send()
  flush()
  MiniTest.expect.equality(selected, nil)
  MiniTest.expect.equality(commands[3][3], "send")
  MiniTest.expect.equality(commands[3][5], "ses_2")
end

T["does not ask when the directory has one session"] = function()
  replies = { reply({ sessions = { session } }), reply({}) }
  cr.send()
  flush()
  flush()
  MiniTest.expect.equality(selected, nil)
  MiniTest.expect.equality(deleted, { "one", "two" })
end

T["sends a new comment as soon as it is submitted"] = function()
  local ui = require("code-review.ui")
  local show_input, get_comments, delete_comment = ui.show_comment_input, state.get_comments, state.delete_comment
  state.get_comments, state.delete_comment = original.get_comments, original.delete_comment
  ui.show_comment_input = function(callback)
    callback("Right away")
  end
  require("code-review").setup({})
  state.clear()
  replies = { reply({ sessions = { session } }), reply({}) }

  cr.add_and_send()
  flush()
  flush()

  ui.show_comment_input = show_input
  local left = #state.get_comments()
  state.get_comments, state.delete_comment = get_comments, delete_comment
  MiniTest.expect.equality(commands[2][3], "send")
  MiniTest.expect.equality(commands[2][9]:find("Right away", 1, true) ~= nil, true)
  MiniTest.expect.equality(left, 0)
end

T["falls back to all sessions and allows cancelling"] = function()
  replies = { reply({ sessions = {} }), reply({ sessions = { session } }) }
  cr.send()
  flush()
  MiniTest.expect.equality(selected.opts.format_item(selected.items[1]), "Review (repo)")
  selected.callback(nil)
  MiniTest.expect.equality(#commands, 2)
  MiniTest.expect.equality(deleted, {})
end

return T
