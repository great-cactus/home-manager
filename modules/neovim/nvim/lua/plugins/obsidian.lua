-- 'conceallevel' (2) is set globally by init.lua after the first redraw.

-- Must precede setup(): workspace/template dirs are resolved during setup
require("plugins.obsidian_fastpath").setup(vim.fn.expand("$OBSIDIAN_PATH"))

require("obsidian").setup{
  notes_subdir = "Output",
  log_level = vim.log.levels.INFO,
  frontmatter = { enabled = false },
  legacy_commands = false,

  workspaces = {
    {
      name = "Obsidian_Vault",
      path = vim.fn.expand("$OBSIDIAN_PATH")
    },
  },
  daily_notes = {
    folder      = "Output/DailyNotes",
    date_format = "%Y-%m-%d",
    template    = "DailyNote.md",
  },
  templates = {
    folder = "Templates",
    substitutions = {
      yesterday = function()
        return os.date("%Y-%m-%d", os.time() - 86400)
      end,
      tomorrow = function()
        return os.date("%Y-%m-%d", os.time() + 86400)
      end,
    },
  },
  attachments = {
    folder = './Attachments',
  },
  picker = {
    name = 'fzf-lua',
    new = "<C-x>",
    insert_link = "<C-l>",
  },
  completion = {
    min_chars = 3,
    -- The "(create)" item names notes by zettel ID (titles are file names here)
    -- and its preview costs ~0.5s of realpath/stat per request on /mnt/c.
    create_new = false,
  },
  search = {
    -- rg --sortr=modified runs single-threaded and stats every file.
    -- On a WSL NTFS mount (/mnt/c) that costs ~5s per completion request,
    -- far beyond the completion deadline. Unsorted rg takes <1s.
    sort_by = false,
  },
  ui = {
    -- 'conceallevel' is 0 until the first redraw (see init.lua); the warning
    -- would block that redraw with a hit-enter prompt.
    ignore_conceal_warn = true,
  },
  footer = {
    enabled = false, -- turn it off
    separator = false, -- turn it off
    -- separator = "", -- insert a blank line
    format = "{{backlinks}} backlinks  {{properties}} properties  {{words}} words  {{chars}} chars", -- works like the template system
    hl_group = "@property", -- Use another hl group
  }
}

-- Permanent / Literature / Thread notes (Templates/ZK-*.md)
require("plugins.obsidian_zk").setup({ vault = vim.fn.expand("$OBSIDIAN_PATH") })

-- Open today's daily note in a new tab
local function open_daily_note()
  local obsidian_path = vim.fn.expand("$OBSIDIAN_PATH")
  local today = os.date("%Y-%m-%d")
  local daily_note_path = obsidian_path .. "/Output/DailyNotes/" .. today .. ".md"

  -- Create the note from its template without opening it
  -- (Note:open is deferred via vim.schedule, so ":Obsidian today" can't be followed by ":write")
  if vim.fn.filereadable(daily_note_path) == 0 then
    require("obsidian.daily").today():write()
  end

  local buf = vim.api.nvim_get_current_buf()
  local is_empty = vim.api.nvim_buf_get_name(buf) == ""
    and vim.bo[buf].modified == false
    and vim.api.nvim_buf_line_count(buf) <= 1
    and vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == ""

  if is_empty then
    vim.cmd("edit " .. vim.fn.fnameescape(daily_note_path))
  else
    vim.cmd("tabedit " .. vim.fn.fnameescape(daily_note_path))
  end
end

vim.keymap.set('n', '<leader>od', open_daily_note, { desc = 'Open Obsidian Daily Note in new tab' })

-- :ObsidianCompose: move the selection into a new or existing note
require("plugins.obsidian_compose").setup({ vault = vim.fn.expand("$OBSIDIAN_PATH") })

-- Safety net for rg exit code 2 (partial I/O error, e.g. a vault entry whose
-- UTF-8 name exceeds Linux NAME_MAX=255 bytes makes readdir fail on /mnt/c).
-- find_tags_async calls its callback twice on a non-zero code, which makes the
-- LSP completion handler return an empty list. Mask code 2 as 0 so the partial
-- results are used. Root fix: keep vault file names under 255 bytes.
local search = require("obsidian.search")
local orig_search_async = search.search_async
search.search_async = function(dir, term, opts, on_match, on_exit)
  return orig_search_async(dir, term, opts, on_match, function(code)
    if on_exit then
      on_exit(code == 2 and 0 or code)
    end
  end)
end

-- Index-backed tag/link sources, response deadline and freeze watchdog
require("plugins.obsidian_completion").setup()

-- :ObsidianGraph: radial local graph from the index (filter: ~/.config/nvim/obsidian-graph-filter.txt)
require("plugins.obsidian_graph").setup({ kinds = { daily = "Output/DailyNotes", input = "Input" } })

-- :ObsidianDailyCalendar: month calendar with a preview of each day's daily note
require("plugins.obsidian_calendar").setup({ dir = vim.fn.expand("$OBSIDIAN_PATH") .. "/Output/DailyNotes" })
