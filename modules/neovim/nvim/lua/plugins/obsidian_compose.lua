-- :ObsidianCompose: move the selected lines into a note and leave a
-- [[link]] to it in their place. The note is named in a prompt that
-- completes (fuzzy, <Tab>) the names of the notes in Output/:
--   an existing note  the lines are appended to it
--   a new name        a note is created from the frontmatter template
local M = {}

M.config = {
  vault = vim.fn.expand("$OBSIDIAN_PATH"),
  output_dir = "Output",
  template = "Templates/front_matter.md",
  command = "ObsidianCompose",
}

-- { [name] = vault-relative path } of the notes in output_dir, taken when
-- the prompt opens. rg: a glob of /mnt/c takes ~6s, rg ~0.1s.
local notes = {}

local function notify(msg, level)
  vim.notify("ObsidianCompose: " .. msg, level or vim.log.levels.WARN)
end

function M.list_notes()
  local dir = M.config.output_dir
  local ok, res = pcall(function()
    return vim.system({ "rg", "--no-config", "--files", "--type=md", dir }, { cwd = M.config.vault, text = true }):wait()
  end)
  local found = {}
  -- rg: 0 = files, 1 = none, 2 = partial I/O error (NAME_MAX on /mnt/c)
  if not ok or res.code > 2 then
    notify("cannot list the notes: " .. tostring(ok and res.stderr or res))
    return found
  end
  for rel in vim.gsplit(res.stdout, "\n", { trimempty = true }) do
    local name = vim.fn.fnamemodify(rel, ":t:r")
    found[name] = found[name] or rel
  end
  return found
end

-- customlist completion of the prompt: note names, best fuzzy match first
function M.complete(_, line)
  local names = vim.tbl_keys(notes)
  if line == "" then
    table.sort(names)
    return names
  end
  return vim.fn.matchfuzzy(names, line)
end

local function resolve_template(raw, title)
  local now = os.time()
  local result = raw:gsub("<%%tp%.file%.title%%>", title)
  result = result:gsub('<%%tp%.file%.creation_date%("YYYY%-MM%-DD"%)%%>', os.date("%Y-%m-%d", now))
  result = result:gsub('<%%tp%.file%.creation_date%("YYYYMMDDhhmmss"%)%%>', os.date("%Y%m%d%H%M%S", now))
  result = result:gsub('<%%tp%.file%.creation_date%("YYYY/MM/DD"%)%%>', os.date("%Y/%m/%d", now))
  return result
end

-- New note: frontmatter template + blank line + lines. Returns its path.
local function create(name, lines)
  local rel = M.config.output_dir .. "/" .. name .. ".md"
  local err = require("plugins.obsidian_zk").check_title(name, rel)
  if err then
    return notify(err)
  end
  local path = M.config.vault .. "/" .. rel
  if vim.uv.fs_stat(path) then
    return notify(rel .. " already exists")
  end
  local template = io.open(M.config.vault .. "/" .. M.config.template, "r")
  if not template then
    return notify("cannot read " .. M.config.template, vim.log.levels.ERROR)
  end
  local frontmatter = resolve_template(template:read("*a"), name)
  template:close()
  local body = vim.list_extend(vim.split(frontmatter, "\n", { plain = true }), lines)
  if vim.fn.writefile(body, path) ~= 0 then
    return notify("cannot write " .. rel, vim.log.levels.ERROR)
  end
  return path, #body - #lines + 1
end

-- Existing note: lines appended after a blank line, through its buffer so an
-- open window shows them. Returns its path and the first appended line.
local function append(rel, lines, src_buf)
  local path = M.config.vault .. "/" .. rel
  local buf = vim.fn.bufadd(path)
  if buf == src_buf then
    return notify("cannot compose into the note itself")
  end
  if vim.bo[buf].modified then
    return notify(rel .. " has unsaved changes")
  end
  vim.fn.bufload(buf)
  local count = vim.api.nvim_buf_line_count(buf)
  local last = vim.api.nvim_buf_get_lines(buf, count - 1, count, false)[1]
  local first_empty = count == 1 and last == ""
  local added = (first_empty or last == "") and lines or vim.list_extend({ "" }, lines)
  vim.api.nvim_buf_set_lines(buf, first_empty and 0 or count, -1, false, added)
  local ok, err = pcall(vim.api.nvim_buf_call, buf, function()
    vim.cmd("silent write")
  end)
  if not ok then
    return notify(tostring(err), vim.log.levels.ERROR)
  end
  return path, vim.api.nvim_buf_line_count(buf) - #lines + 1
end

-- Move src_buf's lines line1..line2 into the note `name`
function M.compose_into(name, src_buf, line1, line2)
  local lines = vim.api.nvim_buf_get_lines(src_buf, line1 - 1, line2, false)
  local rel = notes[name]
  local path, lnum
  if rel then
    path, lnum = append(rel, lines, src_buf)
  else
    path, lnum = create(name, lines)
  end
  if not path then
    return
  end
  vim.api.nvim_buf_set_lines(src_buf, line1 - 1, line2, false, { "[[" .. name .. "]]" })
  vim.cmd.edit(vim.fn.fnameescape(path))
  vim.api.nvim_win_set_cursor(0, { math.min(lnum, vim.api.nvim_buf_line_count(0)), 0 })
  notify((rel and "appended to " or "created ") .. name, vim.log.levels.INFO)
end

-- First H1 of the lines, as a file name
local function default_name(lines)
  for _, line in ipairs(lines) do
    local heading = line:match("^# (.+)")
    if heading then
      return (heading:gsub("%s+", "_"))
    end
  end
  return ""
end

function M.compose(line1, line2)
  local src_buf = vim.api.nvim_get_current_buf()
  local lines = vim.api.nvim_buf_get_lines(src_buf, line1 - 1, line2, false)
  notes = M.list_notes()
  vim.ui.input({
    prompt = "Compose into: ",
    default = default_name(lines),
    completion = "customlist,v:lua.require'plugins.obsidian_compose'.complete",
  }, function(input)
    input = input and vim.trim(input) or ""
    if input ~= "" then
      M.compose_into(input, src_buf, line1, line2)
    end
  end)
end

function M.setup(opts)
  M.config = vim.tbl_deep_extend("force", M.config, opts or {})
  vim.api.nvim_create_user_command(M.config.command, function(o)
    M.compose(o.line1, o.line2)
  end, { range = true, desc = "Move the lines into a new or existing note and link it" })
end

return M
