#!/bin/bash
# Dotfiles installation script - creates symbolic links for all configuration files
#
#   ./install.sh              link the files (safe to re-run)
#   ./install.sh --packages   also install the Homebrew packages (Brewfile,
#                             plus the role's own list if it has one), oh-my-zsh, Claude Code and oMLX
#                             where they are missing, the Ruby that
#                             mise/config.toml names, and on a factory
#                             machine the nightly Homebrew upgrade job

set -e

PACKAGES=0
for arg in "$@"; do
    case "$arg" in
        --packages) PACKAGES=1 ;;
        *)
            echo "Unknown option '$arg'. The only option is --packages." >&2
            exit 1
            ;;
    esac
done

DOTFILES_DIR="$HOME/.dotfiles"
BACKUP_DIR="$HOME/.dotfiles_backup_$(date +%Y%m%d_%H%M%S)"

# Function to create a symbolic link with backup
link_file() {
    local source="$1"
    local target="$2"
    local target_dir=$(dirname "$target")

    # Create target directory if it doesn't exist
    if [ ! -d "$target_dir" ]; then
        echo "Creating directory: $target_dir"
        mkdir -p "$target_dir"
    fi

    # Backup existing file if it exists and is not already a symlink to our dotfiles
    if [ -e "$target" ] || [ -L "$target" ]; then
        if [ "$(readlink "$target")" != "$source" ]; then
            echo "Backing up existing file: $target"
            mkdir -p "$BACKUP_DIR"
            mv "$target" "$BACKUP_DIR/"
        else
            echo "Already linked: $target"
            return
        fi
    fi

    echo "Linking: $source -> $target"
    ln -s "$source" "$target"
}

# Copy a tracked template into place on first install. The agents rewrite these
# files at runtime, so an existing one is never overwritten.
seed_file() {
    local template="$1"
    local target="$2"

    if [ ! -e "$target" ]; then
        echo "Seeding $target from $(basename "$template")"
        cp "$template" "$target"
    else
        echo "Keeping existing $target"
    fi
}

# Install launchd/<name>.plist as this user's job com.brianfoshee.<name>, with
# this home folder filled in, and load it.
load_job() {
    local label="com.brianfoshee.$1"
    local job="$HOME/Library/LaunchAgents/$label.plist"

    mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
    sed "s|__HOME__|$HOME|g" "$DOTFILES_DIR/launchd/$1.plist" > "$job"
    # Unload the copy from an earlier run, so the new file is the one loaded.
    launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
    launchctl bootstrap "gui/$(id -u)" "$job"
}

echo "Installing dotfiles from $DOTFILES_DIR"
echo

# Core configuration files
link_file "$DOTFILES_DIR/gemrc" "$HOME/.gemrc"
link_file "$DOTFILES_DIR/gitignore_global" "$HOME/.gitignore_global"
link_file "$DOTFILES_DIR/ignore" "$HOME/.ignore"
link_file "$DOTFILES_DIR/hushlogin" "$HOME/.hushlogin"
link_file "$DOTFILES_DIR/psqlrc" "$HOME/.psqlrc"
link_file "$DOTFILES_DIR/sqliterc" "$HOME/.sqliterc"
link_file "$DOTFILES_DIR/tmux.conf" "$HOME/.tmux.conf"
link_file "$DOTFILES_DIR/vimrc" "$HOME/.vimrc"
link_file "$DOTFILES_DIR/zshrc" "$HOME/.zshrc"
link_file "$DOTFILES_DIR/mise/config.toml" "$HOME/.config/mise/config.toml"

# Git settings. The tracked file holds what every machine shares; the identity
# stays in ~/.gitconfig.local. A ~/.gitconfig from before this split holds that
# identity, so it becomes the local file instead of going to the backup folder.
if [ -f "$HOME/.gitconfig" ] && [ ! -L "$HOME/.gitconfig" ] && [ ! -e "$HOME/.gitconfig.local" ]; then
    echo "Moving existing ~/.gitconfig to ~/.gitconfig.local"
    mv "$HOME/.gitconfig" "$HOME/.gitconfig.local"
fi
link_file "$DOTFILES_DIR/gitconfig" "$HOME/.gitconfig"
seed_file "$DOTFILES_DIR/gitconfig.local.example" "$HOME/.gitconfig.local"

# Vim color scheme
link_file "$DOTFILES_DIR/nofrils-dark.vim" "$HOME/.vim/colors/nofrils-dark.vim"

# Agent rules, read by every coding agent through ~/.agents
link_file "$DOTFILES_DIR/agents" "$HOME/.agents"

# Pick this machine's agent rules: DOTFILES_ROLE=personal (default) or
# DOTFILES_ROLE=factory. Without DOTFILES_ROLE, an existing role is kept.
if [ -z "$DOTFILES_ROLE" ] && [ -f "$HOME/.machine_role" ]; then
    DOTFILES_ROLE="$(cat "$HOME/.machine_role")"
    echo "Keeping existing role: $DOTFILES_ROLE"
fi
DOTFILES_ROLE="${DOTFILES_ROLE:-personal}"
ROLE_FILE="$DOTFILES_DIR/agents/roles/$DOTFILES_ROLE.md"
if [ ! -f "$ROLE_FILE" ]; then
    echo "Unknown DOTFILES_ROLE '$DOTFILES_ROLE': no agents/roles/$DOTFILES_ROLE.md" >&2
    exit 1
fi
link_file "$ROLE_FILE" "$HOME/.agents/role.md"
# The prompt and tmux bar read this to tell the factory box apart
echo "$DOTFILES_ROLE" > "$HOME/.machine_role"

# Packages come before the oh-my-zsh theme link below, which needs oh-my-zsh.
if [ "$PACKAGES" = 1 ]; then
    if ! command -v brew >/dev/null 2>&1; then
        echo "Homebrew is not installed. Install it from https://brew.sh, then run this again." >&2
        exit 1
    fi
    echo "Installing packages for every machine"
    brew bundle --file="$DOTFILES_DIR/Brewfile"
    # A role with nothing beyond the shared list has no Brewfile of its own.
    if [ -f "$DOTFILES_DIR/Brewfile.$DOTFILES_ROLE" ]; then
        echo "Installing packages for role $DOTFILES_ROLE"
        brew bundle --file="$DOTFILES_DIR/Brewfile.$DOTFILES_ROLE"
    fi
    if [ ! -d "$HOME/.oh-my-zsh" ]; then
        echo "Installing oh-my-zsh"
        git clone --depth 1 https://github.com/ohmyzsh/ohmyzsh.git "$HOME/.oh-my-zsh"
    fi
    # Claude Code and oMLX come from their own downloads, not Homebrew.
    # Claude Code's installer puts it at ~/.local/bin/claude, and it updates itself.
    if [ ! -x "$HOME/.local/bin/claude" ]; then
        echo "Installing Claude Code"
        installer="$(curl -fsSL https://claude.ai/install.sh)"
        bash <<<"$installer"
    fi
    bash "$DOTFILES_DIR/install_omlx.sh"
    if [ "$DOTFILES_ROLE" = factory ]; then
        # No one is at a factory machine to upgrade its packages, so a nightly job does.
        echo "Installing the nightly Homebrew upgrade job"
        load_job brew-upgrade

        # oMLX has no metrics page, so a job writes its numbers to a file each
        # minute for Alloy to read.
        echo "Installing the oMLX stats job"
        mkdir -p "$HOME/.local/state/omlx-stats"
        load_job omlx-stats

        # A factory machine sends its CPU, memory and disk stats to Grafana
        # through Alloy, which reads every .alloy file in its folder.
        alloy_dir="$(brew --prefix)/etc/grafana-alloy"
        link_file "$DOTFILES_DIR/alloy/machine.alloy" "$alloy_dir/machine.alloy"
        seed_file "$DOTFILES_DIR/alloy/remote.alloy.example" "$alloy_dir/remote.alloy"
        # remote.alloy holds the token that lets this machine write to Grafana.
        chmod 600 "$alloy_dir/remote.alloy"
        if grep -q GRAFANA_PUSH_ADDRESS "$alloy_dir/remote.alloy"; then
            echo "Stats are not sent yet: fill in $alloy_dir/remote.alloy, then run this again."
        else
            brew services restart grafana-alloy
        fi
    fi
fi

# Agents that can't import files (Codex) read one combined copy of the rules.
# It is rebuilt here, so re-run install.sh after the rules change.
echo "Building ~/.agents/AGENTS.md for role $DOTFILES_ROLE"
{
    echo "<!-- Built by install.sh from agents/shared.md and agents/roles/$DOTFILES_ROLE.md. Edit those and re-run install.sh. -->"
    echo
    cat "$DOTFILES_DIR/agents/shared.md"
    echo
    cat "$ROLE_FILE"
} > "$DOTFILES_DIR/agents/AGENTS.md"

# Claude Code configuration
link_file "$DOTFILES_DIR/claude" "$HOME/.claude"
seed_file "$HOME/.claude/settings.json.example" "$HOME/.claude/settings.json"

# Codex configuration
link_file "$DOTFILES_DIR/codex" "$HOME/.codex"
link_file "$DOTFILES_DIR/agents/AGENTS.md" "$HOME/.codex/AGENTS.md"
seed_file "$HOME/.codex/config.toml.example" "$HOME/.codex/config.toml"

# Register once so later installs respect changes made in /statusline.
python3 - <<'PY'
import json
import tomllib
from pathlib import Path

config = Path.home() / ".codex/config.toml"
original = config.read_text()
settings = tomllib.loads(original)
if "dotfiles-statusline" not in settings.get("mcp_servers", {}):
    print("Registering Codex status line")
    provider = config.with_name("statusline.py")
    addition = f"""
[mcp_servers.dotfiles-statusline]
command = "python3"
args = ["-u", {json.dumps(str(provider))}]
"""
    if "status_line_provider" not in settings.get("tui", {}):
        addition += """
[tui.status_line_provider]
server = "dotfiles-statusline"
tool = "statusline"
"""
    tomllib.loads(original + addition)
    with config.open("a") as file:
        file.write(addition)
PY

# Pi and Hermes, where they are installed. Each keeps its own state in its home
# folder, so only the rules file is linked in. Both read the combined copy.
if command -v pi >/dev/null 2>&1; then
    # Pi reads ~/.agents/skills itself.
    link_file "$DOTFILES_DIR/agents/AGENTS.md" "$HOME/.pi/agent/AGENTS.md"
fi

if command -v hermes >/dev/null 2>&1; then
    # SOUL.md is the only file Hermes reads on every run, whatever the project.
    link_file "$DOTFILES_DIR/agents/AGENTS.md" "$HOME/.hermes/SOUL.md"
    # Hermes reads ~/.agents/skills only when its config lists the folder.
    hermes_skill_dirs="$(hermes config get skills.external_dirs 2>/dev/null || true)"
    case "$hermes_skill_dirs" in
        *'~/.agents/skills'*)
            echo "Hermes already reads ~/.agents/skills"
            ;;
        '' | *'[]'*)
            echo "Telling Hermes to read ~/.agents/skills"
            hermes config set skills.external_dirs '["~/.agents/skills"]'
            ;;
        *)
            echo "Hermes lists other skill folders: add ~/.agents/skills to skills.external_dirs by hand" >&2
            ;;
    esac
fi

# oh-my-zsh theme (only if oh-my-zsh is installed)
if [ -d "$HOME/.oh-my-zsh/themes" ]; then
    link_file "$DOTFILES_DIR/brianfoshee.zsh-theme" "$HOME/.oh-my-zsh/themes/brianfoshee.zsh-theme"
else
    echo "Skipping oh-my-zsh theme (oh-my-zsh not installed)"
fi

# Last, so mise reads the config linked above.
if [ "$PACKAGES" = 1 ]; then
    echo "Installing the tools mise manages"
    mise install
fi

echo
echo "Dotfiles installation complete!"

if [ -d "$BACKUP_DIR" ]; then
    echo "Backups saved to: $BACKUP_DIR"
fi
