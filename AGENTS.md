# AGENTS.md

Brian's personal dotfiles — zsh, vim, tmux, sqlite/psql/gem configs, coding
agent rules, and Claude Code and Codex settings — symlinked into `$HOME` by `install.sh`, which moves any
existing file into `~/.dotfiles_backup_<timestamp>/` first. To learn what a config does, read it; the
files are short and this file only covers what reading them won't tell you.

## Gotchas

**Symlinks are two-way.** `~/.vimrc` and `~/.dotfiles/vimrc` are the same file,
so edits from either side are the same edit. Commit from `~/.dotfiles`.

**The vim stripspace autocmd.** `vimrc` runs `git stripspace` on save (excluding
`.md`, `.tf`, `.go`) and juggles temporary undo files to preserve undo history
and cursor position. Don't change it — or anything else about whitespace
handling — without approval and testing across several file types.

**Secrets live outside the repo.** `zshrc` sources `~/.zshrc.local` last for
machine-specific config; it's `chmod 600` and untracked. API tokens come from
`~/.github-api-token` and `~/.anthropic-api-token`. Nothing sensitive belongs in
this repo.

**Agent rules live in `agents/`,** symlinked to `~/.agents`: `shared.md` for
every machine plus `roles/<role>.md` for this machine's role. Claude imports
both live from `claude/CLAUDE.md`. Codex can't import files, so `install.sh`
concatenates them into the untracked `agents/AGENTS.md`, which
`~/.codex/AGENTS.md` links to; re-run `install.sh` after changing the rules or
Codex keeps the old copy.

**`claude/` and `codex/` are live directories,** symlinked to `~/.claude` and
`~/.codex`, so they fill with runtime state — sessions, auth, caches, databases.
`claude/.gitignore` excludes that state; `codex/.gitignore` ignores everything
except what it lists. Each agent rewrites its own settings at runtime, so the
tracked files are templates (`settings.json.example`, `config.toml.example`)
that `install.sh` seeds on first install. Check the gitignore before adding
anything under either directory.

**Skills live in `agents/skills/`,** shared by every agent: Codex reads
`~/.agents/skills` itself, and `claude/skills` is a tracked link to it. Codex
keeps its own system skills in `~/.codex/skills`, so don't link that one.

**Skills are tracked four different ways.** In-repo skills
(`design-with-tailwind-plus`, `rails-architect`, `cloudflare-domain-setup`,
`mayfly`) are normal source. `rails-audit-thoughtbot` is a clone of
[an external repo](https://github.com/thoughtbot/rails-audit-thoughtbot) and is
gitignored. `security-audit` lives in a subdirectory of
[its repo](https://github.com/cloudflare/security-audit-skill), so the repo is
cloned into the gitignored `agents/vendor/` and linked in:

```bash
git clone https://github.com/cloudflare/security-audit-skill agents/vendor/security-audit-skill
ln -s ../vendor/security-audit-skill/skills/security-audit agents/skills/security-audit
```

`sosumi` and `agent-browser` are tracked single-file stubs refreshed
from upstream:

```bash
curl -o agents/skills/sosumi/SKILL.md https://sosumi.ai/SKILL.md
curl -o agents/skills/agent-browser/SKILL.md https://raw.githubusercontent.com/vercel-labs/agent-browser/main/skills/agent-browser/SKILL.md
```

Conventions for writing skills live in `agents/skills/AGENTS.md`.

**Tailwind Plus components are licensed.** `design-with-tailwind-plus` is backed
by an untracked 23MB `tailwind_all_components.json`. Raise license compliance
whenever those components get used.

## Commands

Reload after editing: `:source ~/.vimrc`, `source ~/.zshrc`,
`tmux source-file ~/.tmux.conf` (or `prefix r`). vim plugins are vim-plug.

```bash
brew bundle --file=~/.dotfiles/Brewfile              # install
brew bundle dump --file=~/.dotfiles/Brewfile --force # snapshot what's installed
```
