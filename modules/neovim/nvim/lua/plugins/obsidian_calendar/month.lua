-- Pure helpers for :ObsidianDailyCalendar: date arithmetic, month grid and note keys.
-- A date is { year, month, day }; a key is the daily note name "YYYY-MM-DD".
local M = {}

local CELL = 4 -- display columns per weekday cell
local WEEKDAYS = { "日", "月", "火", "水", "木", "金", "土" }

-- os.time normalizes out-of-range fields; noon keeps DST shifts off the date
local function normalize(year, month, day)
  local t = os.date("*t", os.time({ year = year, month = month, day = day, hour = 12 }))
  return { year = t.year, month = t.month, day = t.day }
end

local function days_in_month(year, month)
  return normalize(year, month + 1, 0).day
end

function M.add_days(date, n)
  return normalize(date.year, date.month, date.day + n)
end

function M.add_months(date, n)
  local first = normalize(date.year, date.month + n, 1)
  return { year = first.year, month = first.month, day = math.min(date.day, days_in_month(first.year, first.month)) }
end

function M.key(date)
  return ("%04d-%02d-%02d"):format(date.year, date.month, date.day)
end

function M.parse_key(key)
  local y, m, d = key:match("^(%d%d%d%d)-(%d%d)-(%d%d)$")
  return { year = tonumber(y), month = tonumber(m), day = tonumber(d) }
end

function M.today()
  local t = os.date("*t")
  return { year = t.year, month = t.month, day = t.day }
end

-- Lines of a Sunday-first month grid centered in `width` columns.
-- cells[day] = { row, col }: 0-based line and byte column of the day number.
function M.render(year, month, width)
  local pad = (" "):rep(math.max(0, math.floor((width - CELL * 7) / 2)))
  local header = {}
  for i, name in ipairs(WEEKDAYS) do
    header[i] = " " .. name .. " "
  end
  local lines, cells = { pad .. table.concat(header) }, {}
  local wday = os.date("*t", os.time({ year = year, month = month, day = 1, hour = 12 })).wday - 1
  local row = { pad, (" "):rep(CELL * wday) }
  for day = 1, days_in_month(year, month) do
    cells[day] = { row = #lines, col = #pad + CELL * wday + 1 }
    row[#row + 1] = (" %2d "):format(day)
    wday = (wday + 1) % 7
    if wday == 0 then
      lines[#lines + 1] = table.concat(row)
      row = { pad }
    end
  end
  if #row > 1 then
    lines[#lines + 1] = table.concat(row) .. (" "):rep(CELL * (7 - wday))
  end
  return { lines = lines, cells = cells }
end

-- Sorted keys of the daily notes among directory entry names
function M.keys(names)
  local keys = {}
  for _, name in ipairs(names) do
    local key = name:match("^(%d%d%d%d%-%d%d%-%d%d)%.md$")
    if key then
      keys[#keys + 1] = key
    end
  end
  table.sort(keys)
  return keys
end

-- Nearest key after (dir = 1) or before (dir = -1) `key` in sorted `keys`
function M.neighbor(keys, key, dir)
  local from, to = 1, #keys
  if dir < 0 then
    from, to = #keys, 1
  end
  for i = from, to, dir do
    if (dir > 0 and keys[i] > key) or (dir < 0 and keys[i] < key) then
      return keys[i]
    end
  end
end

-- Note lines without the YAML frontmatter and the blank lines after it
function M.body(lines)
  local start = 1
  if lines[1] == "---" then
    for i = 2, #lines do
      if lines[i] == "---" then
        start = i + 1
        break
      end
    end
  end
  while lines[start] == "" do
    start = start + 1
  end
  return vim.list_slice(lines, start)
end

return M
