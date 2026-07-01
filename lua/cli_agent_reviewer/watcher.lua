-- cli_agent_reviewer/lua/cli_agent_reviewer/watcher.lua
-- Memantau signal file yang ditulis agent AI setelah draft selesai
-- Menggunakan vim.loop (libuv) — cross-platform, tidak butuh tmux

local M = {}

-- Menyimpan handle watcher aktif: { dir_path -> uv_fs_event_t }
local active_watchers = {}

--- Mulai memantau direktori untuk signal file
--- Saat signal file terdeteksi, callback dipanggil dengan path draft
---@param watch_dir string   direktori yang dipantau (root project)
---@param signal_file string nama signal file (dari config)
---@param callback function  dipanggil saat signal terdeteksi, menerima path draft
function M.start(watch_dir, signal_file, callback)
  M.stop(watch_dir)

  local handle = vim.loop.new_fs_event()
  if not handle then
    vim.notify("[AiReview] Gagal membuat file watcher.", vim.log.levels.ERROR)
    return
  end

  handle:start(watch_dir, { recursive = false }, function(err, filename, events)
    if err then return end
    if filename ~= signal_file then return end
    if not (events.change or events.rename) then return end

    -- Jadwalkan di main loop Neovim (bukan uv callback thread)
    vim.schedule(function()
      local signal_path = watch_dir .. "/" .. signal_file
      local stat = vim.loop.fs_stat(signal_path)
      if not stat then return end

      local fd = vim.loop.fs_open(signal_path, "r", 438)
      if not fd then return end

      local data = vim.loop.fs_read(fd, stat.size, 0)
      vim.loop.fs_close(fd)
      if not data then return end

      -- Hapus signal file supaya tidak trigger ulang
      vim.loop.fs_unlink(signal_path, function() end)

      local draft_path = vim.trim(data)
      callback(draft_path)
    end)
  end)

  active_watchers[watch_dir] = handle
end

--- Hentikan watcher untuk direktori tertentu
---@param watch_dir string
function M.stop(watch_dir)
  if active_watchers[watch_dir] then
    active_watchers[watch_dir]:stop()
    active_watchers[watch_dir] = nil
  end
end

--- Hentikan semua watcher aktif
function M.stop_all()
  for dir, handle in pairs(active_watchers) do
    handle:stop()
    active_watchers[dir] = nil
  end
end

--- Cek apakah direktori sedang dipantau
---@param watch_dir string
---@return boolean
function M.is_watching(watch_dir)
  return active_watchers[watch_dir] ~= nil
end

return M
