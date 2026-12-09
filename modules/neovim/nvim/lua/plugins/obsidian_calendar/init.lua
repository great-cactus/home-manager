-- :ObsidianDailyCalendar — month calendar (top float) with a preview of the
-- selected day's daily note (bottom float). Days that have a note are
-- highlighted; the preview follows the selection.
--
-- Keys: h/l day  j/k week  H/L month  n/N next/previous note  t today
--       <C-d>/<C-u> scroll preview  <CR> open (asks to create if missing)  q/<Esc> close
local Month = require("plugins.obsidian_calendar.month")

local M = {}

local CAL_HEIGHT = 7 -- weekday header + up to 6 weeks
local PREVIEW_MAX_LINES = 500

-- Daily note file names from the vault index of plugins/obsidian_completion
-- (listing the folder directly takes ~1s on a WSL /mnt/c mount).
local function index_names(dir, cb)
  local C = require("plugins.obsidian_completion")
  C.with_index(function()
    local names, prefix = {}, vim.fs.normalize(dir) .. "/"
    for path in pairs(C._index.notes) do
      if vim.startswith(path, prefix) then
        names[#names + 1] = path:sub(#prefix + 1)
      end
    end
    cb(names)
  end)
end

local config = {
  dir = nil, -- daily note folder, e.g. vault .. "/Output/DailyNotes"
  list = index_names, -- function(dir, cb(names))
}

local ns = vim.api.nvim_create_namespace("ObsidianCalendar")

for name, link in pairs({
  ObsidianCalendarNote = "Identifier",
  ObsidianCalendarEmpty = "Comment",
  ObsidianCalendarToday = "Underlined",
  ObsidianCalendarSelected = "PmenuSel",
}) do
  vim.api.nvim_set_hl(0, name, { link = link, default = true })
end

local function note_path(key)
  return config.dir .. "/" .. key .. ".md"
end

local function layouts()
  local width = math.min(100, math.floor(vim.o.columns * 0.8))
  local total = math.floor(vim.o.lines * 0.85)
  local row = math.floor((vim.o.lines - total) / 2)
  local col = math.floor((vim.o.columns - width) / 2)
  local base = { relative = "editor", style = "minimal", border = "rounded", width = width, col = col }
  local cal = vim.tbl_extend("force", base, { row = row, height = CAL_HEIGHT })
  local preview = vim.tbl_extend("force", base, {
    row = row + CAL_HEIGHT + 2,
    height = math.max(1, total - CAL_HEIGHT - 4),
    focusable = false,
    footer = " h/l日 j/k週 H/L月 n/N前後のノート t今日 C-d/C-u送り <CR>開く q閉 ",
  })
  return cal, preview
end

local function new_view(keys)
  local v = {
    keys = keys, sel = Month.today(), origin = vim.api.nvim_get_current_win(),
    cal_buf = vim.api.nvim_create_buf(false, true),
    prev_buf = vim.api.nvim_create_buf(false, true),
    group = vim.api.nvim_create_augroup("ObsidianCalendar", { clear = true }),
  }
  v.has = {}
  for _, key in ipairs(keys) do
    v.has[key] = true
  end

  local cal_cfg, prev_cfg = layouts()
  v.prev_win = vim.api.nvim_open_win(v.prev_buf, false, prev_cfg)
  v.cal_win = vim.api.nvim_open_win(v.cal_buf, true, cal_cfg)
  vim.wo[v.prev_win].wrap = true
  vim.wo[v.prev_win].linebreak = true
  vim.wo[v.prev_win].conceallevel = 2
  vim.wo[v.cal_win].cursorline = false
  -- Highlighting without FileType: avoids running markdown ftplugins and plugin hooks
  pcall(vim.treesitter.start, v.prev_buf, "markdown")

  local function close()
    if v.closed then
      return
    end
    v.closed = true
    pcall(vim.api.nvim_del_augroup_by_id, v.group)
    for _, win in ipairs({ v.cal_win, v.prev_win }) do
      if vim.api.nvim_win_is_valid(win) then
        vim.api.nvim_win_close(win, true)
      end
    end
    for _, buf in ipairs({ v.cal_buf, v.prev_buf }) do
      if vim.api.nvim_buf_is_valid(buf) then
        vim.api.nvim_buf_delete(buf, { force = true })
      end
    end
  end

  local function set_lines(buf, lines)
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false
  end

  local function render_calendar()
    local width = vim.api.nvim_win_get_width(v.cal_win)
    local r = Month.render(v.sel.year, v.sel.month, width)
    set_lines(v.cal_buf, r.lines)
    vim.api.nvim_buf_clear_namespace(v.cal_buf, ns, 0, -1)
    local today = Month.key(Month.today())
    for day, cell in pairs(r.cells) do
      local key = Month.key({ year = v.sel.year, month = v.sel.month, day = day })
      local groups = { v.has[key] and "ObsidianCalendarNote" or "ObsidianCalendarEmpty" }
      if key == today then
        groups[#groups + 1] = "ObsidianCalendarToday"
      end
      if day == v.sel.day then
        groups[#groups + 1] = "ObsidianCalendarSelected"
      end
      for i, group in ipairs(groups) do
        vim.api.nvim_buf_set_extmark(v.cal_buf, ns, cell.row, cell.col - 1, {
          end_col = cell.col + 3, hl_group = group, priority = 100 + i,
        })
      end
    end
    local cell = r.cells[v.sel.day]
    vim.api.nvim_win_set_cursor(v.cal_win, { cell.row + 1, cell.col + 1 })
    vim.api.nvim_win_set_config(v.cal_win, { title = (" %d年%d月 "):format(v.sel.year, v.sel.month) })
  end

  local function render_preview()
    local key = Month.key(v.sel)
    local lines
    -- a note created since the index was built (e.g. by <leader>od) is not listed yet
    if not v.has[key] and vim.fn.filereadable(note_path(key)) == 1 then
      v.has[key] = true
      v.keys[#v.keys + 1] = key
      table.sort(v.keys)
    end
    if v.has[key] then
      local ok, raw = pcall(vim.fn.readfile, note_path(key), "", PREVIEW_MAX_LINES)
      lines = ok and Month.body(raw) or { "（読み込み失敗）" }
    else
      lines = { "（ノートなし — <CR> で作成）" }
    end
    set_lines(v.prev_buf, lines)
    vim.api.nvim_win_set_cursor(v.prev_win, { 1, 0 })
    vim.api.nvim_win_set_config(v.prev_win, { title = " " .. key .. " " })
  end

  local function select(date)
    if not date then
      return
    end
    v.sel = date
    render_calendar()
    render_preview()
  end

  local function open_note()
    local key = Month.key(v.sel)
    if not v.has[key] then
      if vim.fn.confirm(key .. " のデイリーノートを作成しますか?", "&Yes\n&No", 2) ~= 1 then
        return
      end
      local date = vim.tbl_extend("force", v.sel, { hour = 12 })
      require("obsidian.daily").daily({ date = os.time(date) }):write()
    end
    close()
    if vim.api.nvim_win_is_valid(v.origin) then
      vim.api.nvim_set_current_win(v.origin)
    end
    vim.cmd.edit(vim.fn.fnameescape(note_path(key)))
  end

  local function scroll(seq)
    return function()
      vim.api.nvim_win_call(v.prev_win, function()
        vim.cmd.normal({ vim.keycode(seq), bang = true })
      end)
    end
  end

  local function neighbor(dir)
    return function()
      local key = Month.neighbor(v.keys, Month.key(v.sel), dir)
      select(key and Month.parse_key(key))
    end
  end

  local maps = {
    h = function() select(Month.add_days(v.sel, -1)) end,
    l = function() select(Month.add_days(v.sel, 1)) end,
    j = function() select(Month.add_days(v.sel, 7)) end,
    k = function() select(Month.add_days(v.sel, -7)) end,
    H = function() select(Month.add_months(v.sel, -1)) end,
    L = function() select(Month.add_months(v.sel, 1)) end,
    n = neighbor(1),
    N = neighbor(-1),
    t = function() select(Month.today()) end,
    ["<C-d>"] = scroll("<C-d>"),
    ["<C-u>"] = scroll("<C-u>"),
    ["<CR>"] = open_note,
    q = close,
    ["<Esc>"] = close,
  }
  for lhs, rhs in pairs(maps) do
    vim.keymap.set("n", lhs, rhs, { buffer = v.cal_buf, nowait = true })
  end

  vim.api.nvim_create_autocmd("BufLeave", { group = v.group, buffer = v.cal_buf, callback = vim.schedule_wrap(close) })
  vim.api.nvim_create_autocmd("VimResized", {
    group = v.group,
    callback = function()
      local cal, preview = layouts()
      vim.api.nvim_win_set_config(v.cal_win, cal)
      vim.api.nvim_win_set_config(v.prev_win, preview)
      select(v.sel)
    end,
  })

  select(v.sel)
  return v
end

function M.open()
  if not config.dir or vim.fn.isdirectory(config.dir) == 0 then
    return vim.notify("obsidian-calendar: daily note folder not found: " .. tostring(config.dir), vim.log.levels.ERROR)
  end
  config.list(config.dir, function(names)
    M.view = new_view(Month.keys(names))
  end)
end

-- opts: dir, list (see config)
function M.setup(opts)
  config = vim.tbl_deep_extend("force", config, opts or {})
  vim.api.nvim_create_user_command("ObsidianDailyCalendar", M.open, { desc = "Calendar of daily notes with preview" })
end

return M
