-- plugins/obsidian_calendar: date arithmetic, month grid rendering and note lookup
local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h') .. '/helper.lua')

local Month = require('plugins.obsidian_calendar.month')

local function d(year, month, day)
  return { year = year, month = month, day = day }
end

H.test('month.add_days: crosses month and year boundaries', {
  function()
    H.eq(d(2027, 1, 1), Month.add_days(d(2026, 12, 31), 1))
    H.eq(d(2024, 2, 29), Month.add_days(d(2024, 3, 7), -7))
    H.eq(d(2026, 12, 7), Month.add_days(d(2026, 12, 7), 0))
  end,
})

H.test('month.add_months: clamps the day to the target month', {
  function()
    H.eq(d(2026, 2, 28), Month.add_months(d(2026, 1, 31), 1))
    H.eq(d(2025, 12, 15), Month.add_months(d(2026, 1, 15), -1))
    H.eq(d(2024, 2, 29), Month.add_months(d(2024, 3, 31), -1))
  end,
})

H.test('month.key: zero-padded note name', {
  function()
    H.eq('2026-03-05', Month.key(d(2026, 3, 5)))
  end,
})

H.test('month.render: Sunday-first grid, centered, with cell positions', {
  function()
    -- 2026-12-01 is a Tuesday; 31 days span 5 weeks
    local r = Month.render(2026, 12, 30)
    H.eq(6, #r.lines)
    H.eq('  日  月  火  水  木  金  土 ', r.lines[1])
    H.eq((' '):rep(9) .. '  1   2   3   4   5 ', r.lines[2])
    H.eq('  27  28  29  30  31         ', r.lines[6])
    -- 0-based row, byte column of the two-digit number
    H.eq({ row = 1, col = 10 }, r.cells[1])
    H.eq({ row = 5, col = 18 }, r.cells[31])
    H.eq({ row = 2, col = 2 }, r.cells[6]) -- Sunday cell starts after the padding
  end,
})

H.test('month.keys: only exact YYYY-MM-DD.md names, sorted', {
  function()
    H.eq({ '2025-01-15', '2026-12-04' }, Month.keys({ '2026-12-04.md', 'x.png', '2025-01-15 1.md', '2025-01-15.md', 'memo.md' }))
  end,
})

H.test('month.neighbor: next/previous existing note', {
  function()
    local keys = { '2026-11-30', '2026-12-02', '2026-12-04' }
    H.eq('2026-12-04', Month.neighbor(keys, '2026-12-02', 1))
    H.eq('2026-12-02', Month.neighbor(keys, '2026-12-03', -1))
    H.eq('2026-12-02', Month.neighbor(keys, '2026-12-01', 1))
    H.eq(nil, Month.neighbor(keys, '2026-12-04', 1))
    H.eq(nil, Month.neighbor(keys, '2026-11-30', -1))
  end,
})

H.test('month.parse_key: key back to a date', {
  function()
    H.eq(d(2026, 3, 5), Month.parse_key('2026-03-05'))
  end,
})

H.test('month.body: drops YAML frontmatter and leading blank lines', {
  function()
    H.eq({ '# Title', 'text' }, Month.body({ '---', 'ID: 1', '---', '', '# Title', 'text' }))
    H.eq({ '# Title' }, Month.body({ '# Title' }))
    H.eq({ '---', 'unterminated' }, Month.body({ '---', 'unterminated' }))
  end,
})

H.test('calendar: preview follows the selection and jumps between notes', {
  function()
    local dir = H.tmpdir()
    local today = Month.today()
    local prev = Month.add_days(today, -3)
    H.write(dir .. '/' .. Month.key(today) .. '.md', { '---', 'ID: 1', '---', '# Today' })
    H.write(dir .. '/' .. Month.key(prev) .. '.md', { '# Earlier' })
    H.write(dir .. '/memo.md', { 'not a daily note' })
    local Cal = require('plugins.obsidian_calendar')
    Cal.setup({ dir = dir, list = function(d, cb) cb(vim.fn.readdir(d)) end })
    H.ok(vim.fn.exists(':ObsidianDailyCalendar') == 2, 'command defined')
    vim.cmd.ObsidianDailyCalendar()
    local v = Cal.view
    local function preview()
      return vim.api.nvim_buf_get_lines(v.prev_buf, 0, -1, false)
    end
    H.eq(v.cal_win, vim.api.nvim_get_current_win())
    H.eq({ '# Today' }, preview())
    H.feed('N', 'x')
    H.eq(prev, v.sel)
    H.eq({ '# Earlier' }, preview())
    H.feed('h', 'x')
    H.eq({ '（ノートなし — <CR> で作成）' }, preview())
    H.feed('n', 'x')
    H.eq(prev, v.sel)
    H.feed('L', 'x')
    H.eq(Month.add_months(prev, 1), v.sel)
    H.feed('t', 'x')
    H.eq(today, v.sel)
    -- a note written after the listing shows up once selected
    local later = Month.add_days(today, 2)
    H.write(dir .. '/' .. Month.key(later) .. '.md', { '# Later' })
    H.feed('llN', 'x')
    H.eq(today, v.sel)
    H.feed('n', 'x')
    H.eq(later, v.sel)
    H.feed('NN<CR>', 'x')
    H.eq(dir .. '/' .. Month.key(prev) .. '.md', vim.api.nvim_buf_get_name(0))
    H.ok(not vim.api.nvim_win_is_valid(v.cal_win) and not vim.api.nvim_win_is_valid(v.prev_win), 'floats closed')
  end,
})

H.run()
