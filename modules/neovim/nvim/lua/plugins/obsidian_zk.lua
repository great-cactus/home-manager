-- Zettelkasten note creation: the Neovim side of the vault's Templater
-- templates Templates/ZK-{PERMANENT,LITERATURE,THREAD}.md. Keep the generated
-- frontmatter in sync with those templates.
--
-- THREAD notes continue the current Output note: the new note gets
-- `prev: "[[<current>]]"`, and the Breadcrumbs plugin implies the reverse
-- `next` edge, so the source note is not modified.
local M = {}

M.config = {
  vault = vim.fn.expand("$OBSIDIAN_PATH"),
  keymaps = {
    permanent = "<leader>op",
    literature = "<leader>ol",
    thread = "<leader>ot",
  },
}

-- Tags not inherited by a thread note (note type / date tags)
local THREAD_EXCLUDED_TAGS = {
  PERMANENT = true,
  LITERATURE = true,
  DailyNote = true,
  weeklyNote = true,
  ARCHIVED = true,
}

-- Linux NAME_MAX; longer UTF-8 names on /mnt/c make readdir fail (EIO)
local NAME_MAX = 255

local function trim(s)
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function unquote(s)
  return (trim(s):gsub([[^(["'])(.*)%1$]], "%2"))
end

local function strip_hash(tag)
  return (tag:gsub("^#", ""))
end

local function uniq(list)
  local seen, out = {}, {}
  for _, v in ipairs(list) do
    if v ~= "" and not seen[v] then
      seen[v] = true
      out[#out + 1] = v
    end
  end
  return out
end

local function concat(...)
  local out = {}
  for _, list in ipairs({ ... }) do
    vim.list_extend(out, list)
  end
  return out
end

-- Index of the closing "---" of the frontmatter, or nil
local function frontmatter_end(lines)
  if lines[1] ~= "---" then
    return nil
  end
  for i = 2, #lines do
    if lines[i] == "---" then
      return i
    end
  end
end

-- Tags in the YAML frontmatter: `tags: [a, b]`, `tags: a` or a block list
function M.frontmatter_tags(lines)
  local last = frontmatter_end(lines)
  if not last then
    return {}
  end
  for i = 2, last - 1 do
    local value = lines[i]:match("^tags:%s*(.-)%s*$")
    if value then
      if value:match("^%[") then
        local tags = {}
        for item in value:gsub("^%[", ""):gsub("%]$", ""):gmatch("[^,]+") do
          tags[#tags + 1] = strip_hash(unquote(item))
        end
        return uniq(tags)
      elseif value ~= "" then
        return { strip_hash(unquote(value)) }
      end
      local tags = {}
      for j = i + 1, last - 1 do
        local item = lines[j]:match("^%s*%-%s*(.-)%s*$")
        if not item then
          break
        end
        tags[#tags + 1] = strip_hash(unquote(item))
      end
      return uniq(tags)
    end
  end
  return {}
end

-- #tags in the body, outside code; a tag must not be all digits
function M.inline_tags(lines)
  local tags, in_fence = {}, false
  for i = (frontmatter_end(lines) or 0) + 1, #lines do
    local line = lines[i]
    if line:match("^%s*```") or line:match("^%s*~~~") then
      in_fence = not in_fence
    elseif not in_fence then
      for tag in (" " .. line:gsub("`[^`]*`", "")):gmatch("%s#([%w_/%-\128-\255]+)") do
        if not tag:match("^%d+$") then
          tags[#tags + 1] = tag
        end
      end
    end
  end
  return uniq(tags)
end

local function frontmatter(title, tags, extra, now)
  return concat({
    "---",
    "ID: " .. os.date("%Y%m%d%H%M", now),
    "created: " .. os.date("%Y-%m-%d %H:%M", now),
    "title: " .. title,
    "aliases: []",
    "tags: [ " .. table.concat(uniq(tags), ", ") .. " ]",
  }, extra, { "---" })
end

local function date_tag(now)
  return os.date("%Y/%m/%d", now)
end

-- Each builder returns the note's vault-relative path and its lines.
-- src = { path = vault-relative path, lines = source note lines }
M.build = {}

function M.build.permanent(title, _, now)
  return "Output/" .. title .. ".md", frontmatter(title, { date_tag(now), "PERMANENT" }, {}, now)
end

function M.build.literature(title, src, now)
  local basename = vim.fn.fnamemodify(src.path, ":t:r")
  local inherited = concat(M.inline_tags(src.lines), M.frontmatter_tags(src.lines))
  local lines = frontmatter(title, concat({ date_tag(now), "LITERATURE" }, inherited), {}, now)
  return "Output/" .. basename .. "-" .. title .. ".md", concat(lines, { "[[" .. src.path .. "]]", "" })
end

function M.build.thread(title, src, now)
  local inherited = vim.tbl_filter(function(tag)
    return not THREAD_EXCLUDED_TAGS[tag] and not tag:match("^%d%d%d%d/%d%d/%d%d$")
  end, M.frontmatter_tags(src.lines))
  local basename = vim.fn.fnamemodify(src.path, ":t:r")
  local prev = { 'prev: "[[' .. basename .. ']]"' }
  return "Output/" .. title .. ".md", frontmatter(title, concat({ date_tag(now), "PERMANENT" }, inherited), prev, now)
end

-- Error message for an unusable title, or nil
function M.check_title(title, rel_path)
  if title:match('[\\/:*?"<>|]') then
    return 'title must not contain any of \\ / : * ? " < > |'
  end
  if #vim.fn.fnamemodify(rel_path, ":t") > NAME_MAX then
    return ("file name exceeds %d bytes"):format(NAME_MAX)
  end
end

-- Current buffer as a source note, or nil and an error message
local function current_source(kind)
  local name = vim.api.nvim_buf_get_name(0)
  local root = vim.fs.normalize(M.config.vault) .. "/"
  local path = vim.fs.normalize(name)
  if name == "" or not vim.startswith(path, root) then
    return nil, "open a note in the vault first"
  end
  local rel = path:sub(#root + 1)
  if kind == "thread" and not vim.startswith(rel, "Output/") then
    return nil, "open the Output note to continue first"
  end
  return { path = rel, lines = vim.api.nvim_buf_get_lines(0, 0, -1, false) }
end

local function notify(msg, level)
  vim.notify("ZK: " .. msg, level or vim.log.levels.WARN)
end

function M.create(kind, title)
  local src
  if kind ~= "permanent" then
    local err
    src, err = current_source(kind)
    if not src then
      return notify(err)
    end
  end

  local function run(input)
    input = input and trim(input) or ""
    if input == "" then
      return
    end
    local rel, lines = M.build[kind](input, src, os.time())
    local err = M.check_title(input, rel)
    if err then
      return notify(err)
    end
    local path = M.config.vault .. "/" .. rel
    if vim.uv.fs_stat(path) then
      return notify(rel .. " already exists")
    end
    if vim.fn.writefile(lines, path) ~= 0 then
      return notify("failed to write " .. path, vim.log.levels.ERROR)
    end
    vim.cmd.edit(vim.fn.fnameescape(path))
    notify("created " .. rel, vim.log.levels.INFO)
  end

  if title then
    return run(title)
  end
  vim.ui.input({ prompt = "Title of " .. kind .. " note: " }, run)
end

-- :ObsidianPermanent / :ObsidianLiterature / :ObsidianThread [title]
local function command_name(kind)
  return "Obsidian" .. kind:sub(1, 1):upper() .. kind:sub(2)
end

function M.setup(opts)
  M.config = vim.tbl_deep_extend("force", M.config, opts or {})
  for kind, lhs in pairs(M.config.keymaps) do
    local desc = "Create Obsidian " .. kind .. " note"
    vim.keymap.set("n", lhs, function()
      M.create(kind)
    end, { desc = desc })
    vim.api.nvim_create_user_command(command_name(kind), function(o)
      M.create(kind, o.args ~= "" and o.args or nil)
    end, { nargs = "?", desc = desc })
  end
end

return M
