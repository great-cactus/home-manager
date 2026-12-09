-- plugins/obsidian_completion.lua: note lookups served by the vault index
local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h') .. '/helper.lua')

H.rtp(H.dein .. '/obsidian-nvim/obsidian.nvim')

local vault = H.tmpdir()
H.write(vault .. '/Output/Source.md', { '# Source', '', '![[Paper]]' })
H.write(vault .. '/Input/Paper.md', { '# Paper', '', 'paper body' })
H.write(vault .. '/Input/Foo.md', { 'foo body' })
H.write(vault .. '/Input/Foobar.md', { 'foobar body' })
H.write(vault .. '/Input/Aliased.md', { '---', 'aliases: [燃焼の基礎]', '---', 'aliased body' })
H.write(vault .. '/Output/Linker.md', {
  '---', 'tags: [ARCHIVED]', '---',
  'text #idea/sub and [[Foo|shown]], [[Input/Paper.md#Heading]]', '![[Aliased]] `#notag`[[Foo]]',
})

require('obsidian').setup({
  legacy_commands = false,
  frontmatter = { enabled = false },
  workspaces = { { name = 'test', path = vault } },
  notes_subdir = 'Output',
  daily_notes = { folder = 'Output/DailyNotes' },
  -- as in plugins/obsidian.lua; its backlink count greps the vault
  footer = { enabled = false },
  ui = { ignore_conceal_warn = true },
})
local C = require('plugins.obsidian_completion')
C.setup()

local search = require('obsidian.search')

-- Fail on any ripgrep-backed vault scan made through obsidian.nvim
local scans = 0
for _, name in ipairs({ 'find_async', 'search_async' }) do
  local orig = search[name]
  search[name] = function(...)
    scans = scans + 1
    return orig(...)
  end
end

local function stems(notes)
  local out = vim.tbl_map(function(n)
    return n.path.stem
  end, notes)
  table.sort(out)
  return out
end

H.test('index is built', {
  function()
    H.ok(vim.wait(10000, function()
      return C._index.ready
    end), 'index ready')
  end,
})

H.test('resolve_note: a note outside the direct paths, without a vault scan', {
  function()
    scans = 0
    local notes = search.resolve_note('Paper')
    H.eq({ 'Paper' }, stems(notes))
    H.eq(0, scans, 'rg scans')
    H.ok(vim.list_contains(notes[1].contents or {}, 'paper body'), 'contents loaded')
  end,
})

H.test('resolve_note: an exact name wins over partial matches', {
  function()
    H.eq({ 'Foo' }, stems(search.resolve_note('foo')))
    H.eq({ 'Foo' }, stems(search.resolve_note('Foo.md')))
  end,
})

H.test('resolve_note: by alias, and partial matches as a fallback', {
  function()
    H.eq({ 'Aliased' }, stems(search.resolve_note('燃焼の基礎')))
    H.eq({ 'Foobar' }, stems(search.resolve_note('oobar')))
    H.eq({}, stems(search.resolve_note('nonexistent')))
  end,
})

H.test('index: per-note frontmatter tags, lower-cased', {
  function()
    H.eq({ 'archived' }, C._index.notes[vim.fs.normalize(vault .. '/Output/Linker.md')].tags)
    H.eq({}, C._index.notes[vim.fs.normalize(vault .. '/Input/Paper.md')].tags)
    H.ok(C._index.tags['idea/sub'], 'global tag list keeps inline tags')
  end,
})

H.test('find_notes: names and aliases from the index', {
  function()
    scans = 0
    H.eq({ 'Foo', 'Foobar' }, stems(search.find_notes('foo')))
    H.eq(0, scans, 'rg scans')
  end,
})

H.test('embed: entering a note renders ![[...]] without a vault scan', {
  function()
    scans = 0
    vim.cmd('edit ' .. vim.fn.fnameescape(vault .. '/Output/Source.md'))
    require('obsidian.embed').attach(0)
    local marks = vim.api.nvim_buf_get_extmarks(0, -1, 0, -1, { details = true })
    local text = {}
    for _, m in ipairs(marks) do
      for _, line in ipairs(m[4].virt_lines or {}) do
        for _, chunk in ipairs(line) do
          text[#text + 1] = chunk[1]
        end
      end
    end
    H.ok(table.concat(text):find('paper body', 1, true), 'embed rendered: ' .. vim.inspect(text))
    H.eq(0, scans, 'rg scans')
  end,
})

H.run()
