-- Local note graph: resolve [[links]] from the vault index, walk links and
-- backlinks from a center note up to a depth, and render Graphviz DOT for twopi.
local Filter = require("plugins.obsidian_graph.filter")

local M = {}

local HINT_CHARS = "asdfghjklqwertyuiopzxcvbnm"
local LABEL_WIDTH = 18 -- characters per label line, at most two lines

local function strip_md(s)
  return (s:gsub("%.md$", ""))
end

-- Name lookups: vault-relative path, file name, alias. Ties go to the shortest path.
local function lookups(notes, vault)
  local by_rel, by_stem, by_alias = {}, {}, {}
  local function put(map, key, path)
    local cur = map[key]
    if not cur or #path < #cur or (#path == #cur and path < cur) then
      map[key] = path
    end
  end
  local prefix = vault:gsub("/+$", "") .. "/"
  for path, note in pairs(notes) do
    by_rel[strip_md(path:sub(#prefix + 1)):lower()] = path
    put(by_stem, note.stem:lower(), path)
    for _, alias in ipairs(note.aliases or {}) do
      put(by_alias, alias:lower(), path)
    end
  end
  return by_rel, by_stem, by_alias
end

local function resolver(notes, vault)
  local by_rel, by_stem, by_alias = lookups(notes, vault)
  local cache = {}
  return function(target)
    local key = strip_md(vim.trim(target:gsub("[|#^].*$", "")):lower())
    if cache[key] == nil then
      local path = by_rel[key]
      if not path and key:find("/", 1, true) then
        -- A partial path such as [[sub/Note]]: the shortest path ending with it
        for rel, p in pairs(by_rel) do
          if vim.endswith(rel, "/" .. key) and (not path or #p < #path) then
            path = p
          end
        end
      end
      cache[key] = path or by_stem[key] or by_alias[key] or false
    end
    return cache[key] or nil, key
  end
end

-- Undirected adjacency; unresolved targets become "missing:<name>" nodes.
local function adjacency(notes, vault)
  local resolve = resolver(notes, vault)
  local adj, missing_label = {}, {}
  local function link(a, b)
    if a == b then
      return
    end
    adj[a] = adj[a] or {}
    adj[b] = adj[b] or {}
    adj[a][b], adj[b][a] = true, true
  end
  for path, note in pairs(notes) do
    for _, target in ipairs(note.links or {}) do
      local dest, key = resolve(target)
      if not dest then
        dest = "missing:" .. key
        missing_label[dest] = missing_label[dest] or strip_md(vim.trim(target:gsub("[|#^].*$", "")))
      end
      link(path, dest)
    end
  end
  return adj, missing_label
end

local function hints(n)
  local list = {}
  local k = #HINT_CHARS
  if n <= k then
    for i = 1, n do
      list[i] = HINT_CHARS:sub(i, i)
    end
  else
    for i = 1, math.min(n, k * k) do
      local a, b = math.floor((i - 1) / k) + 1, (i - 1) % k + 1
      list[i] = HINT_CHARS:sub(a, a) .. HINT_CHARS:sub(b, b)
    end
  end
  return list
end

-- opts: notes (index.notes), vault, center (abs path), depth, filter,
--       classify(rel) -> kind (optional, default "note")
-- returns { nodes = { id, label, path?, rel?, depth, kind, hint }, edges = { {id, id} } }
function M.build(opts)
  local notes, vault = opts.notes, opts.vault
  local prefix = vault:gsub("/+$", "") .. "/"
  local adj, missing_label = adjacency(notes, vault)
  local function rel_of(path)
    return path:sub(#prefix + 1)
  end
  local function allowed(path)
    local note = notes[path]
    if path == opts.center or not note then
      return true -- the center and unresolved targets are never filtered
    end
    return Filter.match(opts.filter, { rel = rel_of(path), tags = note.tags or {} })
  end

  local depth_of, order = { [opts.center] = 0 }, { opts.center }
  local frontier = { opts.center }
  for d = 1, opts.depth do
    local next_frontier = {}
    for _, path in ipairs(frontier) do
      for other in pairs(adj[path] or {}) do
        if depth_of[other] == nil and allowed(other) then
          depth_of[other] = d
          order[#order + 1] = other
          next_frontier[#next_frontier + 1] = other
        end
      end
    end
    frontier = next_frontier
  end

  local nodes = {}
  for _, key in ipairs(order) do
    local note = notes[key]
    local node = { depth = depth_of[key] }
    if note then
      node.path, node.rel, node.label = key, rel_of(key), note.stem
      node.kind = key == opts.center and "center" or (opts.classify and opts.classify(node.rel)) or "note"
    else
      node.label, node.kind = missing_label[key], "missing"
    end
    node.key = key
    nodes[#nodes + 1] = node
  end
  table.sort(nodes, function(a, b)
    if a.depth ~= b.depth then
      return a.depth < b.depth
    end
    return a.label:lower() < b.label:lower()
  end)
  local id_of = {}
  for i, node in ipairs(nodes) do
    node.id = "n" .. i
    id_of[node.key] = node.id
  end
  for i, hint in ipairs(hints(#nodes)) do
    nodes[i].hint = hint
  end

  local edges = {}
  for i, node in ipairs(nodes) do
    for other in pairs(adj[node.key] or {}) do
      local j = id_of[other] and tonumber(id_of[other]:sub(2))
      if j and j > i then
        edges[#edges + 1] = { node.id, id_of[other] }
      end
    end
  end
  table.sort(edges, function(a, b)
    return a[1] .. " " .. a[2] < b[1] .. " " .. b[2]
  end)
  return { nodes = nodes, edges = edges }
end

local function escape(s)
  return (s:gsub("\\", "\\\\"):gsub('"', '\\"'))
end

-- Up to two lines of LABEL_WIDTH characters; the rest is cut with an ellipsis.
local function wrap(label)
  local n = vim.fn.strchars(label)
  if n <= LABEL_WIDTH then
    return escape(label)
  end
  local second = vim.fn.strcharpart(label, LABEL_WIDTH, LABEL_WIDTH)
  if n > 2 * LABEL_WIDTH then
    second = vim.fn.strcharpart(second, 0, LABEL_WIDTH - 1) .. "…"
  end
  return escape(vim.fn.strcharpart(label, 0, LABEL_WIDTH)) .. "\\n" .. escape(second)
end

local STYLE = {
  center = 'fillcolor="#a882ff", width=0.32, fontcolor="#ffffff", fontsize=12',
  note = 'fillcolor="#9a9a9a", width=0.2',
  daily = 'fillcolor="#5b8a72", width=0.16',
  input = 'fillcolor="#c9a45c", width=0.16',
  missing = 'fillcolor="#555555", width=0.16, fontcolor="#8a8a8a"',
}

-- opts: font, ranksep (inches between rings), sep (points of margin around nodes)
function M.to_dot(g, opts)
  opts = opts or {}
  local out = {
    "graph G {",
    ('  root=%s; ranksep=%.2f; overlap=%s; sep="+%d"; splines=true;'):format(
      g.nodes[1] and g.nodes[1].id or "n1", opts.ranksep or 1.6,
      (opts.sep or 0) > 0 and "prism" or "true", opts.sep or 0),
    '  bgcolor="#1e1e1e"; pad=0.4; dpi=150;',
    ('  node [shape=circle, style=filled, label="", fixedsize=true, color="#1e1e1e", fontname="%s", fontsize=10, fontcolor="#d4d4d4"];')
      :format(escape(opts.font or "sans-serif")),
    '  edge [color="#4a4a4a", penwidth=1.1];',
  }
  for _, node in ipairs(g.nodes) do
    local prefix = node.hint and ("[" .. node.hint .. "] ") or ""
    out[#out + 1] = ('  %s [xlabel="%s%s", %s];'):format(node.id, prefix, wrap(node.label), STYLE[node.kind] or STYLE.note)
  end
  for _, e in ipairs(g.edges) do
    out[#out + 1] = ("  %s -- %s;"):format(e[1], e[2])
  end
  out[#out + 1] = "}"
  return table.concat(out, "\n")
end

return M
