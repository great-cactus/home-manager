-- Integration: NERDTree as configured in dein_lazy.toml (run without --clean).
-- Tests that need NERDTree unloaded come first.
local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h') .. '/helper.lua')

local function real(path)
  return vim.fn.resolve(vim.fn.fnamemodify(path, ':p')):gsub('/$', '')
end

-- A fresh tab with no tree; tabonly keeps the new tab, so its t: vars are empty
local function reset()
  vim.cmd('stopinsert')
  vim.cmd('silent! tabnew')
  vim.cmd('silent! tabonly!')
  vim.cmd('silent! only!')
end

-- root/.git (dir unless git_file), root/a/b/file.txt; returns root, file
local function repo(opts)
  opts = opts or {}
  local root = H.tmpdir() .. '/' .. (opts.name or 'repo')
  if opts.git_file then
    H.write(root .. '/.git', { 'gitdir: /nonexistent' })
  elseif opts.git ~= false then
    vim.fn.mkdir(root .. '/.git', 'p')
  end
  local file = root .. '/a/b/file.txt'
  H.write(file, { 'x' })
  return real(root), real(file)
end

local function tree_win()
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == 'nerdtree' then
      return win
    end
  end
end

local function tree_root()
  local win = tree_win()
  H.ok(win, 'a tree window is open')
  return vim.api.nvim_win_call(win, function()
    return real(vim.fn.eval('b:NERDTree.root.path.str()'))
  end)
end

local function selected()
  return real(vim.fn.eval('g:NERDTreeFileNode.GetSelected().path.str()'))
end

local function tree_lines()
  return vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(tree_win()), 0, -1, false)
end

local function has_line(pattern)
  for _, l in ipairs(tree_lines()) do
    if l:find(pattern) then
      return true
    end
  end
  return false
end

local function open_tree()
  H.feed('<Space>n')
  return 200
end

H.test('NERDTree is lazy: not sourced at startup, <leader>n is mapped', {
  function()
    H.eq(0, vim.fn['dein#is_sourced']('nerdtree'))
    H.ok(vim.fn.maparg('<Space>n', 'n') ~= '', '<leader>n is mapped')
  end,
})

H.test('nvim <dir> opens the tree in that window at startup', {
  function()
    local dir = real(H.tmpdir())
    local out = vim.system({
      'nvim', '--headless', dir,
      '+lua io.stdout:write(vim.bo.filetype .. "|" .. vim.fn.eval("b:NERDTree.root.path.str()") .. "|" .. vim.v.errmsg)',
      '+qa!',
    }, { text = true }):wait()
    H.eq('nerdtree|' .. dir .. '|', out.stdout)
  end,
})

H.test(':edit <dir> before NERDTree is loaded opens the tree', {
  function()
    reset()
    local dir = real(H.tmpdir())
    H.write(dir .. '/f.txt', { 'x' })
    vim.v.errmsg = ''
    vim.cmd('edit ' .. vim.fn.fnameescape(dir))
    H.eq('nerdtree', vim.bo.filetype)
    H.eq(dir, real(vim.fn.eval('b:NERDTree.root.path.str()')))
    H.eq('', vim.v.errmsg)
  end,
})

H.test('options are set explicitly', {
  function()
    H.eq(1, vim.g.NERDTreeHijackNetrw)
    H.eq(1, vim.g.NERDTreeQuitOnOpen)
    H.eq(0, vim.g.NERDTreeChDirMode)
    H.eq(0, vim.g.NERDTreeAutoCenter)
    H.eq(1, vim.g.NERDTreeMinimalUI)
    H.eq(1, vim.g.NERDTreeShowHidden)
    H.eq(1, vim.g.NERDTreeNaturalSort)
    H.eq(0, vim.g.NERDTreeCascadeSingleChildDir)
    H.eq(0, vim.g.NERDTreeCascadeOpenSingleChildDir)
    H.eq(1, vim.g.NERDTreeAutoDeleteBuffer)
    H.eq(0, vim.g.NERDTreeShowBookmarks)
    H.eq(vim.fn.stdpath('state') .. '/NERDTreeBookmarks', vim.g.NERDTreeBookmarksFile)
  end,
})

H.test('first open in a git repo roots at the git root and reveals the file', {
  function()
    reset()
    local root, file = repo({ name = 'my repo' }) -- a space in the path
    vim.cmd('edit ' .. vim.fn.fnameescape(file))
    return open_tree()
  end,
  function()
    H.eq('nerdtree', vim.bo.filetype, 'focus is in the tree')
    H.eq(real(vim.fn.fnamemodify(selected(), ':h:h:h')), tree_root())
    H.ok(selected():find('/a/b/file.txt$'), selected())
  end,
})

H.test('a .git file (worktree/submodule) also marks the root', {
  function()
    reset()
    local root, file = repo({ git_file = true })
    vim.cmd('edit ' .. vim.fn.fnameescape(file))
    vim.t.expect = root
    return open_tree()
  end,
  function()
    H.eq(vim.t.expect, tree_root())
    H.ok(not has_line('%.git'), '.git is hidden')
  end,
})

H.test('outside a git repo the root is the file directory', {
  function()
    reset()
    local _, file = repo({ git = false })
    vim.cmd('edit ' .. vim.fn.fnameescape(file))
    vim.t.expect = real(vim.fn.fnamemodify(file, ':h'))
    return open_tree()
  end,
  function()
    H.eq(vim.t.expect, tree_root())
    H.eq(real(vim.fn.expand('#:p')), selected())
  end,
})

H.test('opening a file closes the tree', {
  function()
    reset()
    local _, file = repo()
    vim.cmd('edit ' .. vim.fn.fnameescape(file))
    return open_tree()
  end,
  function()
    H.feed('<CR>')
    return 200
  end,
  function()
    H.eq(nil, tree_win())
    H.ok(vim.fn.expand('%:p'):find('/a/b/file.txt$'), vim.fn.expand('%:p'))
  end,
})

H.test('the root sticks: moving it does not touch cwd, reopening keeps it', {
  function()
    reset()
    local root, file = repo()
    H.write(root .. '/c/other.txt', { 'y' })
    vim.t.root, vim.t.other = root, root .. '/c/other.txt'
    vim.cmd('edit ' .. vim.fn.fnameescape(file))
    vim.t.cwd = vim.fn.getcwd()
    return open_tree()
  end,
  function()
    H.feed('u') -- root up one level
    return 200
  end,
  function()
    H.eq(real(vim.fn.fnamemodify(vim.t.root, ':h')), tree_root())
    vim.cmd('wincmd p')
    H.eq(vim.t.cwd, vim.fn.getcwd(), 'cwd follows the file, not the tree')
    vim.cmd('NERDTreeClose')
    vim.cmd('edit ' .. vim.fn.fnameescape(vim.t.other))
    return open_tree()
  end,
  function()
    H.eq(real(vim.fn.fnamemodify(vim.t.root, ':h')), tree_root())
    H.eq(vim.t.other, selected())
  end,
})

H.test('a file outside the current root re-roots at its parent', {
  function()
    reset()
    local _, file = repo()
    vim.cmd('edit ' .. vim.fn.fnameescape(file))
    return open_tree()
  end,
  function()
    vim.cmd('NERDTreeClose')
    local _, other = repo({ git = false })
    vim.t.expect = real(vim.fn.fnamemodify(other, ':h'))
    vim.cmd('edit ' .. vim.fn.fnameescape(other))
    return open_tree()
  end,
  function()
    H.eq(vim.t.expect, tree_root())
  end,
})

H.test('a new tab starts from its own git root', {
  function()
    reset()
    local _, file = repo()
    vim.cmd('edit ' .. vim.fn.fnameescape(file))
    return open_tree()
  end,
  function()
    local root, file = repo({ name = 'second' })
    vim.cmd('tabnew ' .. vim.fn.fnameescape(file))
    vim.t.expect = root
    return open_tree()
  end,
  function()
    H.eq(vim.t.expect, tree_root())
  end,
})

H.test('display: hidden files, no .git, no cascade, natural sort, no help line', {
  function()
    reset()
    local root = repo()
    H.write(root .. '/.hidden', { '' })
    H.write(root .. '/run2.dat', { '' })
    H.write(root .. '/run10.dat', { '' })
    vim.cmd('edit ' .. vim.fn.fnameescape(root .. '/a/b/file.txt'))
    return open_tree()
  end,
  function()
    local lines = tree_lines()
    H.ok(has_line('%.hidden'), '.hidden is shown')
    H.ok(not has_line('%.git'), '.git is hidden')
    H.ok(not has_line('a/b'), 'single-child dirs are not cascaded')
    H.ok(not has_line('Press %?'), 'no help line')
    H.ok(not has_line('up a dir'), 'no up-dir line')
    local r2, r10
    for i, l in ipairs(lines) do
      r2 = r2 or (l:find('run2%.dat') and i)
      r10 = r10 or (l:find('run10%.dat') and i)
    end
    H.ok(r2 and r10 and r2 < r10, vim.inspect(lines))
  end,
})

H.test('keys: unused ones are off, the rest are kept', {
  function()
    reset()
    local _, file = repo()
    vim.cmd('edit ' .. vim.fn.fnameescape(file))
    return open_tree()
  end,
  function()
    for _, key in ipairs({ 'cd', 'e', 'F', 'FL', 'B', 'gb', 'D' }) do
      H.eq('', vim.fn.maparg(key, 'n'), key .. ' is unmapped in the tree')
      H.ok(vim.fn.maparg('<Plug>(nerdtree-off-' .. key .. ')', 'n') ~= '', key .. ' moved to <Plug>')
    end
    for _, key in ipairs({ '<CR>', 'o', 'go', 'i', 's', 't', 'T', 'x', 'X', 'O', 'p', 'P', 'u', 'U', 'C', 'CD', 'I', 'f', 'A', 'r', 'R', 'm', 'q', '?' }) do
      H.ok(vim.fn.maparg(key, 'n'):find('nerdtree'), key .. ' is kept')
    end
  end,
})

H.test('menu: fs_menu items without exec_menuitem', {
  function()
    local keys = vim.fn.eval("map(copy(g:NERDTreeMenuItem.All()), 'v:val.shortcut')")
    for _, k in ipairs({ 'a', 'm', 'd' }) do
      H.ok(vim.tbl_contains(keys, k), k .. ' in ' .. vim.inspect(keys))
    end
    H.ok(not vim.tbl_contains(keys, '!'), 'no (!)Execute item')
    H.eq(0, vim.fn.exists('*NERDTreeExecFile'))
  end,
})

H.test('renaming an open file via the menu moves its buffer without a prompt', {
  function()
    reset()
    local _, file = repo()
    vim.t.old, vim.t.new = file, vim.fn.fnamemodify(file, ':h') .. '/renamed.txt'
    vim.cmd('edit ' .. vim.fn.fnameescape(file))
    return open_tree()
  end,
  function()
    H.feed('mm<C-u>' .. vim.t.new .. '<CR>')
    return 300
  end,
  function()
    H.eq(0, vim.fn.filereadable(vim.t.old), 'old file is gone')
    H.eq(1, vim.fn.filereadable(vim.t.new), 'new file exists')
    H.eq(-1, vim.fn.bufnr(vim.t.old), 'old buffer is gone')
    H.ok(vim.fn.bufnr(vim.t.new) > 0, 'buffer follows the new name')
  end,
})

H.test('<leader>n inside the tree closes it', {
  function()
    reset()
    local _, file = repo()
    vim.cmd('edit ' .. vim.fn.fnameescape(file))
    return open_tree()
  end,
  function()
    H.eq('nerdtree', vim.bo.filetype)
    return open_tree()
  end,
  function()
    H.eq(nil, tree_win())
  end,
})

H.test('<leader>n in an unnamed buffer opens the tree without an error', {
  function()
    reset()
    local root = repo()
    vim.cmd('cd ' .. vim.fn.fnameescape(root .. '/a'))
    vim.cmd('enew!')
    vim.t.expect = root
    vim.v.errmsg = ''
    return open_tree()
  end,
  function()
    H.eq(vim.t.expect, tree_root())
    H.eq('', vim.v.errmsg)
  end,
})

H.test('<leader>n in an unnamed buffer outside git opens the tree at cwd', {
  function()
    reset()
    local dir = real(H.tmpdir())
    vim.cmd('cd ' .. vim.fn.fnameescape(dir))
    vim.cmd('enew!')
    vim.t.expect = dir
    vim.v.errmsg = ''
    return open_tree()
  end,
  function()
    H.eq(vim.t.expect, tree_root())
    H.eq('', vim.v.errmsg)
  end,
})

H.test(':edit <dir> after NERDTree is loaded opens exactly one tree', {
  function()
    reset()
    local dir = real(H.tmpdir())
    H.write(dir .. '/f.txt', { 'x' })
    vim.v.errmsg = ''
    vim.cmd('edit ' .. vim.fn.fnameescape(dir))
    H.eq('nerdtree', vim.bo.filetype)
    H.eq(1, #vim.api.nvim_tabpage_list_wins(0))
    H.eq('', vim.v.errmsg)
  end,
})

H.run()
