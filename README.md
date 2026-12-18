# Dotfiles Setup

## Initial Installation

Every machine has a role: `personal` (Brian's own computers, the default) or
`factory` (the always-on machines that run agents). The role picks the agent
rules, plus the shell additions in `zsh/<role>.zsh` and the packages in
`Brewfile.<role>` where the role has any. Today only `personal` has either: a
personal computer is a factory machine with extras. Every factory machine gets
the same setup, so any of them can take on any factory job.

On a new computer, install [Homebrew](https://brew.sh), clone this repo to
`~/.dotfiles`, then:

```bash
cd ~/.dotfiles
DOTFILES_ROLE=factory ./install.sh --packages   # or DOTFILES_ROLE=personal
```

`--packages` installs `Brewfile`, which is everything a factory machine needs,
plus `Brewfile.personal` on a personal one, and
Ruby through mise (`mise/config.toml`). It also downloads what Homebrew does
not carry, where it is missing: oh-my-zsh, Claude Code (its own installer) and
the oMLX app (`install_omlx.sh`, from the project's GitHub releases, checked
against its developer's signature). On a factory machine it also loads a job
that upgrades every Homebrew package each night at 4:00 AM
(`brew_upgrade.sh`, log in `~/Library/Logs/brew-upgrade.log`), and sets up
Grafana Alloy to send the machine's CPU, memory, disk and network stats to
Grafana, with oMLX's numbers (`omlx_stats.py`, run once a minute by a second
job). Alloy starts once `remote.alloy` in Alloy's folder
(`$(brew --prefix)/etc/grafana-alloy`) holds the Grafana address, user number
and write token: fill it in, then run `./install.sh --packages` again. For
oMLX's live numbers (requests running and waiting), put an oMLX API key in
`~/.omlx-api-token`, `chmod 600`; a sub key is enough.

On a factory Mac, `--packages` uses `sudo` to install a system LaunchDaemon
for [hardware metrics](#factory-hardware-metrics). On a factory Mac already
running Alloy, run `./install_power.sh` to install or update just the
root-owned sampler and its plist. Repeat after changing either file.

Without `--packages` the script links the files, seeds missing configs and
sets up installed agents. A later run without `DOTFILES_ROLE` keeps the role
recorded in `~/.machine_role`.

Then fill in what is never tracked (see "Machine-Specific Config"):
`~/.gitconfig.local`, `~/.zshrc.local` and `~/.mcp.env`.

The installer requires Python 3.11 or newer. The shared Brewfile installs it
with `--packages`. For a plain install, run `brew install python` first.

The installer links the dotfiles and registers [the Codex status line](codex/statusline.py)
in `~/.codex/config.toml`. It selects **Dotfiles statusline** unless you've already
chosen a provider. Restart Codex to load changes. To switch providers, run
`/statusline` and choose **Choose a status line provider**. Later installs keep
your choice.

## Factory hardware metrics

Alloy sends hardware samples to the same Grafana destination as oMLX every
minute. Filter by `instance` (hostname). Allow two minutes for the first
sample and scrape. Check the sampler's output on the Mac with
`cat ~/.local/state/omlx-stats/power.prom`.

For filesystem usage, Alloy forwards `/System/Volumes/Data` and mounts
directly under `/Volumes` except `/Volumes/Recovery`. This keeps system and
simulator mounts out of the dashboard. After pulling changes to
`alloy/machine.alloy`, run `brew services restart grafana-alloy`.

| Grafana query | Reading |
| --- | --- |
| `macos_power_watts` | Estimated watts per component (`cpu`, `gpu`, `ane`) |
| `macos_combined_power_watts` | Apple's combined estimate for those three components |
| `macos_system_load_watts` | System load reported by the battery controller |
| `macos_system_input_watts` | Power entering the Mac, which can include charging |
| `macos_thermal_pressure` | Current pressure level, such as `level="nominal"` |
| `100 * macos_gpu_active_ratio` | Percentage of time the GPU was active |
| `macos_cpu_cluster_frequency_hertz / 1e6` | Active frequency in MHz for each cluster |
| `100 * node_power_supply_current_capacity / node_power_supply_max_capacity` | Battery percentage from Alloy's built-in power supply collector |

`powermetrics` reports frequency and active and idle time per CPU core, per
cluster and for the GPU. The `macos_cpu_`, `macos_cpu_cluster_` and
`macos_gpu_` metrics include a `frequency_ratio` series for each clock
speed (`hertz`). These preserve the percentages in the sample as fractions
from 0 to 1. `macos_gpu_requested_state_ratio` tracks requested GPU states
separately. A ten-core MacBook Pro can produce about 180 series for the
clock speeds and GPU states alone.

Where available, `ioreg` provides battery cycles, voltage, design and full
charge capacities, adapter rating, and system input voltage and current.
These readings are snapshots at the end of the interval. Wall outlet
consumption and fan speed are outside this sampler's coverage.

## Manual symlinks

```bash
# Core configuration files
ln -s ~/.dotfiles/gemrc ~/.gemrc
ln -s ~/.dotfiles/gitconfig ~/.gitconfig
ln -s ~/.dotfiles/gitignore_global ~/.gitignore_global
ln -s ~/.dotfiles/ignore ~/.ignore
ln -s ~/.dotfiles/hushlogin ~/.hushlogin
ln -s ~/.dotfiles/psqlrc ~/.psqlrc
ln -s ~/.dotfiles/sqliterc ~/.sqliterc
ln -s ~/.dotfiles/tmux.conf ~/.tmux.conf
ln -s ~/.dotfiles/vimrc ~/.vimrc
ln -s ~/.dotfiles/zshrc ~/.zshrc
ln -s ~/.dotfiles/mise/config.toml ~/.config/mise/config.toml
ln -s ~/.dotfiles/nofrils-dark.vim ~/.vim/colors/nofrils-dark.vim

# Coding agent rules, Claude Code and Codex configuration
# (install.sh also links this machine's role rules and builds ~/.agents/AGENTS.md)
ln -s ~/.dotfiles/agents ~/.agents
ln -s ~/.dotfiles/claude ~/.claude
ln -s ~/.dotfiles/codex ~/.codex

# oh-my-zsh theme
ln -s ~/.dotfiles/brianfoshee.zsh-theme ~/.oh-my-zsh/themes/brianfoshee.zsh-theme
```

## Coding Agents

Claude Code, Codex and Pi share one set of rules, skills and MCP
servers, all kept in `agents/` (linked to `~/.agents`):

| | Rules | Skills | MCP servers |
|---|---|---|---|
| Claude Code | `~/.claude/CLAUDE.md` imports `shared.md` and `role.md` | `~/.claude/skills` links to `agents/skills` | `claude mcp add-json` |
| Codex | `~/.codex/AGENTS.md` links to the combined `agents/AGENTS.md` | reads `~/.agents/skills` itself | `~/.codex/config.toml` |
| Pi | `~/.pi/agent/AGENTS.md` links to the combined file | reads `~/.agents/skills` itself | `~/.pi/agent/mcp.json` |

`install.sh` makes the links for every agent that is installed. The MCP servers
are a separate step. The shared Brewfile installs `uv`, which runs the sync
with its pinned TOML parser. The sync writes secrets into each agent’s own config.
In Codex it updates the command, arguments, environment, URL and HTTP headers.
Local settings such as disabled servers, tool restrictions and timeouts stay
in place.

For Recall, set `RECALL_MCP_URL` in `~/.mcp.env` to the private HTTPS endpoint
and store this Mac's token in Keychain under the service name `recall`.
The agents fetch the token when connecting. The sync keeps existing Claude
and Codex header helpers. If any installed agent has a different Recall URL,
the sync stops before writing changes. Verify the address before the first
sync on each Mac.

Terraform and Grafana run in Docker. On a fresh Mac, start
[Colima](https://github.com/abiosoft/colima#usage) with `colima start` before
using these servers. Run `docker info` to check that the engine is available.

```bash
uv run ~/.agents/sync_mcp.py --dry-run   # say what would change
uv run ~/.agents/sync_mcp.py             # apply
```

`agents/mcp.json` is the one list. A value in it can hold `${NAME}`; the script
fills it from `~/.mcp.env` or the environment. Run it from a terminal, not from
inside a Claude Code session, which refuses the command it uses. Each agent
signs in to a server that needs it with its own command afterwards (`/mcp` in
Claude Code, `codex mcp login` and `pi mcp login`).

## Machine-Specific Config

`~/.gitconfig` is the tracked `gitconfig`, which has no identity in it. Who the
machine commits as goes in `~/.gitconfig.local`, which `install.sh` seeds from
`gitconfig.local.example`:

```ini
[user]
	name = Your Name
	email = you@example.com
```

`~/.mcp.env` (`chmod 600`) holds the values `agents/mcp.json` names:

```sh
GRAFANA_URL=...
GRAFANA_SERVICE_ACCOUNT_TOKEN=...
RECALL_MCP_URL=...
```

`~/.zshrc` sources `~/.zshrc.local` at the very end (if present) for host-specific config that doesn't belong in this repo — API tokens, VM secrets, per-machine PATH/alias overrides, etc. The file is `chmod 600` and not tracked here. Create it on each new machine and source whatever that host needs:

```zsh
# example ~/.zshrc.local
[[ -s ~/.github-api-token ]] && source ~/.github-api-token  # laptop
[[ -s ~/.exedevrc ]] && source ~/.exedevrc                  # exe.dev VM
```
