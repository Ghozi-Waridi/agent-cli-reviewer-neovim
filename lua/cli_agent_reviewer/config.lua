-- cli_agent_reviewer/lua/cli_agent_reviewer/config.lua
-- Default configuration

local M = {}

---@class CliAgentReviewer.Config
M.defaults = {
	-- Suffix yang ditambahkan ke nama file asli untuk file draft
	-- src/App.tsx  →  src/App.tsx.ai_draft
	draft_suffix = ".ai_draft",

	-- File sinyal: agent menulis ini setelah semua draft selesai
	-- Isi file: path file draft utama (satu baris)
	-- Plugin mendeteksi file ini secara otomatis via file watcher
	signal_file = ".nvim_review_ready",

	-- Mode tampilan diff:
	--   "vsplit"  : diff side-by-side di dalam nvim (vimdiff) — DIREKOMENDASIKAN
	--   "inline"  : virtual text overlay di buffer aktif
	--   "tab"     : buka tab nvim baru dengan vsplit diff
	view_mode = "vsplit",

	-- Auto-watch: pantau signal_file secara otomatis saat nvim dibuka
	-- Agent AI di window lain cukup tulis signal file → nvim langsung trigger review
	-- Tidak butuh tmux — cukup dua window Alacritty terpisah
	auto_watch = true,

	-- Keymaps (set false untuk disable salah satu)
	keymaps = {
		accept = "<leader>aa", -- Terima semua perubahan AI
		reject = "<leader>ar", -- Tolak semua perubahan AI
		review = "<leader>ai", -- Trigger review manual
		next_hunk = "]h", -- Lompat ke hunk berikutnya
		prev_hunk = "[h", -- Lompat ke hunk sebelumnya
		status = "<leader>as",
	},

	-- Highlight groups — override di colorscheme jika ingin warna custom
	highlights = {
		added = "DiffAdd",
		removed = "DiffDelete",
		changed = "DiffChange",
		header = "DiffText",
	},

	-- Notifikasi: "notify" (vim.notify) | "echo" | "silent"
	notification_style = "notify",

	-- Minta konfirmasi sebelum accept/reject?
	confirm_on_accept = false,
	confirm_on_reject = false,
}

---@type CliAgentReviewer.Config
M.options = {}

---@param user_config? table
function M.setup(user_config)
	M.options = vim.tbl_deep_extend("force", M.defaults, user_config or {})
end

return M
