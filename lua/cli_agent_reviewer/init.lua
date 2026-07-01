-- cli_agent_reviewer/lua/cli_agent_reviewer/init.lua
-- Modul utama: logika review, accept, reject
-- Support: modifikasi file existing + pembuatan file baru

local M = {}

-- State per buffer: { bufnr -> { draft_path, orig_path, view_mode, is_new_file, ... } }
local review_state = {}

local function get_config()
	return require("cli_agent_reviewer.config").options
end

local function get_diff()
	return require("cli_agent_reviewer.diff")
end

local function get_watcher()
	return require("cli_agent_reviewer.watcher")
end

-- ─── Helpers ────────────────────────────────────────────────────────────────

---@param msg string
---@param level? integer
local function notify(msg, level)
	local cfg = get_config()
	level = level or vim.log.levels.INFO
	if cfg.notification_style == "notify" then
		vim.notify(msg, level, { title = "cli-agent-reviewer" })
	elseif cfg.notification_style == "echo" then
		local hl = level == vim.log.levels.ERROR and "ErrorMsg" or "Normal"
		vim.api.nvim_echo({ { msg, hl } }, true, {})
	end
end

---@param prompt string
---@return boolean
local function confirm(prompt)
	return vim.fn.confirm(prompt, "&Ya\n&Tidak", 2) == 1
end

---@param bufnr integer
---@return string|nil
local function get_buf_filepath(bufnr)
	local path = vim.api.nvim_buf_get_name(bufnr)
	if path == "" then
		return nil
	end
	return vim.fn.fnamemodify(path, ":p")
end

---@param orig_path string
---@return string
local function get_draft_path(orig_path)
	return orig_path .. get_config().draft_suffix
end

---@param path string
---@return string|nil, string|nil
local function read_file(path)
	local fd = io.open(path, "r")
	if not fd then
		return nil, "Tidak bisa membuka file: " .. path
	end
	local content = fd:read("*a")
	fd:close()
	return content, nil
end

---@param path string
---@param content string
---@return boolean, string|nil
local function write_file(path, content)
	local fd = io.open(path, "w")
	if not fd then
		return false, "Tidak bisa menulis ke file: " .. path
	end
	fd:write(content)
	fd:close()
	return true, nil
end

local function delete_file(path)
	os.remove(path)
end

--- Buat direktori secara rekursif jika belum ada
---@param path string  path file (bukan direktori)
local function ensure_parent_dir(path)
	local dir = vim.fn.fnamemodify(path, ":h")
	if vim.fn.isdirectory(dir) == 0 then
		vim.fn.mkdir(dir, "p")
	end
end

local function close_diff_win(bufnr)
	local state = review_state[bufnr]
	if state and state.diff_winnr and vim.api.nvim_win_is_valid(state.diff_winnr) then
		vim.api.nvim_win_close(state.diff_winnr, true)
	end
end

-- ─── Review untuk file BARU (belum ada di disk) ─────────────────────────────

--- Buka draft file baru dalam vsplit — kiri kosong, kanan isi draft (semua hijau)
---@param orig_path string   path file yang AKAN dibuat
---@param draft_path string  path file draft
---@param draft_content string
local function open_new_file_diff(orig_path, draft_path, draft_content)
	-- Buka buffer kosong di kiri (mewakili "file belum ada")
	vim.cmd("enew")
	local empty_bufnr = vim.api.nvim_get_current_buf()
	vim.api.nvim_buf_set_name(empty_bufnr, orig_path .. " [belum ada]")
	vim.bo[empty_bufnr].buftype = "nofile"
	vim.bo[empty_bufnr].bufhidden = "wipe"
	vim.bo[empty_bufnr].modifiable = false

	-- Set filetype supaya syntax highlight sesuai
	local ext = vim.fn.fnamemodify(orig_path, ":e")
	if ext ~= "" then
		pcall(function()
			vim.bo[empty_bufnr].filetype = ext
		end)
	end

	-- Buka draft di split kanan
	vim.cmd("rightbelow vsplit " .. vim.fn.fnameescape(draft_path))
	local draft_winnr = vim.api.nvim_get_current_win()

	-- Aktifkan diff di kedua window
	vim.cmd("windo diffthis")

	-- Kembali ke window kiri (kosong = "file asli")
	vim.cmd("wincmd h")

	return empty_bufnr, draft_winnr
end

-- ─── Setup ──────────────────────────────────────────────────────────────────

---@param user_config? table
function M.setup(user_config)
	local config = require("cli_agent_reviewer.config")
	config.setup(user_config)
	local cfg = config.options

	if cfg.keymaps.review then
		vim.keymap.set("n", cfg.keymaps.review, function()
			M.review()
		end, { desc = "AiReview: Review draft AI" })
	end

	if cfg.keymaps.status then
		vim.keymap.set("n", cfg.keymaps.status, function()
			M.status()
		end, { desc = "AiReview: Lihat semua draft pending" })
	end

	if cfg.auto_watch then
		M._setup_auto_watch()
	end
end

-- Auto-watch: deteksi signal file dari agent AI di window lain
function M._setup_auto_watch()
	local augroup = vim.api.nvim_create_augroup("CliAgentReviewerWatcher", { clear = true })

	vim.api.nvim_create_autocmd({ "VimEnter", "DirChanged" }, {
		group = augroup,
		callback = function()
			local cfg = get_config()
			local cwd = vim.fn.getcwd()
			local watcher = get_watcher()

			if watcher.is_watching(cwd) then
				return
			end

			watcher.start(cwd, cfg.signal_file, function(draft_path)
				local orig_path = draft_path:gsub(vim.pesc(cfg.draft_suffix) .. "$", "")
				local file_exists = vim.loop.fs_stat(orig_path) ~= nil

				if file_exists then
					-- File sudah ada → cari buffer yang terbuka
					local target_bufnr = vim.fn.bufnr(orig_path)
					if target_bufnr ~= -1 then
						vim.api.nvim_set_current_buf(target_bufnr)
					else
						vim.cmd("edit " .. vim.fn.fnameescape(orig_path))
					end
					M.review(draft_path)
				else
					-- File BARU → langsung buka review tanpa perlu buffer asli
					M.review(draft_path)
				end
			end)
		end,
	})

	vim.api.nvim_create_autocmd("VimLeavePre", {
		group = augroup,
		callback = function()
			get_watcher().stop_all()
		end,
	})
end

-- ─── Review ─────────────────────────────────────────────────────────────────

---@param explicit_draft_path? string
function M.review(explicit_draft_path)
	local cfg = get_config()
	local diff = get_diff()

	-- Tentukan path draft
	local draft_path
	if explicit_draft_path then
		draft_path = explicit_draft_path
	else
		local bufnr = vim.api.nvim_get_current_buf()
		local buftype = vim.bo[bufnr].buftype
		local filetype = vim.bo[bufnr].filetype

		-- Cegah trigger dari Neo-tree, dashboard, atau buffer non-file
		if buftype ~= "" or filetype == "neo-tree" or filetype == "NvimTree" then
			notify(
				"Pindah ke buffer file dulu sebelum review.\n"
					.. "Atau gunakan :AiReviewStatus untuk lihat semua draft pending.",
				vim.log.levels.WARN
			)
			return
		end

		local current_path = get_buf_filepath(bufnr)
		if not current_path then
			notify("Buffer tidak memiliki file di disk.", vim.log.levels.ERROR)
			return
		end

		-- Kasus: buffer yang aktif ADALAH file draft itu sendiri
		-- (misalnya dibuka dari Neo-tree atau quickfix)
		local suffix = get_config().draft_suffix
		if current_path:sub(-#suffix) == suffix then
			draft_path = current_path
		else
			-- Kasus normal: buffer adalah file asli, cari draftnya
			draft_path = get_draft_path(current_path)
		end
	end

	-- Cek apakah draft ada
	if not vim.loop.fs_stat(draft_path) then
		notify(
			string.format(
				"File draft tidak ditemukan:\n  %s\n\n"
					.. "Pastikan agent AI menulis ke file .ai_draft\n"
					.. "Contoh: src/App.tsx  →  src/App.tsx.ai_draft",
				vim.fn.fnamemodify(draft_path, ":~:.")
			),
			vim.log.levels.WARN
		)
		return
	end

	-- Tentukan file asli dari path draft
	local orig_path = draft_path:gsub(vim.pesc(cfg.draft_suffix) .. "$", "")
	local is_new_file = vim.loop.fs_stat(orig_path) == nil

	-- Baca konten draft
	local draft_content, err = read_file(draft_path)
	if not draft_content then
		notify(err, vim.log.levels.ERROR)
		return
	end

	local orig_content = "" -- default kosong untuk file baru

	if not is_new_file then
		-- File sudah ada — pastikan buffer tersimpan dulu
		local bufnr = vim.fn.bufnr(orig_path)
		if bufnr ~= -1 and vim.bo[bufnr].modified then
			if not pcall(vim.cmd, "write") then
				notify("Simpan file dulu sebelum review (:w)", vim.log.levels.ERROR)
				return
			end
		end

		local content, read_err = read_file(orig_path)
		if not content then
			notify(read_err, vim.log.levels.ERROR)
			return
		end
		orig_content = content
	end

	-- Dapatkan bufnr yang akan menjadi "anchor" state
	local anchor_bufnr
	if is_new_file then
		-- Untuk file baru, buat buffer kosong sebagai anchor
		vim.cmd("enew")
		anchor_bufnr = vim.api.nvim_get_current_buf()
		vim.api.nvim_buf_set_name(anchor_bufnr, orig_path .. " [FILE BARU]")
		vim.bo[anchor_bufnr].buftype = "nofile"
		vim.bo[anchor_bufnr].bufhidden = "wipe"
		vim.bo[anchor_bufnr].modifiable = false
		-- Set filetype supaya syntax highlight cocok
		local ext = vim.fn.fnamemodify(orig_path, ":e")
		if ext ~= "" then
			pcall(function()
				vim.bo[anchor_bufnr].filetype = ext
			end)
		end
	else
		-- Buka atau fokus ke buffer file asli
		local existing_bufnr = vim.fn.bufnr(orig_path)
		if existing_bufnr ~= -1 then
			vim.api.nvim_set_current_buf(existing_bufnr)
			anchor_bufnr = existing_bufnr
		else
			vim.cmd("edit " .. vim.fn.fnameescape(orig_path))
			anchor_bufnr = vim.api.nvim_get_current_buf()
		end
	end

	-- Simpan state review
	review_state[anchor_bufnr] = {
		orig_path = orig_path,
		draft_path = draft_path,
		draft_content = draft_content,
		orig_content = orig_content,
		view_mode = cfg.view_mode,
		is_new_file = is_new_file,
	}

	-- Render diff
	if cfg.view_mode == "vsplit" or cfg.view_mode == "tab" then
		if cfg.view_mode == "tab" then
			vim.cmd("tabnew")
		end

		-- Buka draft di split kanan
		vim.cmd("rightbelow vsplit " .. vim.fn.fnameescape(draft_path))
		local draft_win = vim.api.nvim_get_current_win()
		review_state[anchor_bufnr].diff_winnr = draft_win

		-- Aktifkan diff mode
		vim.cmd("windo diffthis")

		-- Kembali ke window kiri (file asli / buffer kosong)
		vim.cmd("wincmd h")

		M._set_review_keymaps(anchor_bufnr)

		local label = is_new_file and "[FILE BARU]" or ""
		notify(
			string.format(
				"Review aktif %s→ %s\n  %s Accept  |  %s Reject  |  ]h/[h Navigasi hunk",
				label ~= "" and (label .. " ") or "",
				vim.fn.fnamemodify(orig_path, ":~:."),
				cfg.keymaps.accept,
				cfg.keymaps.reject
			)
		)
	elseif cfg.view_mode == "inline" then
		local diff_output = diff.compute(orig_content, draft_content)
		diff.render_inline(anchor_bufnr, diff_output, cfg)
		M._set_review_keymaps(anchor_bufnr)
	end
end

-- ─── Keymaps (aktif hanya saat review berlangsung) ──────────────────────────

---@param bufnr integer
function M._set_review_keymaps(bufnr)
	local cfg = get_config()
	local opts = { buffer = bufnr, silent = true, nowait = true }

	if cfg.keymaps.accept then
		vim.keymap.set("n", cfg.keymaps.accept, M.accept, vim.tbl_extend("force", opts, { desc = "AiReview: Accept" }))
	end
	if cfg.keymaps.reject then
		vim.keymap.set("n", cfg.keymaps.reject, M.reject, vim.tbl_extend("force", opts, { desc = "AiReview: Reject" }))
	end
	if cfg.keymaps.next_hunk then
		vim.keymap.set("n", cfg.keymaps.next_hunk, function()
			vim.cmd("normal! ]c")
		end, vim.tbl_extend("force", opts, { desc = "AiReview: Hunk berikutnya" }))
	end
	if cfg.keymaps.prev_hunk then
		vim.keymap.set("n", cfg.keymaps.prev_hunk, function()
			vim.cmd("normal! [c")
		end, vim.tbl_extend("force", opts, { desc = "AiReview: Hunk sebelumnya" }))
	end
end

---@param bufnr integer
function M._clear_review_keymaps(bufnr)
	local cfg = get_config()
	for _, key in ipairs({
		cfg.keymaps.accept,
		cfg.keymaps.reject,
		cfg.keymaps.next_hunk,
		cfg.keymaps.prev_hunk,
	}) do
		if key then
			pcall(vim.keymap.del, "n", key, { buffer = bufnr })
		end
	end
end

-- ─── Accept ─────────────────────────────────────────────────────────────────

function M.accept()
	local cfg = get_config()
	local bufnr = vim.api.nvim_get_current_buf()
	local state = review_state[bufnr]

	if not state then
		notify("Tidak ada review aktif di buffer ini.", vim.log.levels.WARN)
		return
	end

	if cfg.confirm_on_accept then
		if not confirm(state.is_new_file and "Buat file baru ini?" or "Terima semua perubahan AI?") then
			return
		end
	end

	-- Tutup diff view
	vim.cmd("diffoff!")
	close_diff_win(bufnr)
	get_diff().clear(bufnr)

	-- Pastikan direktori parent ada (untuk file baru di subfolder)
	ensure_parent_dir(state.orig_path)

	-- Tulis draft ke file asli (create jika baru, overwrite jika existing)
	local ok, err = write_file(state.orig_path, state.draft_content)
	if not ok then
		notify("Gagal menulis file: " .. (err or ""), vim.log.levels.ERROR)
		return
	end

	-- Untuk file baru: tutup buffer kosong, buka file yang baru dibuat
	if state.is_new_file then
		-- Wipe buffer placeholder kosong
		if vim.api.nvim_buf_is_valid(bufnr) then
			vim.api.nvim_buf_delete(bufnr, { force = true })
		end
		-- Buka file asli yang baru saja dibuat
		vim.cmd("edit " .. vim.fn.fnameescape(state.orig_path))
	else
		-- Reload buffer dari disk
		vim.api.nvim_buf_call(bufnr, function()
			vim.cmd("edit!")
		end)
	end

	-- Hapus file draft
	delete_file(state.draft_path)

	M._clear_review_keymaps(bufnr)
	review_state[bufnr] = nil

	local label = state.is_new_file and "File baru dibuat" or "Perubahan diterima"
	notify("✓ " .. label .. ": " .. vim.fn.fnamemodify(state.orig_path, ":~:."))
end

-- ─── Reject ─────────────────────────────────────────────────────────────────

function M.reject()
	local cfg = get_config()
	local bufnr = vim.api.nvim_get_current_buf()
	local state = review_state[bufnr]

	if not state then
		notify("Tidak ada review aktif di buffer ini.", vim.log.levels.WARN)
		return
	end

	if cfg.confirm_on_reject then
		if
			not confirm(
				state.is_new_file and "Tolak pembuatan file baru ini?" or "Tolak perubahan AI? Draft akan dihapus."
			)
		then
			return
		end
	end

	vim.cmd("diffoff!")
	close_diff_win(bufnr)
	get_diff().clear(bufnr)

	-- Untuk file baru: tutup buffer placeholder kosong
	if state.is_new_file then
		if vim.api.nvim_buf_is_valid(bufnr) then
			vim.api.nvim_buf_delete(bufnr, { force = true })
		end
	end

	delete_file(state.draft_path)
	M._clear_review_keymaps(bufnr)
	review_state[bufnr] = nil

	local label = state.is_new_file and "File baru ditolak" or "Perubahan ditolak"
	notify("✗ " .. label .. " — draft dihapus: " .. vim.fn.fnamemodify(state.draft_path, ":~:."))
end

-- ─── Status: scan semua draft pending ───────────────────────────────────────

function M.status()
	local cfg = get_config()
	local cwd = vim.fn.getcwd()

	local find_cmd
	if vim.fn.executable("fd") == 1 then
		find_cmd = string.format("fd -e ai_draft . %s", vim.fn.shellescape(cwd))
	elseif vim.fn.executable("find") == 1 then
		find_cmd = string.format("find %s -name '*%s' -type f", vim.fn.shellescape(cwd), cfg.draft_suffix)
	else
		notify("Butuh 'fd' atau 'find' untuk scan draft.", vim.log.levels.ERROR)
		return
	end

	local output = vim.fn.systemlist(find_cmd)

	if #output == 0 then
		notify("Tidak ada draft AI yang pending di project ini.")
		return
	end

	local qf_items = {}
	for _, path in ipairs(output) do
		local orig = path:gsub(vim.pesc(cfg.draft_suffix) .. "$", "")
		local is_new = vim.loop.fs_stat(orig) == nil
		table.insert(qf_items, {
			-- PENTING: selalu arahkan ke file draft itu sendiri supaya
			-- saat Enter di quickfix, kita tahu path draft-nya
			-- Plugin akan resolve ke file asli dari path draft ini
			filename = path,
			text = (is_new and "[FILE BARU] " or "[MODIFIKASI] ") .. vim.fn.fnamemodify(orig, ":~:."),
			type = "W",
		})
	end

	vim.fn.setqflist({}, "r", { title = "AI Draft Pending", items = qf_items })
	vim.cmd("copen")
	notify(string.format("%d draft pending ditemukan.", #output))
end

return M
