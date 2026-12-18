# AGENTS.md

Brian's dotfiles — zsh, vim, tmux, git, sqlite/psql/gem configs, coding
agent rules, and settings for Claude Code, Codex and Pi — for his
personal computers and his factory machines, symlinked into `$HOME` by `install.sh`, which moves any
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
`~/.github-api-token` and `~/.anthropic-api-token`. The git identity is in
`~/.gitconfig.local` and the MCP servers' secrets and private addresses in
`~/.mcp.env`. Nothing sensitive belongs in this repo.

**Factory machines upgrade their Homebrew packages every night.**
`install.sh --packages` copies `launchd/brew-upgrade.plist` into
`~/Library/LaunchAgents` and loads it; the job runs `brew_upgrade.sh` at
4:00 AM and logs to `~/Library/Logs/brew-upgrade.log`. Personal machines get
no such job.

**Factory machines send their stats to Grafana through Alloy.**
`install.sh --packages` links `alloy/machine.alloy` into Alloy's folder
(`$(brew --prefix)/etc/grafana-alloy`) and seeds `remote.alloy` there from
`alloy/remote.alloy.example`. `remote.alloy` holds the write token, so it is
never tracked. The service starts only once that file is filled in. Run
`alloy fmt` on a changed `.alloy` file. oMLX has no metrics page, so the job
in `launchd/omlx-stats.plist` runs `omlx_stats.py` once a minute: it reads
oMLX's health page and `~/.omlx/stats.json`, neither of which needs a sign-in,
and writes `~/.local/state/omlx-stats/omlx.prom` for Alloy to read. Where the
untracked `~/.omlx-api-token` holds an oMLX API key (a sub key is enough), it
also reads the status page for requests running and waiting, which
models are loaded or loading, uptime and version.

**Apple's `powermetrics` requires root.** Factory installs with `--packages`
run `install_power.sh` to copy `power_stats.sh` and `launchd/power-stats.plist` into
`/Library/PrivilegedHelperTools` and `/Library/LaunchDaemons`. Keep the
daemon's executable and output outside the user's writable directories.
Alloy reads the sample through `~/.local/state/omlx-stats/power.prom`.
The sampler reads clock speeds, residency and thermal pressure from
`powermetrics`. Keep battery readings limited to named numeric fields from
`ioreg` because the battery registry also holds hardware identifiers.

**A machine's role decides three things.** `~/.machine_role` (`personal` or
`factory`, written by `install.sh`) picks the agent rules in `agents/roles/`,
the shell file in `zsh/` that `zshrc` sources, and the `Brewfile.<role>` that
`install.sh --packages` installs. A role with nothing of its own has neither:
today only `personal` does, so a personal computer is a factory machine plus
extras. Something every machine needs goes in the
shared file (`zshrc`, `Brewfile`, `agents/shared.md`); anything else goes in the
role's own. Every factory machine gets the whole shared setup.

**Agent rules live in `agents/`,** symlinked to `~/.agents`: `shared.md` for
every machine plus `roles/<role>.md` for this machine's role. Claude imports
both live from `claude/CLAUDE.md`. Codex and Pi read the combined copy in
`agents/AGENTS.md` through `~/.codex/AGENTS.md` and `~/.pi/agent/AGENTS.md`.
Re-run `install.sh` after changing the rules to rebuild this untracked file.

**MCP servers are generated, not linked.** `agents/mcp.json` is the one list;
`agents/sync_mcp.py` writes it into each installed agent's own config, which
the agent also rewrites itself. Add or change a server in `mcp.json` and run the
script; a server added with an agent's own command exists for that agent only.

**`claude/` and `codex/` are live directories,** symlinked to `~/.claude` and
`~/.codex`, so they fill with runtime state — sessions, auth, caches, databases.
`claude/.gitignore` excludes that state; `codex/.gitignore` ignores everything
except what it lists. Each agent rewrites its own settings at runtime, so the
tracked files are templates (`settings.json.example`, `config.toml.example`)
that `install.sh` seeds on first install. Check the gitignore before adding
anything under either directory.

**Skills live in `agents/skills/`.** Codex and Pi read `~/.agents/skills`
directly. `claude/skills` is a tracked link to it. Codex keeps its own system
skills in `~/.codex/skills`, so don't link that one.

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

`agent-browser` is a tracked single-file stub refreshed from upstream:

```bash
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
./install.sh --packages                          # links, plus Brewfile and the role's own list
brew bundle dump --file=/tmp/Brewfile.now        # snapshot what's installed, to compare by hand
bash test_install.sh                             # the installer, in a throwaway home
bash test_alloy.sh                               # local macOS scrape with Alloy and jq
uv run agents/test_sync_mcp.py                  # the MCP sync
python3 test_omlx_stats.py                       # the oMLX stats file
python3 -m unittest discover -s tests            # hardware metrics and status lines
```
