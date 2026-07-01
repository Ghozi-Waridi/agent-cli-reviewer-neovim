-- cli_agent_reviewer/plugin/cli_agent_reviewer.lua
-- Entry point: loaded once by Neovim on startup

if vim.g.loaded_cli_agent_reviewer then
	return
end
vim.g.loaded_cli_agent_reviewer = true

-- Lazy-load the main module only when commands are called
local function load()
	return require("cli_agent_reviewer")
end

-- ─── Commands ───────────────────────────────────────────────────────────────

vim.api.nvim_create_user_command("AiReview", function(opts)
	load().review(opts.args ~= "" and opts.args or nil)
end, {
	nargs = "?",
	desc = "Review AI draft diff for current file (or given path)",
})

vim.api.nvim_create_user_command("AiAccept", function()
	load().accept()
end, { desc = "Accept AI draft and apply to buffer" })

vim.api.nvim_create_user_command("AiReject", function()
	load().reject()
end, { desc = "Reject AI draft and discard changes" })

vim.api.nvim_create_user_command("AiReviewStatus", function()
	load().status()
end, { desc = "Show pending AI drafts in current project" })
