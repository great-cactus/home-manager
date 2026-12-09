-- Obsidian-style graph filter: `-key:value` excludes, `key:value` keeps only matches.
--   path:  folder prefix of the vault-relative path, whole segments only
--   tag:   the tag or any of its children (#a matches #a and #a/b)
--   file:  substring of the file name (e.g. `excalidraw` matches Drawing.excalidraw.md)
-- Values are case-insensitive; `key: value` and `key:"with spaces"` are accepted.
-- Positive terms are OR-ed within a key and AND-ed across keys.
-- Lines whose first non-blank character is '#' are comments.
local M = {}

local KEYS = { path = true, tag = true, file = true }

local function normalize(key, value)
  value = value:lower()
  if key == "path" then
    value = value:gsub("^/+", ""):gsub("/+$", "")
  elseif key == "tag" then
    value = value:gsub("^#", "")
  end
  return value
end

-- Split into terms; quoted values keep their spaces.
local function terms(text)
  local out = {}
  local i = 1
  while i <= #text do
    local s, e = text:find("%S+", i)
    if not s then
      break
    end
    local quote = text:sub(s, e):find('"', 1, true)
    if quote then
      local close = text:find('"', s + quote, true)
      e = close or #text
    end
    out[#out + 1] = text:sub(s, e)
    i = e + 1
  end
  return out
end

function M.parse(text)
  local f = { include = {}, exclude = {}, errors = {} }
  for key in pairs(KEYS) do
    f.include[key], f.exclude[key] = {}, {}
  end
  local seen = {}
  local lines = {}
  for line in vim.gsplit(text or "", "\n", { plain = true }) do
    if not line:match("^%s*#") then
      lines[#lines + 1] = line
    end
  end
  -- `key: value` -> `key:value`
  local body = table.concat(lines, " "):gsub("(%f[%w%-][%-]?%a+):%s+", "%1:")
  for _, term in ipairs(terms(body)) do
    local neg, key, value = term:match('^(%-?)(%a+):"?(.-)"?$')
    if not key or not KEYS[key:lower()] then
      f.errors[#f.errors + 1] = "unknown filter term: " .. term
    else
      key = key:lower()
      value = normalize(key, value)
      if value == "" then
        f.errors[#f.errors + 1] = "empty filter value: " .. term
      else
        local id = neg .. key .. ":" .. value
        if not seen[id] then
          seen[id] = true
          local list = (neg == "-" and f.exclude or f.include)[key]
          list[#list + 1] = value
        end
      end
    end
  end
  for key in pairs(KEYS) do
    table.sort(f.include[key])
    table.sort(f.exclude[key])
  end
  return f
end

local TESTS = {
  path = function(note, value)
    local rel = note.rel:lower()
    return rel == value or vim.startswith(rel, value .. "/")
  end,
  tag = function(note, value)
    for _, tag in ipairs(note.tags) do
      if tag == value or vim.startswith(tag, value .. "/") then
        return true
      end
    end
    return false
  end,
  file = function(note, value)
    return vim.fs.basename(note.rel):lower():find(value, 1, true) ~= nil
  end,
}

local function any(key, values, note)
  for _, value in ipairs(values) do
    if TESTS[key](note, value) then
      return true
    end
  end
  return false
end

-- note: { rel = vault-relative path, tags = lower-cased tags without '#' }
function M.match(f, note)
  for key in pairs(KEYS) do
    if any(key, f.exclude[key], note) then
      return false
    end
    if #f.include[key] > 0 and not any(key, f.include[key], note) then
      return false
    end
  end
  return true
end

-- Read a filter file; a missing file means no filter.
function M.load(path)
  local fd = io.open(path, "r")
  if not fd then
    return M.parse("")
  end
  local text = fd:read("*a")
  fd:close()
  return M.parse(text)
end

return M
