# cli-agent-reviewer.nvim

Plugin Neovim sebagai "Gerbang Persetujuan" untuk perubahan dari agent AI CLI
(Claude Code, Antigravity, Aider, dll).

**Tidak ada sidebar chat. Tidak ada API LLM. Tidak butuh tmux. Murni review diff.**

---

## Cara Kerja (Dua Window Alacritty)

```
┌─────────────────────────────────┐   ┌──────────────────────────────────┐
│  Alacritty Window 1             │   │  Alacritty Window 2              │
│                                 │   │                                  │
│  $ nvim src/App.tsx             │   │  $ claude code                   │
│                                 │   │  > ubah fungsi login di App.tsx  │
│  [notif otomatis muncul]   ◄────┼───│                                  │
│  "Draft AI siap → App.tsx"      │   │  Agent menulis:                  │
│                                 │   │  ✓ src/App.tsx.ai_draft          │
│  <leader>ai → buka diff         │   │  ✓ .nvim_review_ready            │
│                                 │   │                                  │
│  ┌──────────┬──────────┐        │   └──────────────────────────────────┘
│  │ App.tsx  │ .ai_draft│        │
│  │ (asli)   │ (baru)   │        │   Tidak perlu tmux.
│  │          │          │        │   Dua window Alacritty biasa sudah cukup.
│  └──────────┴──────────┘        │
│                                 │
│  <leader>aa → Accept ✓          │
│  <leader>ar → Reject ✗          │
└─────────────────────────────────┘
```

---

## Instalasi

### 1. Taruh plugin di folder lokal

```bash
mkdir -p ~/projects/nvim-plugins
cd ~/projects/nvim-plugins
# Extract cli-agent-reviewer.nvim.zip di sini
```

### 2. Daftarkan ke lazy.nvim

Buat file `~/.config/nvim/lua/plugins/cli-agent-reviewer.lua`:

```lua
return {
  {
    dir = "~/projects/nvim-plugins/cli-agent-reviewer.nvim",
    name = "cli-agent-reviewer.nvim",
    event = "VeryLazy",
    config = function()
      require("cli_agent_reviewer").setup({
        view_mode = "vsplit",   -- diff side-by-side di dalam nvim
        auto_watch = true,      -- deteksi otomatis saat agent selesai
        keymaps = {
          accept    = "<leader>aa",
          reject    = "<leader>ar",
          review    = "<leader>ai",
          next_hunk = "]h",
          prev_hunk = "[h",
        },
      })
    end,
  },
}
```

---

## Penggunaan

| Perintah / Keymap | Keterangan |
|---|---|
| `<leader>ai` atau `:AiReview` | Buka review diff untuk file aktif |
| `<leader>aa` atau `:AiAccept` | Terima semua perubahan |
| `<leader>ar` atau `:AiReject` | Tolak semua perubahan |
| `]h` / `[h` | Navigasi antar hunk diff |
| `:AiReviewStatus` | Lihat semua draft pending di project |

---

## System Prompt untuk Agent AI

### Claude Code — taruh di `CLAUDE.md` di root project

```markdown
# ATURAN WAJIB: JANGAN EDIT FILE LANGSUNG

Setiap kali kamu ingin mengubah file, ikuti protokol ini:

## Langkah 1 — Tulis ke file DRAFT, bukan file asli
- File asli  : src/components/App.tsx
- File draft : src/components/App.tsx.ai_draft

Tulis SELURUH konten file yang sudah dimodifikasi ke file `.ai_draft`.
JANGAN sentuh file aslinya sama sekali.

## Langkah 2 — Tulis signal file
Setelah SEMUA draft selesai, buat file `.nvim_review_ready` berisi
path draft utama, contoh:
```
src/components/App.tsx.ai_draft
```

## Langkah 3 — Informasikan ke user
Sampaikan:
- File mana yang diubah (nama file asli)
- Ringkasan perubahan
- "Tekan <leader>ai di Neovim untuk review"

## Format nama file draft
namafile.ekstensi → namafile.ekstensi.ai_draft
Contoh:
  src/App.tsx        → src/App.tsx.ai_draft
  utils/api.ts       → utils/api.ts.ai_draft
  config/settings.py → config/settings.py.ai_draft
```

### Antigravity CLI

```bash
antigravity --system-prompt "
ATURAN MUTLAK: Jangan edit file langsung.
Untuk setiap file yang diubah:
1. Tulis versi baru ke <file>.ai_draft
2. Setelah semua draft selesai, buat .nvim_review_ready berisi path draft utama
3. Beritahu user untuk review dengan <leader>ai di Neovim
" [perintah]
```

---

## Setup Alacritty — Dua Window Berdampingan

Tidak butuh konfigurasi khusus. Cukup:

1. Buka Alacritty pertama → jalankan `nvim` 
2. Buka Alacritty kedua → jalankan `claude code` atau `antigravity`
3. Atur dua window Alacritty berdampingan di layar (snap Windows atau manual)

Opsional — tambahkan alias ini ke `~/.bashrc` atau `~/.zshrc` di WSL2
agar agent otomatis pakai protokol draft:

```bash
# Claude Code dengan protokol draft otomatis
cc-safe() {
  CLAUDE_SYSTEM_PROMPT="
ATURAN MUTLAK: Jangan edit file langsung.
Tulis semua perubahan ke <file>.ai_draft.
Buat .nvim_review_ready setelah semua draft selesai.
Beritahu user untuk tekan <leader>ai di Neovim.
" claude "$@"
}
```

---

## Persyaratan

- Neovim >= 0.8.0
- WSL2 (Ubuntu/Debian) di Windows, atau Linux/macOS native
- Alacritty sebagai terminal emulator
- Tidak butuh tmux

---

## Lisensi

MIT
