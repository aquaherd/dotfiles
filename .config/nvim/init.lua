-- pvim profile: ~/.config/nvim carried over to native `vim.pack`, minus
--   * the completion engine (nvim-cmp + LuaSnip + cmp-* sources) -> built-in LSP completion
--   * agentic.nvim
--   * the nvim-treesitter plugin (22 MB + 12 MB of compiled parsers + a C
--     toolchain on install/update). Highlighting and folds come from Neovim's
--     built-in runtime, falling back to LSP semantic tokens / folding ranges.
-- first things first
-- cache compiled Lua modules (matters because every plugin loads at startup)
vim.loader.enable()
local g = vim.g
local opt = vim.opt
local o = vim.o
g.mapleader = ' '
g.maplocalleader = ' '
o.termguicolors = true     -- must be set before colorscheme loads
-- Compatibility shim for plugins still calling the deprecated vim.F.if_nil.
if vim.nonnil and vim.F and vim.F.if_nil then
	vim.F.if_nil = vim.nonnil
end
-- plugin manager: native `vim.pack` (Neovim 0.12+)
-- Plugins live in stdpath('data')/site/pack/core/opt and are all loaded at
-- startup: this profile trades lazy loading for a dependency-free setup.
-- `:PackUpdate` syncs from source, `:restart` picks up the new code.
local is_mac = vim.fn.has('mac') == 1
local fmt_by_ft = { sh = { 'shfmt' } } -- conform
local lsp_clients = vim.list_extend({ 'bashls', 'clangd', 'lua_ls' }, is_mac and { 'sourcekit' } or {})

-- lazy's `cond`: only install/load what this machine can actually use
local has_auto_dark = not (vim.fn.has('linux') == 1 or vim.fn.has('bsd') == 1)
	or vim.fn.executable('dbus-send') == 1
local has_timew = vim.fn.executable('timew') == 1

local gh = function(repo) return 'https://github.com/' .. repo .. '.git' end
local specs = {
	-- theme first: `colors/` must be resolvable before the :colorscheme below
	gh('olimorris/onedarkpro.nvim'),
	-- base
	gh('nvim-lua/plenary.nvim'),
	gh('nvim-tree/nvim-web-devicons'),
	gh('echasnovski/mini.icons'),
	-- git
	gh('lewis6991/gitsigns.nvim'),
	gh('NeogitOrg/neogit'),
	gh('sindrets/diffview.nvim'),
	-- pickers
	gh('nvim-telescope/telescope.nvim'),
	gh('jvgrootveld/telescope-zoxide'),
	gh('nvim-telescope/telescope-ui-select.nvim'),
	-- side panes
	gh('nvim-neo-tree/neo-tree.nvim'),
	gh('MunifTanjim/nui.nvim'),
	gh('miversen33/netman.nvim'),
	gh('akinsho/toggleterm.nvim'),
	gh('stevearc/aerial.nvim'),
	-- lsp
	gh('j-hui/fidget.nvim'),
	gh('stevearc/conform.nvim'),
	-- status / misc
	gh('nvim-lualine/lualine.nvim'),
	gh('minamorl/nvim-clean-paste'),
	gh('folke/which-key.nvim'),
}
if has_auto_dark then table.insert(specs, gh('f-person/auto-dark-mode.nvim')) end
if has_timew then table.insert(specs, gh('aquaherd/timewarrior.nvim')) end
vim.pack.add(specs)

-- lazy's `performance.rtp.disabled_plugins`, natively (before $VIMRUNTIME is sourced)
for _, name in ipairs({
	'gzip', 'matchit', 'matchparen', 'netrwPlugin', 'tarPlugin', 'tutor', 'zipPlugin',
}) do
	vim.g['loaded_' .. name] = 1
end

-- `:PackUpdate [plugin...]` — thin wrapper over the native updater
vim.api.nvim_create_user_command('PackUpdate', function(opts)
	vim.pack.update(#opts.fargs > 0 and opts.fargs or nil)
end, { nargs = '*', desc = 'Update plugins (vim.pack.update)' })

-- `:PackClean[!]` — delete plugin installations that are no longer in `specs`.
-- `vim.pack` never prunes on its own: dropping a spec only stops the plugin
-- from being loaded. `vim.pack.get()` also lists directories found on disk
-- (and lockfile entries not installed yet), so stray installs are caught too.
local function pack_orphans()
	local plugs = vim.pack.get()
	local n_active = 0
	local orphans = {}
	for _, plugin in ipairs(plugs) do
		local is_active = rawget(plugin, 'active') == true
		if is_active then
			n_active = n_active + 1
		else
			local spec = rawget(plugin, 'spec')
			local name = type(spec) == 'table' and spec.name or rawget(plugin, 'name')
			if type(name) == 'string' and name ~= '' then
				table.insert(orphans, name)
			end
		end
	end
	-- Safety: if `vim.pack.add()` failed half way (bad clone, no remote, ...),
	-- every installed plugin would look orphaned. Refuse to prune in that case.
	if n_active ~= #specs then
		error(('vim.pack.add() registered %d of %d specs; refusing to prune'):format(n_active, #specs))
	end
	return orphans
end

vim.api.nvim_create_user_command('PackClean', function(opts)
	local done, orphans = pcall(pack_orphans)
	if not done then
		vim.notify('PackClean: ' .. tostring(orphans), vim.log.levels.ERROR)
		return
	end
	if #orphans == 0 then
		vim.notify('PackClean: no orphaned plugins', vim.log.levels.INFO)
		return
	end
	table.sort(orphans)
	local dir = vim.fs.joinpath(vim.fn.stdpath('data'), 'site', 'pack', 'core', 'opt')
	if not opts.bang then
		local prompt = ('PackClean: delete %d orphaned plugin(s) from %s?\n\n%s')
			:format(#orphans, dir, table.concat(orphans, '\n'))
		if vim.fn.confirm(prompt, '&Delete\n&Cancel', 2) ~= 1 then
			vim.notify('PackClean: aborted', vim.log.levels.INFO)
			return
		end
	end
	local ok, err = pcall(vim.pack.del, orphans)
	if not ok then
		vim.notify('PackClean: ' .. tostring(err), vim.log.levels.ERROR)
		return
	end
	vim.notify(('PackClean: removed %s'):format(table.concat(orphans, ', ')), vim.log.levels.INFO)
end, { bang = true, desc = 'Delete installed plugins no longer in `specs`' })

-- keymaps (lazy's `keys` entries; eager loading needs no stub handler)
local map = function(lhs, rhs, desc) vim.keymap.set('n', lhs, rhs, { desc = desc }) end
-- git
map('<leader>cg', ':Gitsigns setqflist<cr>', 'git changes')
map('[c', ':Gitsigns prev_hunk<cr>', 'prev hunk')
map(']c', ':Gitsigns next_hunk<cr>', 'next hunk')
map('go', ':Neogit kind=auto<cr>', 'git open')
-- telescope
map('<leader><space>', ':Telescope<cr>', 'telescope')
map('<leader>F', ':Telescope find_files<cr>', 'ts: Find files')
map('<leader>G', ':Telescope live_grep<cr>', 'ts: Live grep')
map('<leader>W', ':Telescope lsp_dynamic_workspace_symbols<cr>', 'LSP: Workspace symbols')
map('<leader>b', ':Telescope buffers<cr>', 'ts: buffers')
map('<leader>o', ':Telescope oldfiles<cr>', 'ts: oldfiles')
map('<leader>R', ':Telescope resume<cr>', 'ts: resume')
map('<leader>s', ':Telescope lsp_document_symbols<cr>', 'LSP: Document Symbols')
map('<leader>z', ':Telescope zoxide list<cr>', 'ts: zoxide list')
-- terminal / misc
map('<A-t>', ':ToggleTerm<cr>', 'toggle terminal')
map('<leader>T', ':ToggleTerm<cr>', 'toggle terminal')
map('p', ":lua require('nvim-clean-paste').custom_paste()<cr>", 'clean paste')

-- setup (lazy's `opts` / `config` hooks, in dependency order)
-- theme
require('onedarkpro').setup({
	options = { transparency = false },
})
local function apply_theme()
	local ok, err = pcall(function()
		if vim.o.background == 'dark' then
			vim.cmd.colorscheme('onedark')
		else
			vim.cmd.colorscheme('onelight')
		end
	end)
	if not ok then vim.notify('onedarkpro: ' .. err, vim.log.levels.WARN) end
end
apply_theme()
vim.api.nvim_create_autocmd('OptionSet', {
	pattern = 'background',
	callback = apply_theme,
})

require('gitsigns').setup()
require('neogit').setup({})
require('neo-tree').setup({ sources = { 'filesystem', 'buffers', 'git_status', 'netman.ui.neo-tree' } })
require('toggleterm').setup()
require('fidget').setup({ notification = { override_vim_notify = true, }, })

-- telescope
local l = require("telescope.actions.layout")
local t = require('telescope')
t.setup {
	defaults = {
		mappings = {
			n = { ["<M-p>"] = l.toggle_preview },
			i = { ["<M-p>"] = l.toggle_preview },
		},
		file_ignore_patterns = { "%.jpg", "%.jpeg", "%.png", "%.otf", "%.ttf", ".git" },
		prompt_prefix = "   ",
		selection_caret = "  ",
		entry_prefix = "  ",
		layout_strategy = "flex",
		layout_config = { horizontal = { preview_width = 0.6, }, },
	},
	extensions = {
		zoxide = {},
		["ui-select"] = { require("telescope.themes").get_dropdown { }}
	},
}
t.load_extension("ui-select")
t.load_extension("zoxide")

-- aerial (LSP backend: does not need a treesitter parser)
local kmap=vim.api.nvim_buf_set_keymap
require('aerial').setup(
	{
		backends = { "lsp" },
		on_attach = function(bufnr)
			kmap(bufnr, 'n', '<leader>az', '<cmd>AerialToggle!<CR>', {})
			kmap(bufnr, 'n', '{', '<cmd>AerialPrev<CR>', {})
			kmap(bufnr, 'n', '}', '<cmd>AerialNext<CR>', {})
		end
	})

-- conform
require('conform').setup({
	formatters_by_ft = fmt_by_ft,
	default_format_opts = { lsp_format = "fallback" },
})
-- make = / =% / =G use conform (which uses LSP for lua/c/cpp)
vim.o.formatexpr = "v:lua.require'conform'.formatexpr()"

-- statusline (after the theme so lualine's 'auto' picks up onedark)
local lualine_y = { 'progress' }
if has_timew then table.insert(lualine_y, 'timewarrior') end
require('lualine').setup({
	options = { globalstatus = true, component_separators = '', section_separators = '' },
	extensions = { 'aerial', 'fugitive', 'toggleterm', 'quickfix' },
	sections = {
		lualine_c = { 'hostname', { 'filename', path = 1 }, 'aerial' },
		lualine_y = lualine_y,
	}
})

-- desktop dark mode
if has_auto_dark then
	require('auto-dark-mode').setup({
		set_dark_mode  = function() vim.o.background = 'dark' end,
		set_light_mode = function() vim.o.background = 'light' end,
		update_interval = 3000,
	})
end

-- which-key
local wk = require("which-key")
if g.neovide then
	local zm = function() g.neovide_scale_factor = g.neovide_scale_factor - 0.1 end
	local zp = function() g.neovide_scale_factor = g.neovide_scale_factor + 0.1 end
	local zr = function() g.neovide_scale_factor = 1 end
	local fs = function() g.neovide_fullscreen = not g.neovide_fullscreen end
	wk.add({
		{ "<C-ScrollWheelDown>", zm, desc = "neovide: zoom --" },
		{ "<C-ScrollWheelUp>",   zp, desc = "neovide: zoom ++" },
		{ "zm",                  zm, desc = "neovide: zoom --" },
		{ "zp",                  zp, desc = "neovide: zoom ++" },
		{ "zr",                  zr, desc = "neovide: zoom reset" },
		{ "<F11>",               fs, desc = "neovide: toggle fullscreen" },
	})
end
wk.add({
	{
		mode = { "n" }, --normal mode
		{ "\\b",":let &background=(&background==#'dark'?'light':'dark')<cr>",desc="toggle background" },
		{ "<A-down>",   ":wincmd j<cr>",       desc = "window down" },
		{ "<A-left>",   ":wincmd h<cr>",       desc = "window left" },
		{ "<A-right>",  ":wincmd l<cr>",       desc = "window right" },
		{ "<A-up>",     ":wincmd k<cr>",       desc = "window up" },
		{ "<AS-down>",  ":wincmd -<cr>",       desc = "resize window down" },
		{ "<AS-left>",  ":wincmd <<cr>",       desc = "resize window left" },
		{ "<AS-right>", ":wincmd ><cr>",       desc = "resize window right" },
		{ "<AS-up>",    ":wincmd +<cr>",       desc = "resize window up" },
		{ "<C-n>",      ":cnext<cr>",          desc = "qflist next" },
		{ "<C-p>",      ":cprev<cr>",          desc = "qflist prev" },
		{ "<C-s>",      ":w<cr>",              desc = "save" },
		{ "<leader>e",  ":Neotree toggle<cr>", desc = "tree" },
	},
	{
		mode = { "i" }, --insert mode
		{ "<C-a>", "<Home>",  desc = "go home" },
		{ "<C-b>", "<left>",  desc = "left" },
		{ "<C-e>", "<End>",   desc = "go end" },
		{ "<C-f>", "<right>", desc = "right" },
	},
	{
		mode = { "t" }, --terminal mode
		{ "<A-down>", "<C-\\><C-n><C-W>j",              desc = "window down" },
		{ "<A-t>",    "<C-\\><C-n><Cmd>ToggleTerm<CR>", desc = "toggle terminal" },
		{ "<A-up>",   "<C-\\><C-n><C-W>k",              desc = "window up" },
		{ "<C-h>",    "<C-\\><C-n><C-W>h",              desc = "window left" },
		{ "<C-j>",    "<C-\\><C-n><C-W>j",              desc = "window down" },
		{ "<C-k>",    "<C-\\><C-n><C-W>k",              desc = "window up" },
		{ "<C-l>",    "<C-\\><C-n><C-W>l",              desc = "window right" },
		{ "<Esc>",    "<C-\\><C-n>",                    desc = "normal mode" },
	}
})
-- timew mappings only exist when the plugin is installed
if has_timew then
	wk.add({
		mode = { 'n' },
		{ '<leader>t', nil, desc = 'timew' },
		{ '<leader>tb', ':TimewarriorStartPicker<cr>', desc = 'timew start' },
		{ '<leader>td', ':TimewarriorToday<cr>', desc = 'timew today' },
		{ '<leader>te', ':TimewarriorStop<cr>', desc = 'timew stop' },
	})
end
-- treesitter / LSP features (no nvim-treesitter plugin)
-- Parsers live in stdpath('data')/site/parser, queries come from the runtime.
-- Highlighting is treesitter, refined by LSP semantic tokens where the server has them.
-- Folds use treesitter when a parser exists, otherwise LSP `foldingRange`.
-- Completion is LSP-driven with autotrigger (see LspAttach below).
vim.treesitter.language.register('bash', 'sh')
vim.treesitter.language.register('json', 'jsonc') -- .json is mapped to filetype jsonc

--- Point a buffer's windows at the best available fold provider.
local apply_foldexpr = function(buf)
	local expr
	if pcall(vim.treesitter.get_parser, buf) then
		expr = 'v:lua.vim.treesitter.foldexpr()'
	elseif #vim.lsp.get_clients({ bufnr = buf, method = 'textDocument/foldingRange' }) > 0 then
		expr = 'v:lua.vim.lsp.foldexpr()'
	else
		return
	end
	for _, win in ipairs(vim.fn.win_findbuf(buf)) do
		vim.wo[win].foldmethod = 'expr'
		vim.wo[win].foldexpr = expr
	end
end

vim.api.nvim_create_autocmd('FileType', {
	group = vim.api.nvim_create_augroup('ts-auto-start', { clear = true }),
	callback = function(ctx)
		pcall(vim.treesitter.start, ctx.buf)
		apply_foldexpr(ctx.buf)
	end,
})
-- unfinished business
-- basic
o.mouse = 'a'
o.title = true
o.clipboard = 'unnamedplus'

-- Clipboard over SSH/mosh.
--
-- Copy: store the text in tmux's paste buffer and emit OSC 52 straight to the
-- tmux client TTY, which mosh forwards to Alacritty. The direct write avoids
-- depending on tmux's cached Ms capability (a stale Ms silently swallowed every
-- copy); the tmux buffer is what paste reads.
--
-- Paste: never use an OSC 52 read query. mosh 1.4 only implements OSC 52
-- *copy*; its terminal emulator has no query/reply path, and Alacritty denies
-- OSC 52 reads by default (`terminal.osc52 = "OnlyCopy"`). Such a query is
-- never answered, so Neovim blocks for 10s ("Waiting for OSC 52 response...").
-- Read tmux's newest paste buffer instead: it is local, takes ~3ms and can never
-- hang. To insert text copied outside the terminal, use the terminal's own
-- paste key (Ctrl+Shift+V / Shift+Insert); it arrives as a bracketed paste and
-- needs no clipboard provider at all.
local has_display = vim.env.WAYLAND_DISPLAY ~= nil or vim.env.DISPLAY ~= nil
if not has_display then
  local osc52 = require('vim.ui.clipboard.osc52')

  if vim.env.TMUX ~= nil then
    local function client_tty()
      local handle = io.popen('tmux display -p "#{client_tty}" 2>/dev/null')
      if not handle then
        return nil
      end
      local tty = handle:read('*a'):gsub('%s+', '')
      handle:close()
      return tty ~= '' and tty or nil
    end

    local function tmux_copy(lines)
      local text = table.concat(lines, '\n')
      -- Keep tmux's paste buffer in sync: this is what `paste` reads below and
      -- what `prefix ]` pastes.
      vim.fn.system({ 'tmux', 'load-buffer', '-' }, text)
      -- Emit OSC 52 straight to the tmux client TTY. Going through tmux depends
      -- on its cached Ms capability, which can be stale after a config reload
      -- and is also what silently broke copy before. This direct path is the
      -- one that actually reaches Alacritty through mosh.
      local tty = client_tty()
      if tty then
        local f = io.open(tty, 'w')
        if f then
          f:write('\027]52;c;' .. vim.base64.encode(text) .. '\027\\')
          f:close()
          return
        end
      end
      osc52.copy('+')(lines) -- fallback: normal OSC 52 through the pane
    end

    local function tmux_paste()
      local lines = vim.fn.systemlist({ 'tmux', 'save-buffer', '-' })
      if vim.v.shell_error ~= 0 then
        return {}
      end
      -- systemlist() drops the final newline; drop the empty line left over
      -- from linewise buffers so a normal `p` does not paste a blank line.
      if #lines > 0 and lines[#lines] == '' then
        lines[#lines] = nil
      end
      return lines
    end

    vim.g.clipboard = {
      name = 'tmux (OSC 52 copy, buffer paste)',
      copy = {
        ['+'] = tmux_copy,
        ['*'] = tmux_copy,
      },
      paste = {
        ['+'] = tmux_paste,
        ['*'] = tmux_paste,
      },
    }
  else
    -- Straight SSH/mosh: the built-in provider is the best effort. It needs a
    -- terminal that answers OSC 52 reads (e.g. Alacritty with
    -- `terminal.osc52 = "CopyPaste"`); otherwise use the terminal paste key.
    vim.g.clipboard = {
      name = 'OSC 52',
      copy = {
        ['+'] = osc52.copy('+'),
        ['*'] = osc52.copy('*'),
      },
      paste = {
        ['+'] = osc52.paste('+'),
        ['*'] = osc52.paste('*'),
      },
    }
  end
end
o.swapfile = false
o.undofile = true
o.cmdheight = 1
o.showmode = false
-- timeout stuff
o.updatetime = 300
o.timeout = true
o.timeoutlen = 500
o.ttimeoutlen = 10
-- status, tab, number, sign line
o.ruler = false
o.laststatus = 3
-- opt.winbar = '%t'
o.showtabline = 1
o.number = true
o.numberwidth = 1
o.relativenumber = true
o.signcolumn = "yes"
o.wildmode = 'longest:full'
-- window, buffer, tabs
o.splitbelow = true
o.splitright = true
o.hidden = true
-- opt.fillchars.vert = "│"
o.cursorline = true
o.scrolloff = 8
-- text formatting (shiftwidth, tabstops etc: use .editorconfig, .clangd or modeline)
o.smartindent = true
o.showmatch = true
o.smartcase = true
opt.whichwrap:append "<>[]hl"
opt.completeopt = { 'menu', 'menuone', 'noselect', 'popup' } -- built-in LSP completion (no nvim-cmp)
-- remove intro
opt.shortmess:append "sI"
g.loaded_node_provider = 0
g.loaded_perl_provider = 0
g.loaded_python3_provider = 0
g.loaded_ruby_provider = 0
-- neovide
if g.neovide then
	g.neovide_cursor_animation_length = 0.01
	g.neovide_padding_bottom = 18
	g.neovide_padding_left = 18
	g.neovide_padding_right = 18
	g.neovide_padding_top = 18
	g.neovide_remember_window_size = true
	g.neovide_scale_factor = 1.0
	g.neovide_theme = 'auto'
	g.neovide_opacity = 0.95
end
-- Auto commands
local user_group = vim.api.nvim_create_augroup('UserCommands', { clear = true })
-- Sync terminal pty size to its window on open and resize
local function resize_terminal(buf)
	vim.schedule(function()
		if not vim.api.nvim_buf_is_valid(buf) then return end
		if vim.bo[buf].buftype ~= 'terminal' then return end
		local chan = vim.bo[buf].channel
		if not chan or chan <= 0 then return end
		local wins = vim.fn.win_findbuf(buf)
		if #wins > 0 then
			pcall(vim.fn.jobresize, chan,
				vim.api.nvim_win_get_width(wins[1]),
				vim.api.nvim_win_get_height(wins[1]))
		end
	end)
end
vim.api.nvim_create_autocmd('TermOpen', {
	group = user_group,
	callback = function(ev) resize_terminal(ev.buf) end,
})
vim.api.nvim_create_autocmd('WinResized', {
	group = user_group,
	callback = function()
		local windows = vim.v.event and vim.v.event.windows or {}
		for _, buf in ipairs(vim.tbl_map(vim.api.nvim_win_get_buf, windows)) do
			resize_terminal(buf)
		end
	end,
})
vim.api.nvim_create_autocmd('TextYankPost', {
	desc = 'Highlight on yank',
	callback = function()
		vim.hl.hl_op({ higroup = 'Visual', timeout = 300 })
	end,
	group = user_group,
	pattern = '*',
})
vim.api.nvim_create_autocmd('FileType', {
	pattern = { 'help', 'man', 'qflist' },
	group = user_group,
	command = 'nnoremap <buffer> q <cmd>quit<cr>'
})
vim.api.nvim_create_autocmd('VimLeave', {
	group = user_group,
	command = 'set guicursor= | call chansend(v:stderr, "\x1b[ q")'
})
vim.api.nvim_create_autocmd('LspAttach', {
	group = user_group,
	callback = function(args)
		-- re-assert conform's formatexpr; vim.lsp.set_defaults() overrides it on every attach
		vim.bo[args.buf].formatexpr = "v:lua.require'conform'.formatexpr()"
		-- completion: drive the built-in completion menu from LSP, if it can complete
		local client = vim.lsp.get_client_by_id(args.data.client_id)
		if client and client:supports_method('textDocument/completion', args.buf) then
			vim.lsp.completion.enable(true, client.id, args.buf, { autotrigger = true })
		end
		-- highlighting: semantic tokens refine (or replace) treesitter colours
		if client and client:supports_method('textDocument/semanticTokens/full', args.buf) then
			vim.lsp.semantic_tokens.enable(true, { bufnr = args.buf, client_id = client.id })
		end
		-- folds: fall back to LSP ranges when no treesitter parser is installed
		apply_foldexpr(args.buf)
		local nset = function(keys, func, desc)
			vim.keymap.set('n', keys, func, { buf = args.buf, silent = true, desc = desc })
		end
		nset('gD', vim.lsp.buf.declaration, 'LSP: goto declaration')
		nset('gd', vim.lsp.buf.definition, 'LSP: goto definition')
		nset('grQ', vim.diagnostic.setqflist, 'diagnostic setqflist')
		nset('grf', function() require 'conform'.format({ lsp_format = "fallback" }); end, 'Format (buffer)')
		nset('grh', vim.diagnostic.open_float, 'diagnostic float')
		nset('grq',
			function()
				vim.fn.setqflist(vim.diagnostic.toqflist(vim.diagnostic.get(0)), 'r'); vim.api
				.nvim_command('botright cwindow');
			end, 'diagnostic setqflist current buffer')
		nset('gH',
			function()
				vim.diagnostic.config({
					virtual_text = not vim.diagnostic.config().virtual_text,
					virtual_lines = not
						vim.diagnostic.config().virtual_lines,
				});
			end, 'toggle hints')
		nset('gS', function()
			if vim.diagnostic.is_enabled() then
				vim.diagnostic.enable(false)
			else
				vim.diagnostic.enable()
			end
		end, 'toggle diagnostic')
	end,
})

-- custom filetypes
vim.filetype.add({
	extension = {
		mke = "make",
		json = "jsonc",
	},
	pattern = {
		["eswbuild"] = "sh",
		[".clang.*"] = "yaml",
	}
})
-- lsp setup
vim.lsp.enable(lsp_clients)
vim.api.nvim_create_user_command("LspInfo", ":checkhealth vim.lsp", { desc = "Check LSP" })
-- dispatch left of the dial
vim.api.nvim_set_hl(0, 'NeoTreeNormal', { bg = 'NONE' })
vim.cmd.aunmenu([[PopUp.How-to\ disable\ mouse]])
vim.cmd.amenu([[PopUp.:Inspect <Cmd>Inspect<CR>]])
vim.cmd.amenu([[PopUp.:Telescope <Cmd>Telescope<CR>]])
vim.diagnostic.config({
	virtual_text = true,
	virtual_lines = false,
	signs = {
		text = {
			[vim.diagnostic.severity.ERROR] = '✘ ',
			[vim.diagnostic.severity.WARN] = '▲ ',
			[vim.diagnostic.severity.INFO] = '󰋽 ',
			[vim.diagnostic.severity.HINT] = '󰌶 ',
		},
	},
	float = {
		border = "single",
		source = "if_many"
	},
})
-- folds available (treesitter, or LSP `foldingRange` for parser-less buffers),
-- but everything starts open: foldlevelstart=99 means no buffer opens folded.
vim.opt.foldenable     = true
vim.opt.foldlevel      = 99
vim.opt.foldlevelstart = 99

