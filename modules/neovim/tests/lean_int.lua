-- Integration: lean.nvim as configured in dein_lazy.toml (run without --clean).
local H = dofile(vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h') .. '/helper.lua')

-- What a Lean buffer should look like once lean.nvim has taken it over
local PROBE = [[{
  ft = vim.bo.filetype,
  sourced = vim.fn['dein#is_sourced']('lean.nvim'),
  ftplugin = vim.bo.commentstring,
  infoview_map = vim.fn.maparg('<LocalLeader>i', 'n', false, true).buffer or 0,
  command = vim.fn.exists(':LeanInfoviewToggle'),
  enabled = vim.lsp.is_enabled('leanls'),
  msgs = vim.api.nvim_exec2('messages', { output = true }).output,
}]]

local function check(res)
  H.ok(type(res) == 'table', vim.inspect(res))
  H.eq('lean', res.ft, 'filetype')
  H.eq(1, res.sourced, 'lean.nvim sourced')
  H.eq('-- %s', res.ftplugin, "lean.nvim's ftplugin ran")
  H.eq(1, res.infoview_map, 'buffer-local infoview mapping')
  H.eq(2, res.command, ':LeanInfoviewToggle')
  H.eq(true, res.enabled, 'leanls enabled')
  H.ok(not res.msgs:find('rror'), res.msgs)
end

local function lean_file()
  local file = H.tmpdir() .. '/Test.lean'
  H.write(file, { 'theorem t : 1 + 1 = 2 := rfl' })
  return file
end

H.test('lean: not sourced before a Lean file is opened', {
  function()
    H.eq(0, vim.fn['dein#is_sourced']('lean.nvim'))
  end,
})

H.test('lean: a file given at startup is set up', {
  function()
    local out = vim.system({
      'nvim', '--headless', lean_file(),
      '-c', ('lua vim.defer_fn(function() io.stdout:write(vim.json.encode(%s)) vim.cmd("qa!") end, 3000)'):format(PROBE),
    }, { text = true }):wait(30000)
    local json = (out.stdout or ''):match('{.*}')
    check(json and vim.json.decode(json) or out.stdout)
  end,
})

H.test('lean: a file opened later is set up', {
  function()
    vim.cmd.edit(lean_file())
    return 500
  end,
  function()
    check(assert(loadstring('return ' .. PROBE))())
  end,
})

H.test('lean: leanls attaches when a toolchain is installed', {
  function()
    local ok = vim.fn.executable('lean') == 1
      and vim.system({ 'lean', '--version' }):wait(60000).code == 0
    if not ok then
      io.stdout:write('\nSKIP no Lean toolchain (run `elan default stable`)\n')
      return
    end
    H.ok(vim.wait(60000, function()
      return #vim.lsp.get_clients({ bufnr = 0, name = 'leanls' }) > 0
    end, 100), 'leanls attached')
  end,
})

H.run()
