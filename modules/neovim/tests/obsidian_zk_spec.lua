-- plugins/obsidian_zk.lua: Permanent / Literature / Thread note creation
local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h') .. '/helper.lua')

local Z = require('plugins.obsidian_zk')
local vault = H.tmpdir()
Z.setup({ vault = vault })

local NOW = os.time({ year = 2026, month = 11, day = 19, hour = 9, min = 5 })

local function frontmatter(title, tags, extra)
  return vim.list_extend(vim.list_extend({
    '---',
    'ID: 202611190905',
    'created: 2026-11-19 09:05',
    'title: ' .. title,
    'aliases: []',
    'tags: [ ' .. tags .. ' ]',
  }, extra or {}), { '---' })
end

local function open(rel, lines)
  H.write(vault .. '/' .. rel, lines)
  vim.cmd('edit! ' .. vim.fn.fnameescape(vault .. '/' .. rel))
end

local function read(rel)
  return vim.fn.readfile(vault .. '/' .. rel)
end

H.test('frontmatter_tags: inline list, scalar and block list', {
  function()
    H.eq({ 'a', 'b/c', 'd' }, Z.frontmatter_tags({ '---', 'tags: [ a, "b/c", #d, a ]', '---' }))
    H.eq({ 'x' }, Z.frontmatter_tags({ '---', 'tags: x', '---' }))
    H.eq({ 'p', 'q' }, Z.frontmatter_tags({ '---', 'tags:', '  - p', '  - "#q"', 'title: t', '---' }))
    H.eq({}, Z.frontmatter_tags({ 'tags: [ a ]' }), 'no frontmatter')
  end,
})

H.test('inline_tags: body tags outside code, not all digits', {
  function()
    H.eq({ 'foo', '燃焼/層流', 'a-b' }, Z.inline_tags({
      '---', 'tags: [ fm ]', '---',
      '# Heading #foo',
      'text #燃焼/層流 and `#code` and #123 #a-b',
      '```', '#fenced', '```',
      'url http://x/#anchor [[note#heading]] #foo',
    }))
  end,
})

H.test('build.permanent matches ZK-PERMANENT', {
  function()
    local rel, lines = Z.build.permanent('My idea', nil, NOW)
    H.eq('Output/My idea.md', rel)
    H.eq(frontmatter('My idea', '2026/11/19, PERMANENT'), lines)
  end,
})

H.test('build.literature inherits inline and frontmatter tags, links the source', {
  function()
    local src = { path = 'Input/Paper.md', lines = { '---', 'tags: [ 2024/01/02, INPUT, combustion ]', '---', 'body #flame' } }
    local rel, lines = Z.build.literature('Key point', src, NOW)
    H.eq('Output/Paper-Key point.md', rel)
    local want = frontmatter('Key point', '2026/11/19, LITERATURE, flame, 2024/01/02, INPUT, combustion')
    H.eq(vim.list_extend(want, { '[[Input/Paper.md]]', '' }), lines)
  end,
})

H.test('build.thread inherits content tags only and sets prev', {
  function()
    local src = { path = 'Output/Parent.md', lines = { '---', 'tags: [ 2024/01/02, PERMANENT, ARCHIVED, combustion, #soot ]', '---', '#inline' } }
    local rel, lines = Z.build.thread('Child', src, NOW)
    H.eq('Output/Child.md', rel)
    H.eq(frontmatter('Child', '2026/11/19, PERMANENT, combustion, soot', { 'prev: "[[Parent]]"' }), lines)
  end,
})

H.test('check_title rejects path characters and over-long names', {
  function()
    H.eq(nil, Z.check_title('ok title', 'Output/ok title.md'))
    H.ok(Z.check_title('a/b', 'Output/a/b.md'))
    H.ok(Z.check_title('a:b', 'Output/a:b.md'))
    local long = string.rep('あ', 85)
    H.ok(Z.check_title(long, 'Output/' .. long .. '.md'), '255 + 3 bytes')
  end,
})

H.test('create thread: writes the note and opens it', {
  function()
    open('Output/Parent.md', { '---', 'tags: [ 2024/01/02, PERMANENT, topic ]', '---' })
    Z.create('thread', 'Child')
    H.eq(vault .. '/Output/Child.md', vim.api.nvim_buf_get_name(0))
    local lines = read('Output/Child.md')
    H.ok(vim.tbl_contains(lines, 'prev: "[[Parent]]"'), vim.inspect(lines))
    H.ok(lines[6]:match('PERMANENT, topic ]$'), lines[6])
  end,
})

H.test('create thread: refused outside Output/', {
  function()
    open('Input/Src.md', { 'x' })
    Z.create('thread', 'Nope')
    H.eq(0, vim.fn.filereadable(vault .. '/Output/Nope.md'))
  end,
})

H.test('create literature: refused outside the vault', {
  function()
    H.fresh({ 'x' })
    Z.create('literature', 'Nope')
    H.eq(0, vim.fn.filereadable(vault .. '/Output/-Nope.md'))
  end,
})

H.test('create: an existing note is not overwritten', {
  function()
    H.write(vault .. '/Output/Exists.md', { 'keep' })
    Z.create('permanent', 'Exists')
    H.eq({ 'keep' }, read('Output/Exists.md'))
  end,
})

H.test('create: title comes from vim.ui.input; empty cancels', {
  function()
    vim.cmd('enew!')
    local orig = vim.ui.input
    local answers = { '  Prompted  ', '' }
    vim.ui.input = function(_, cb)
      cb(table.remove(answers, 1))
    end
    Z.create('permanent')
    Z.create('permanent')
    vim.ui.input = orig
    H.eq(1, vim.fn.filereadable(vault .. '/Output/Prompted.md'))
    H.eq(0, vim.fn.filereadable(vault .. '/Output/.md'))
  end,
})

H.test('setup maps the keys', {
  function()
    for _, lhs in ipairs({ '<leader>op', '<leader>ol', '<leader>ot' }) do
      H.ok(not vim.tbl_isempty(vim.fn.maparg(lhs, 'n', false, true)), lhs)
    end
  end,
})

H.test('commands take the title as an argument', {
  function()
    for _, cmd in ipairs({ 'ObsidianPermanent', 'ObsidianLiterature', 'ObsidianThread' }) do
      H.eq(2, vim.fn.exists(':' .. cmd), cmd)
    end
    vim.cmd('enew!')
    vim.cmd('ObsidianPermanent From command')
    H.eq(1, vim.fn.filereadable(vault .. '/Output/From command.md'))
  end,
})

H.run()
