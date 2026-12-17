# Dotfiles Setup

## Initial Installation

The installer requires Python 3.11 or newer (`brew install python`).

```bash
cd ~/.dotfiles
./install.sh
```

The installer links the dotfiles and registers [the Codex status line](codex/statusline.py)
in `~/.codex/config.toml`. It selects **Dotfiles statusline** unless you've already
chosen a provider. Restart Codex to load changes. To switch providers, run
`/statusline` and choose **Choose a status line provider**. Later installs keep
your choice.

## Manual symlinks

```bash
# Core configuration files
ln -s ~/.dotfiles/gemrc ~/.gemrc
ln -s ~/.dotfiles/gitignore_global ~/.gitignore_global
ln -s ~/.dotfiles/ignore ~/.ignore
ln -s ~/.dotfiles/hushlogin ~/.hushlogin
ln -s ~/.dotfiles/psqlrc ~/.psqlrc
ln -s ~/.dotfiles/sqliterc ~/.sqliterc
ln -s ~/.dotfiles/tmux.conf ~/.tmux.conf
ln -s ~/.dotfiles/vimrc ~/.vimrc
ln -s ~/.dotfiles/zshrc ~/.zshrc
ln -s ~/.dotfiles/nofrils-dark.vim ~/.vim/colors/nofrils-dark.vim

# Coding agent rules, Claude Code and Codex configuration
# (install.sh also links this machine's role rules and builds ~/.agents/AGENTS.md)
ln -s ~/.dotfiles/agents ~/.agents
ln -s ~/.dotfiles/claude ~/.claude
ln -s ~/.dotfiles/codex ~/.codex

# oh-my-zsh theme
ln -s ~/.dotfiles/brianfoshee.zsh-theme ~/.oh-my-zsh/themes/brianfoshee.zsh-theme
```

## Machine-Specific Config

`~/.zshrc` sources `~/.zshrc.local` at the very end (if present) for host-specific config that doesn't belong in this repo — API tokens, VM secrets, per-machine PATH/alias overrides, etc. The file is `chmod 600` and not tracked here. Create it on each new machine and source whatever that host needs:

```zsh
# example ~/.zshrc.local
[[ -s ~/.github-api-token ]] && source ~/.github-api-token  # laptop
[[ -s ~/.exedevrc ]] && source ~/.exedevrc                  # exe.dev VM
```
