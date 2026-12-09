-- On-demand scan of note bodies for inline #tags and [[link targets.
-- Kept out of the completion index: the link pattern makes ripgrep ~1.5x slower
-- on the /mnt/c vault, so only :ObsidianGraph pays for it.
local M = {}

local TAG_RE = [[(?:^|\s)#[\p{L}\p{N}_/-]*[\p{L}_/-][\p{L}\p{N}_/-]*]]
local LINK_RE = [[\[\[[^\]|#^\r\n]+]]
local RG_TIMEOUT_MS = 60000

local function sorted_keys(set)
  local list = vim.tbl_keys(set)
  table.sort(list)
  return list
end

-- stdout of `rg -o --with-filename --null`: "rel\0match" per line.
-- Returns { [rel] = { tags = lower-cased tags, links = raw targets } }, sorted and unique.
function M.parse(stdout)
  local sets = {}
  for line in vim.gsplit(stdout, "\n", { plain = true, trimempty = true }) do
    local rel, match = line:match("^(.-)%z(.*)$")
    if rel then
      local set = sets[rel] or { tags = {}, links = {} }
      sets[rel] = set
      local target = match:match("^%[%[(.*)$")
      if target then
        target = vim.trim(target)
        if target ~= "" then
          set.links[target] = true
        end
      else
        local tag = vim.trim(match):gsub("^#", ""):lower()
        -- Obsidian rejects purely numeric tags
        if tag:find("%D") then
          set.tags[tag] = true
        end
      end
    end
  end
  local out = {}
  for rel, set in pairs(sets) do
    out[rel] = { tags = sorted_keys(set.tags), links = sorted_keys(set.links) }
  end
  return out
end

-- Run ripgrep in `vault` with the `base` arguments; callback(by_rel) on the main loop.
function M.scan(vault, base, callback)
  local args = vim.list_extend(vim.deepcopy(base), { "-o", "-N", "--with-filename", "--null", "-e", TAG_RE, "-e", LINK_RE })
  vim.system(args, { cwd = vault, text = true, timeout = RG_TIMEOUT_MS }, vim.schedule_wrap(function(obj)
    -- rg: 0 = matches, 1 = none, 2 = partial I/O error (e.g. NAME_MAX on /mnt/c)
    if obj.code > 2 or obj.signal ~= 0 then
      vim.notify(("obsidian-graph: rg failed: code=%d signal=%d"):format(obj.code, obj.signal), vim.log.levels.WARN)
    end
    callback(M.parse(obj.stdout or ""))
  end))
end

return M
