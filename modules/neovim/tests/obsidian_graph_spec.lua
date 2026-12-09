-- plugins/obsidian_graph: filter parsing/matching, local graph building and DOT output
local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h') .. '/helper.lua')

local Filter = require('plugins.obsidian_graph.filter')
local Graph = require('plugins.obsidian_graph.graph')
local Links = require('plugins.obsidian_graph.links')

H.test('links.parse: inline tags and link targets per file, sorted and unique', {
  function()
    local out = table.concat({
      'Output/A.md\0 #idea/Sub', 'Output/A.md\0[[Foo', 'Output/A.md\0[[ Input/Paper.md ',
      'Output/A.md\0[[Foo', 'Output/A.md\0#123', 'B.md\0[[Bar', 'broken line',
    }, '\n')
    H.eq({
      ['Output/A.md'] = { tags = { 'idea/sub' }, links = { 'Foo', 'Input/Paper.md' } },
      ['B.md'] = { tags = {}, links = { 'Bar' } },
    }, Links.parse(out))
  end,
})

H.test('links.scan: ripgrep over a vault', {
  function()
    local vault = H.tmpdir()
    H.write(vault .. '/Output/Linker.md', {
      '---', 'tags: [ARCHIVED]', '---',
      'text #idea/sub and [[Foo|shown]], [[Input/Paper.md#Heading]]', '![[Aliased]] `#notag`[[Foo]]',
    })
    H.write(vault .. '/Plain.md', { 'no links' })
    local result
    Links.scan(vault, { 'rg', '--no-config', '--type=md' }, function(by_rel)
      result = by_rel
    end)
    H.ok(vim.wait(10000, function()
      return result ~= nil
    end), 'scan finished')
    H.eq({ tags = { 'idea/sub' }, links = { 'Aliased', 'Foo', 'Input/Paper.md' } }, result['Output/Linker.md'])
    H.eq(nil, result['Plain.md'])
  end,
})

local function note(rel, tags)
  return { rel = rel, tags = tags or {} }
end

H.test('filter: parses terms, tolerates "key: value", drops duplicates and comments', {
  function()
    local f = Filter.parse(table.concat({
      '# comment line',
      '-path:Bookkeeping  -path: GTD -tag: #ARCHIVED -file: canvas',
      '-path:Bookkeeping -tag:#ARCHIVED path:"Output/My Notes"',
    }, '\n'))
    H.eq({ 'bookkeeping', 'gtd' }, f.exclude.path)
    H.eq({ 'archived' }, f.exclude.tag)
    H.eq({ 'canvas' }, f.exclude.file)
    H.eq({ 'output/my notes' }, f.include.path)
    H.eq({}, f.errors)
  end,
})

H.test('filter: reports unknown keys and empty values', {
  function()
    local f = Filter.parse('-color:red -path: ')
    H.eq(2, #f.errors)
  end,
})

H.test('filter: -path matches whole folders only', {
  function()
    local f = Filter.parse('-path:Input -path:Output/DailyNotes')
    H.ok(not Filter.match(f, note('Input/a.md')), 'Input/ excluded')
    H.ok(not Filter.match(f, note('output/dailynotes/2026-10-24.md')), 'case-insensitive')
    H.ok(Filter.match(f, note('Output/Input notes.md')), 'name containing Input kept')
    H.ok(Filter.match(f, note('InputX/a.md')), 'sibling folder kept')
  end,
})

H.test('filter: -tag matches the tag and its children', {
  function()
    local f = Filter.parse('-tag:#ARCHIVED')
    H.ok(not Filter.match(f, note('a.md', { 'archived' })), 'tag')
    H.ok(not Filter.match(f, note('a.md', { 'archived/2025' })), 'child tag')
    H.ok(Filter.match(f, note('a.md', { 'archivedx' })), 'other tag')
  end,
})

H.test('filter: -file matches a part of the file name', {
  function()
    local f = Filter.parse('-file:excalidraw')
    H.ok(not Filter.match(f, note('Output/Drawing.excalidraw.md')), 'excalidraw note')
    H.ok(Filter.match(f, note('excalidraw/a.md')), 'folder name is not the file name')
  end,
})

H.test('filter: positive terms keep only matches; OR within a key, AND across keys', {
  function()
    local f = Filter.parse('path:Output path:Input tag:#idea')
    H.ok(Filter.match(f, note('Output/a.md', { 'idea' })), 'both keys match')
    H.ok(Filter.match(f, note('Input/a.md', { 'idea/x' })), 'other path of the same key')
    H.ok(not Filter.match(f, note('Output/a.md', {})), 'tag key unmatched')
    H.ok(not Filter.match(f, note('GTD/a.md', { 'idea' })), 'path key unmatched')
  end,
})

H.test('filter: empty filter keeps everything', {
  function()
    H.ok(Filter.match(Filter.parse(''), note('any/a.md')))
  end,
})

-- A -- B -- C, A -> [[Missing]], D (Input) links to A, E is excluded but bridges A and F
local VAULT = '/v'
local NOTES = {
  ['/v/A.md'] = { stem = 'A', aliases = {}, tags = {}, links = { 'B', 'Missing', 'E' } },
  ['/v/sub/B.md'] = { stem = 'B', aliases = { 'Bee' }, tags = {}, links = { 'C#Heading' } },
  ['/v/C.md'] = { stem = 'C', aliases = {}, tags = {}, links = {} },
  ['/v/Input/D.md'] = { stem = 'D', aliases = {}, tags = {}, links = { 'sub/B.md', 'a' } },
  ['/v/E.md'] = { stem = 'E', aliases = {}, tags = { 'archived' }, links = { 'F' } },
  ['/v/F.md'] = { stem = 'F', aliases = {}, tags = {}, links = {} },
  ['/v/G.md'] = { stem = 'G', aliases = {}, tags = {}, links = { 'Bee' } },
}

local function labels(g)
  local out = {}
  for _, n in ipairs(g.nodes) do
    out[#out + 1] = n.label .. '@' .. n.depth
  end
  table.sort(out)
  return out
end

H.test('graph: BFS over links and backlinks up to depth, resolving names, paths and aliases', {
  function()
    local g = Graph.build({ notes = NOTES, vault = VAULT, center = '/v/A.md', depth = 1, filter = Filter.parse('') })
    H.eq({ 'A@0', 'B@1', 'D@1', 'E@1', 'Missing@1' }, labels(g))
    g = Graph.build({ notes = NOTES, vault = VAULT, center = '/v/A.md', depth = 2, filter = Filter.parse('') })
    H.eq({ 'A@0', 'B@1', 'C@2', 'D@1', 'E@1', 'F@2', 'G@2', 'Missing@1' }, labels(g))
  end,
})

H.test('graph: excluded notes are hidden and do not bridge; the center is always shown', {
  function()
    local g = Graph.build({
      notes = NOTES, vault = VAULT, center = '/v/A.md', depth = 3,
      filter = Filter.parse('-tag:#ARCHIVED -path:Input'),
    })
    H.eq({ 'A@0', 'B@1', 'C@2', 'G@2', 'Missing@1' }, labels(g))
    g = Graph.build({ notes = NOTES, vault = VAULT, center = '/v/E.md', depth = 1, filter = Filter.parse('-tag:#ARCHIVED') })
    H.eq({ 'A@1', 'E@0', 'F@1' }, labels(g))
  end,
})

H.test('graph: node kinds, edges without duplicates, unique hints', {
  function()
    local g = Graph.build({
      notes = NOTES, vault = VAULT, center = '/v/A.md', depth = 1, filter = Filter.parse(''),
      classify = function(rel)
        return vim.startswith(rel, 'Input/') and 'input' or 'note'
      end,
    })
    local by_label, hints = {}, {}
    for _, n in ipairs(g.nodes) do
      by_label[n.label] = n
      H.ok(not hints[n.hint], 'unique hint ' .. n.hint)
      hints[n.hint] = true
    end
    H.eq('center', by_label.A.kind)
    H.eq('input', by_label.D.kind)
    H.eq('missing', by_label.Missing.kind)
    H.eq(nil, by_label.Missing.path)
    H.eq('/v/sub/B.md', by_label.B.path)
    -- A-B, A-Missing, A-E, D-A, D-B: D links to B and to A (lower-case name)
    H.eq(5, #g.edges)
  end,
})

H.test('graph: two-character hints beyond the single-character set', {
  function()
    local notes = { ['/v/hub.md'] = { stem = 'hub', aliases = {}, tags = {}, links = {} } }
    for i = 1, 40 do
      notes[('/v/n%02d.md'):format(i)] = { stem = ('n%02d'):format(i), aliases = {}, tags = {}, links = { 'hub' } }
    end
    local g = Graph.build({ notes = notes, vault = VAULT, center = '/v/hub.md', depth = 1, filter = Filter.parse('') })
    local seen = {}
    for _, n in ipairs(g.nodes) do
      H.eq(2, #n.hint, 'hint length')
      H.ok(not seen[n.hint], 'unique ' .. n.hint)
      seen[n.hint] = true
    end
    H.eq(41, #g.nodes)
  end,
})

H.test('graph: DOT output escapes labels and roots twopi at the center', {
  function()
    local notes = {
      ['/v/A.md'] = { stem = 'A "quoted" \\ name', aliases = {}, tags = {}, links = { 'B' } },
      ['/v/B.md'] = { stem = 'B', aliases = {}, tags = {}, links = {} },
    }
    local g = Graph.build({ notes = notes, vault = VAULT, center = '/v/A.md', depth = 1, filter = Filter.parse('') })
    local dot = Graph.to_dot(g, { font = 'Test Font' })
    H.ok(dot:find('root=n1', 1, true), 'root')
    H.ok(dot:find('A \\"quoted\\" \\\\ name', 1, true), 'escaped label')
    H.ok(dot:find('fontname="Test Font"', 1, true), 'font')
    H.ok(dot:find('n1 -- n2', 1, true) or dot:find('n2 -- n1', 1, true), 'edge')
  end,
})

H.run()
