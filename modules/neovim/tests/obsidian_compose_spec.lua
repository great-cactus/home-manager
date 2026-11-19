-- plugins/obsidian_compose.lua: move a selection into a new or existing note
local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h') .. '/helper.lua')

local C = require('plugins.obsidian_compose')
local vault = H.tmpdir()
C.setup({ vault = vault })

H.write(vault .. '/Templates/front_matter.md', { '---', 'title: <%tp.file.title%>', '---' })
H.write(vault .. '/Output/燃焼の基礎.md', { '---', 'title: 燃焼の基礎', '---', 'body' })
H.write(vault .. '/Output/DailyNotes/2026-11-19.md', { 'daily' })
H.write(vault .. '/Output/Blank.md', { '' })
H.write(vault .. '/Output/Trailing.md', { 'text', '' })
H.write(vault .. '/Input/Paper.md', { 'input' })

local function read(rel)
  return vim.fn.readfile(vault .. '/' .. rel)
end

-- A source note with the given lines; returns its buffer
local function source(lines)
  vim.cmd('enew!')
  local path = vault .. '/Output/Source.md'
  -- the previous test's (modified) buffer would be shown instead of the file
  vim.cmd('silent! bwipeout! ' .. vim.fn.fnameescape(path))
  H.write(path, lines)
  vim.cmd('edit! ' .. vim.fn.fnameescape(path))
  return vim.api.nvim_get_current_buf()
end

-- Run :ObsidianCompose on line1..line2 answering the prompt with `answer`;
-- returns the opts given to vim.ui.input
local function compose(line1, line2, answer)
  local orig, seen = vim.ui.input, nil
  vim.ui.input = function(opts, cb)
    seen = opts
    cb(answer)
  end
  vim.cmd(('%d,%dObsidianCompose'):format(line1, line2))
  vim.ui.input = orig
  return seen
end

H.test('list_notes: the notes under Output/, by name', {
  function()
    local notes = C.list_notes()
    H.eq('Output/燃焼の基礎.md', notes['燃焼の基礎'])
    H.eq('Output/DailyNotes/2026-11-19.md', notes['2026-11-19'])
    H.eq(nil, notes['Paper'], 'Input/ is not offered')
  end,
})

H.test('prompt: H1 as the default, fuzzy completion of the note names', {
  function()
    source({ '# A title here', 'x' })
    local opts = compose(1, 2, '')
    H.eq('A_title_here', opts.default)
    H.eq("customlist,v:lua.require'plugins.obsidian_compose'.complete", opts.completion)
    H.eq('燃焼の基礎', C.complete('', '燃焼')[1])
    H.eq('Trailing', C.complete('', 'trlg')[1])
    H.ok(#C.complete('', '') >= 4, 'all names on an empty prompt')
    H.eq({ '# A title here', 'x' }, vim.api.nvim_buf_get_lines(0, 0, -1, false), 'cancel keeps the lines')
  end,
})

H.test('a new name creates the note from the template', {
  function()
    local src = source({ 'keep', 'moved 1', 'moved 2', 'keep' })
    compose(2, 3, ' New note ')
    H.eq({ '---', 'title: New note', '---', '', 'moved 1', 'moved 2' }, read('Output/New note.md'))
    H.eq({ 'keep', '[[New note]]', 'keep' }, vim.api.nvim_buf_get_lines(src, 0, -1, false))
    H.eq(vault .. '/Output/New note.md', vim.api.nvim_buf_get_name(0))
    H.eq(5, vim.fn.line('.'), 'cursor on the moved lines')
  end,
})

H.test('an existing note gets the lines appended after a blank line', {
  function()
    local src = source({ 'a', 'moved' })
    compose(2, 2, '燃焼の基礎')
    H.eq({ '---', 'title: 燃焼の基礎', '---', 'body', '', 'moved' }, read('Output/燃焼の基礎.md'))
    H.eq({ 'a', '[[燃焼の基礎]]' }, vim.api.nvim_buf_get_lines(src, 0, -1, false))
    H.eq(vault .. '/Output/燃焼の基礎.md', vim.api.nvim_buf_get_name(0))
    H.eq(6, vim.fn.line('.'))
  end,
})

H.test('appending to an empty note or one ending in a blank line', {
  function()
    source({ 'one' })
    compose(1, 1, 'Blank')
    H.eq({ 'one' }, read('Output/Blank.md'))
    source({ 'two' })
    compose(1, 1, 'Trailing')
    H.eq({ 'text', '', 'two' }, read('Output/Trailing.md'))
  end,
})

H.test('a note in a subfolder is found by name', {
  function()
    source({ 'entry' })
    compose(1, 1, '2026-11-19')
    H.eq({ 'daily', '', 'entry' }, read('Output/DailyNotes/2026-11-19.md'))
  end,
})

H.test('an open target buffer is updated, not overwritten from disk', {
  function()
    vim.cmd('edit! ' .. vim.fn.fnameescape(vault .. '/Output/Trailing.md'))
    local target = vim.api.nvim_get_current_buf()
    source({ 'three' })
    compose(1, 1, 'Trailing')
    H.eq({ 'text', '', 'two', '', 'three' }, vim.api.nvim_buf_get_lines(target, 0, -1, false))
    H.eq(false, vim.bo[target].modified, 'written')
    H.eq({ 'text', '', 'two', '', 'three' }, read('Output/Trailing.md'))
  end,
})

H.test('refused: unsaved target, the note itself, a bad name', {
  function()
    vim.cmd('edit! ' .. vim.fn.fnameescape(vault .. '/Output/Blank.md'))
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'unsaved' })
    local src = source({ 'stay' })
    compose(1, 1, 'Blank')
    H.eq({ 'one' }, read('Output/Blank.md'), 'unsaved target')
    compose(1, 1, 'Source')
    compose(1, 1, 'a/b')
    H.eq({ 'stay' }, vim.api.nvim_buf_get_lines(src, 0, -1, false))
    H.eq(vault .. '/Output/Source.md', vim.api.nvim_buf_get_name(0))
  end,
})

H.run()
