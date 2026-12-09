-- :ObsidianGraph — radial local graph of the current note, drawn in a float.
--
-- Drawing: Graphviz twopi renders a PNG, which is written to the terminal with
-- the iTerm2 inline image protocol (WezTerm) via nvim_ui_send.
-- Redrawing: the terminal pins the image to the cells under the float. Neovim
-- does not know about it and repaints only cells that change, so the image
-- survives while the float stays empty. Anything that repaints those cells
-- (a full redraw, a resize, a message or float on top) erases that part; `r`
-- or VimResized draws it again. To replace or remove an image, the screen is
-- fully redrawn first (:mode), flushed, and only then is the image sent; a
-- second, delayed send covers a TUI that paints the float after the first one.
--
-- Keys (lowercase shrinks, uppercase grows):
--   g/G attraction (ring distance)  d/D depth  s/S node spacing
--   f{hint} open note  r redraw  q close
local Filter = require("plugins.obsidian_graph.filter")
local Graph = require("plugins.obsidian_graph.graph")
local Links = require("plugins.obsidian_graph.links")

local M = {}

local RANKSEP = { default = 1.6, step = 1.25, min = 0.4, max = 6.0 }
local SEPS = { 0, 4, 8, 12, 18, 27, 40, 60 } -- points; 0 keeps the rings exact
local DEPTH = { default = 2, max = 5 }
local REDRAW_RETRY_MS = 200

local config = {
  filter_file = vim.fn.stdpath("config") .. "/obsidian-graph-filter.txt",
  kinds = {}, -- { kind = "vault/relative/folder" }, e.g. { daily = "Output/DailyNotes", input = "Input" }
}

local function notify(msg, level)
  vim.notify("obsidian-graph: " .. msg, level or vim.log.levels.WARN)
end

local function send(data)
  -- Neovim >= 0.10 runs the TUI in a separate process; stdout of this process is not the tty.
  if vim.api.nvim_ui_send then
    vim.api.nvim_ui_send(data)
  else
    vim.fn.chansend(vim.v.stderr, data)
  end
end

local function classify(rel)
  local lower = rel:lower()
  for kind, folder in pairs(config.kinds) do
    if vim.startswith(lower, folder:lower():gsub("/+$", "") .. "/") then
      return kind
    end
  end
  return "note"
end

local function new_view(center, vault, notes, filter)
  local twopi = vim.fn.exepath("twopi")
  if twopi == "" then
    return notify("twopi not found; install graphviz", vim.log.levels.ERROR)
  end
  local base = vim.fn.tempname()
  local v = {
    dot = base .. ".dot", png = base .. ".png",
    ranksep = RANKSEP.default, sep_i = 1, depth = DEPTH.default,
    busy = false, pending = false, closed = false, hints = {},
    origin = vim.api.nvim_get_current_win(),
    buf = vim.api.nvim_create_buf(false, true),
    group = vim.api.nvim_create_augroup("ObsidianGraph", { clear = true }),
  }

  local function float_config()
    local width, height = math.floor(vim.o.columns * 0.8), math.floor(vim.o.lines * 0.8)
    return {
      relative = "editor", style = "minimal", border = "rounded",
      title = (" %s  深さ=%d  引力(環の間隔)=%.2f  間隔=%d "):format(
        vim.fn.fnamemodify(center, ":t:r"), v.depth, v.ranksep, SEPS[v.sep_i]),
      footer = " g/G引力 d/D深さ s/S間隔 f{記号}開く r再描画 q閉 ",
      width = width, height = height,
      row = math.floor((vim.o.lines - height) / 2), col = math.floor((vim.o.columns - width) / 2),
    }
  end

  local function draw()
    if v.closed or not vim.api.nvim_win_is_valid(v.win) then
      return
    end
    local fd = io.open(v.png, "rb")
    if not fd then
      return
    end
    local b64 = vim.base64.encode(fd:read("*a"))
    fd:close()
    local pos = vim.api.nvim_win_get_position(v.win) -- 0-based inner top-left (border excluded)
    send(("\0277\027[%d;%dH\027]1337;File=inline=1;width=%d;height=%d;preserveAspectRatio=1:%s\a\0278"):format(
      pos[1] + 1, pos[2] + 1, vim.api.nvim_win_get_width(v.win), vim.api.nvim_win_get_height(v.win), b64))
  end

  local function repaint()
    vim.cmd("mode")
    vim.schedule(function()
      vim.cmd("redraw")
      draw()
    end)
    vim.defer_fn(draw, REDRAW_RETRY_MS)
  end

  local function render()
    if v.closed then
      return
    end
    if v.busy then
      v.pending = true
      return
    end
    v.busy = true
    vim.api.nvim_win_set_config(v.win, float_config())
    local g = Graph.build({ notes = notes, vault = vault, center = center, depth = v.depth, filter = filter, classify = classify })
    v.hints, v.hint_len = {}, g.nodes[1] and #g.nodes[1].hint or 1
    for _, node in ipairs(g.nodes) do
      if node.hint then
        v.hints[node.hint] = node
      end
    end
    local font = vim.fn.has("mac") == 1 and "Hiragino Sans" or "Droid Sans Fallback"
    vim.fn.writefile(vim.split(Graph.to_dot(g, { font = font, ranksep = v.ranksep, sep = SEPS[v.sep_i] }), "\n"), v.dot)
    vim.system({ twopi, "-Tpng", v.dot, "-o", v.png }, {}, vim.schedule_wrap(function(obj)
      v.busy = false
      if v.closed then
        return
      elseif v.pending then
        v.pending = false
        return render()
      end
      if obj.code ~= 0 then
        return notify("twopi failed: " .. (obj.stderr or ""), vim.log.levels.ERROR)
      end
      repaint()
    end))
  end

  local function close()
    if v.closed then
      return
    end
    v.closed = true
    pcall(vim.api.nvim_del_augroup_by_id, v.group)
    -- Also reached from WinClosed, while the window is already closing
    pcall(vim.api.nvim_win_close, v.win, true)
    vim.fn.delete(v.dot)
    vim.fn.delete(v.png)
    vim.cmd("mode")
  end

  local function open_hint()
    local keys = ""
    for _ = 1, v.hint_len do
      local ok, ch = pcall(vim.fn.getcharstr)
      if not ok or ch == "\27" then
        return
      end
      keys = keys .. ch
    end
    local node = v.hints[keys]
    if not node then
      return notify("no node for hint: " .. keys)
    elseif not node.path then
      return notify("note not created yet: " .. node.label)
    end
    close()
    if vim.api.nvim_win_is_valid(v.origin) then
      vim.api.nvim_set_current_win(v.origin)
    end
    vim.cmd.edit(vim.fn.fnameescape(node.path))
  end

  local function ranksep(factor)
    return function()
      v.ranksep = math.min(RANKSEP.max, math.max(RANKSEP.min, v.ranksep * factor))
      render()
    end
  end
  local function step(field, delta, max)
    return function()
      v[field] = math.min(max, math.max(1, v[field] + delta))
      render()
    end
  end

  v.win = vim.api.nvim_open_win(v.buf, true, float_config())
  vim.bo[v.buf].bufhidden = "wipe"
  for lhs, fn in pairs({
    g = ranksep(1 / RANKSEP.step), G = ranksep(RANKSEP.step),
    d = step("depth", -1, DEPTH.max), D = step("depth", 1, DEPTH.max),
    s = step("sep_i", -1, #SEPS), S = step("sep_i", 1, #SEPS),
    f = open_hint, r = repaint, q = close,
  }) do
    vim.keymap.set("n", lhs, fn, { buffer = v.buf, nowait = true })
  end
  vim.api.nvim_create_autocmd("VimResized", {
    group = v.group,
    callback = function()
      vim.api.nvim_win_set_config(v.win, float_config())
      repaint()
    end,
  })
  vim.api.nvim_create_autocmd("WinClosed", { group = v.group, pattern = tostring(v.win), callback = close, once = true })
  render()
end

-- Index notes plus body tags and links; rescanned whenever the index is rebuilt.
local cache = { built_at = nil, notes = nil, waiters = nil }

local function with_graph_notes(cb)
  local C = require("plugins.obsidian_completion")
  C.with_index(function()
    local index = C._index
    if cache.built_at == index.built_at then
      return cb(cache.notes)
    elseif cache.waiters then
      cache.waiters[#cache.waiters + 1] = cb
      return
    end
    cache.waiters = { cb }
    local vault = C.vault_dir()
    local built_at = index.built_at
    Links.scan(vault, C.rg_base(), function(by_rel)
      local notes, prefix = {}, vault .. "/"
      for path, note in pairs(index.notes) do
        local body = by_rel[path:sub(#prefix + 1)] or { tags = {}, links = {} }
        local tags = vim.deepcopy(note.tags or {})
        for _, tag in ipairs(body.tags) do
          if not vim.list_contains(tags, tag) then
            tags[#tags + 1] = tag
          end
        end
        notes[path] = { stem = note.stem, aliases = note.aliases, tags = tags, links = body.links }
      end
      local waiters = cache.waiters
      cache.built_at, cache.notes, cache.waiters = built_at, notes, nil
      for _, waiter in ipairs(waiters) do
        waiter(notes)
      end
    end)
  end)
end

function M.open()
  local C = require("plugins.obsidian_completion")
  local vault = C.vault_dir()
  local center = vim.fs.normalize(vim.api.nvim_buf_get_name(0))
  local filter = Filter.load(config.filter_file)
  for _, err in ipairs(filter.errors) do
    notify(err)
  end
  with_graph_notes(function(notes)
    if not notes[center] then
      return notify("not a note in the vault index: " .. center)
    end
    new_view(center, vault, notes, filter)
  end)
end

-- opts: filter_file, kinds (see config)
function M.setup(opts)
  config = vim.tbl_deep_extend("force", config, opts or {})
  vim.api.nvim_create_user_command("ObsidianGraph", M.open, { desc = "Radial local graph of the current note" })
end

return M
