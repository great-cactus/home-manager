-- SKK input with skkelua.nvim (replaces denops-based skkeleton).
local M = {}

local dict_dir = vim.fn.expand('~/.cache/dein/repos/github.com/skk-dev/dict')

function M.setup()
  -- Before config(): it resolves the kana table to henkanFirst.
  require('plugins.skk_zenz').install({
    -- localhost, not 127.0.0.1: the server may listen on ::1 only
    endpoint = 'http://localhost:8081',
    timeout_ms = 1000,
    fallback = true,
    fallback_timeout_ms = 500,
    context_lines = 5,
    rerank_k = 5,
  })

  require('skkelua').config({
    globalDictionaries = { dict_dir .. '/SKK-JISYO.L' },
    sources = { 'skk_dictionary', 'google_japanese_input' },
    -- words learned with skkeleton
    userDictionary = vim.fn.expand('~/.skkeleton'),
    completionRankFile = vim.fs.joinpath(vim.fn.stdpath('state'), 'skkelua', 'rank'),
    completion = { enabled = true },
    registerConvertResult = true,
    eggLikeNewline = true,
  })

  -- The blink.cmp menu would fight the pre-edit (config.completion checks
  -- b:completion_disabled); skkelua's own candidates still come through its
  -- in-process LSP and the builtin popup.
  local group = vim.api.nvim_create_augroup('SkkCompletion', { clear = true })
  vim.api.nvim_create_autocmd('User', {
    group = group,
    pattern = 'skkelua-enable-pre',
    callback = function()
      vim.b.completion_disabled = true
      local blink = package.loaded['blink.cmp']
      if blink then
        blink.hide()
      end
    end,
  })
  vim.api.nvim_create_autocmd('User', {
    group = group,
    pattern = 'skkelua-disable-post',
    callback = function()
      vim.b.completion_disabled = nil
    end,
  })

  -- skkelua's candidates are shown on <Tab> only: the menu rebuilt on every
  -- kana flickers. Without trigger characters the builtin client has nothing
  -- to autotrigger on (they are read when skkelua enables completion, after
  -- this autocmd).
  vim.api.nvim_create_autocmd('LspAttach', {
    group = group,
    callback = function(ev)
      local client = vim.lsp.get_client_by_id(ev.data.client_id)
      local provider = client and client.name == 'skkelua' and client.server_capabilities.completionProvider
      if provider then
        provider.triggerCharacters = {}
      end
    end,
  })
  vim.api.nvim_create_autocmd('User', {
    group = group,
    pattern = 'skkelua-enable-post',
    callback = function()
      M.map_tab('<Tab>', '<C-n>')
      M.map_tab('<S-Tab>', '<C-p>')
    end,
  })
end

local COMPLETION_PHASES = { ['input:okurinasi'] = true, ['input:okuriari'] = true, henkan = true }

local function termcode(keys)
  return vim.api.nvim_replace_termcodes(keys, true, true, true)
end

-- Wrap skkelua's :lmap of `lhs`: with the menu shown it moves the selection,
-- in a conversion (▽/▼) it opens the menu, otherwise skkelua handles it.
-- skkelua clears its :lmap on disable, so this is redone on every enable.
function M.map_tab(lhs, nav)
  local orig = vim.fn.maparg(lhs, 'l', false, true)
  if not orig.callback then
    return
  end
  local open = termcode("<Cmd>lua require('skkelua.lsp').trigger()<CR>")
  nav = termcode(nav)
  vim.keymap.set('l', lhs, function()
    if vim.api.nvim_get_mode().mode:sub(1, 1) == 'i' then
      if vim.fn.pumvisible() == 1 then
        return nav
      end
      if lhs == '<Tab>' and COMPLETION_PHASES[require('skkelua').phase()] then
        return open
      end
    end
    return orig.callback()
  end, { buffer = true, expr = true, replace_keycodes = false, nowait = true, silent = true, desc = orig.desc })
end

return M
