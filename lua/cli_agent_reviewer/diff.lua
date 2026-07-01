-- cli_agent_reviewer/lua/cli_agent_reviewer/diff.lua
-- Engine diff: menghitung perbedaan dan merender virtual text inline
-- Menggunakan vim.diff() bawaan Neovim — tidak perlu dependensi eksternal

local M = {}

-- Namespace untuk virtual text agar mudah di-clear
local ns = vim.api.nvim_create_namespace("cli_agent_reviewer_diff")

---@class DiffHunk
---@field type "add" | "remove" | "context"
---@field orig_start integer   -- baris di file asli (1-indexed)
---@field orig_count integer
---@field new_start integer    -- baris di file draft (1-indexed)
---@field new_count integer
---@field lines string[]       -- isi baris hunk ini

--- Parse output unified diff menjadi list hunk yang mudah diproses
---@param diff_output string
---@return DiffHunk[]
local function parse_unified_diff(diff_output)
  local hunks = {}
  local current_hunk = nil

  for line in (diff_output .. "\n"):gmatch("([^\n]*)\n") do
    -- Header hunk: @@ -a,b +c,d @@
    local orig_start, orig_count, new_start, new_count =
      line:match("^@@ %-(%d+),?(%d*) %+(%d+),?(%d*) @@")

    if orig_start then
      current_hunk = {
        orig_start = tonumber(orig_start),
        orig_count = tonumber(orig_count == "" and "1" or orig_count),
        new_start  = tonumber(new_start),
        new_count  = tonumber(new_count == "" and "1" or new_count),
        adds       = {},
        removes    = {},
        context    = {},
        all_lines  = {},
      }
      table.insert(hunks, current_hunk)
    elseif current_hunk then
      if line:sub(1, 1) == "+" then
        table.insert(current_hunk.adds, line:sub(2))
        table.insert(current_hunk.all_lines, { type = "add", text = line:sub(2) })
      elseif line:sub(1, 1) == "-" then
        table.insert(current_hunk.removes, line:sub(2))
        table.insert(current_hunk.all_lines, { type = "remove", text = line:sub(2) })
      elseif line:sub(1, 1) == " " then
        table.insert(current_hunk.context, line:sub(2))
        table.insert(current_hunk.all_lines, { type = "context", text = line:sub(2) })
      end
    end
  end

  return hunks
end

--- Hitung diff antara dua string konten menggunakan vim.diff()
---@param original_content string   konten file asli
---@param draft_content string      konten file draft
---@return string unified_diff
function M.compute(original_content, draft_content)
  -- vim.diff() tersedia sejak Neovim 0.6
  -- result_type = "unified" menghasilkan format patch standard
  local result = vim.diff(original_content, draft_content, {
    result_type    = "unified",
    algorithm      = "histogram",   -- lebih akurat dari myers untuk kode
    ignore_blank_lines   = false,
    ignore_whitespace    = false,
    ctxlen         = 3,             -- 3 baris konteks di sekitar perubahan
  })
  return result or ""
end

--- Render diff sebagai virtual text di buffer yang diberikan
--- Tidak mengubah konten buffer — hanya visual overlay
---@param bufnr integer           buffer ID buffer asli
---@param diff_output string      output dari M.compute()
---@param config table            config dari config.lua
function M.render_inline(bufnr, diff_output, config)
  -- Bersihkan virtual text lama dulu
  M.clear(bufnr)

  if diff_output == "" then
    vim.notify("[AiReview] Tidak ada perbedaan — file draft sama dengan aslinya.", vim.log.levels.INFO)
    return
  end

  local hl = config.highlights
  local hunks = parse_unified_diff(diff_output)

  for _, hunk in ipairs(hunks) do
    local base_line = hunk.orig_start - 1  -- konversi ke 0-indexed

    -- Render header hunk
    local header_text = string.format(
      "  ┌─ AI Draft: -%d,%d +%d,%d ─────────────────────",
      hunk.orig_start, hunk.orig_count,
      hunk.new_start,  hunk.new_count
    )
    vim.api.nvim_buf_set_extmark(bufnr, ns, math.max(0, base_line - 1), 0, {
      virt_lines = { { { header_text, hl.header } } },
      virt_lines_above = true,
    })

    -- Render setiap baris dalam hunk
    local line_offset = 0
    for _, entry in ipairs(hunk.all_lines) do
      if entry.type == "remove" then
        -- Baris yang dihapus: tampilkan sebagai virtual text strikethrough di atas baris asli
        local target_line = base_line + line_offset
        local buf_line_count = vim.api.nvim_buf_line_count(bufnr)

        if target_line < buf_line_count then
          vim.api.nvim_buf_set_extmark(bufnr, ns, target_line, 0, {
            line_hl_group = hl.removed,  -- highlight seluruh baris
            virt_text = {
              { "  ✕ " .. entry.text, hl.removed },
            },
            virt_text_pos = "eol",
          })
          line_offset = line_offset + 1
        end

      elseif entry.type == "add" then
        -- Baris yang ditambah: tampilkan sebagai virtual lines (baris baru di bawah)
        local target_line = math.max(0, base_line + line_offset - 1)
        vim.api.nvim_buf_set_extmark(bufnr, ns, target_line, 0, {
          virt_lines = {
            { { "  ＋ " .. entry.text, hl.added } },
          },
        })
        -- Baris add tidak menggeser offset baris asli

      else
        -- Context line: tidak di-highlight, hanya naikkan offset
        line_offset = line_offset + 1
      end
    end

    -- Footer per hunk
    local footer_line = math.max(0, base_line + line_offset - 1)
    vim.api.nvim_buf_set_extmark(bufnr, ns, footer_line, 0, {
      virt_lines = {
        { { "  └──────────────────────────────────────────", hl.header } },
      },
    })
  end

  -- Summary di status line
  local add_count = 0
  local del_count = 0
  for _, hunk in ipairs(hunks) do
    add_count = add_count + #hunk.adds
    del_count = del_count + #hunk.removes
  end

  vim.api.nvim_echo({
    { "[AiReview] ", "Normal" },
    { string.format("+%d baris ditambah  ", add_count), hl.added },
    { string.format("-%d baris dihapus  ", del_count), hl.removed },
    { " | <leader>aa Accept  <leader>ar Reject", "Comment" },
  }, false, {})
end

--- Buka split vsplit yang menampilkan diff side-by-side (mirip vimdiff)
---@param orig_path string   path file asli
---@param draft_path string  path file draft
function M.render_vsplit(orig_path, draft_path)
  -- Buka file asli di window kiri (sudah ada)
  vim.cmd("edit " .. vim.fn.fnameescape(orig_path))

  -- Buka draft di split kanan
  vim.cmd("rightbelow vsplit " .. vim.fn.fnameescape(draft_path))

  -- Aktifkan diff mode di kedua window
  vim.cmd("windo diffthis")

  -- Kembali ke window kiri (file asli)
  vim.cmd("wincmd h")
end

--- Hapus semua virtual text diff dari buffer
---@param bufnr integer
function M.clear(bufnr)
  if vim.api.nvim_buf_is_valid(bufnr) then
    vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
  end
end

--- Dapatkan namespace ID (untuk kebutuhan eksternal)
function M.get_namespace()
  return ns
end

--- Cek apakah buffer sedang dalam mode review (ada diff aktif)
---@param bufnr integer
---@return boolean
function M.is_reviewing(bufnr)
  local marks = vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, { limit = 1 })
  return #marks > 0
end

return M
