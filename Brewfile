# Packages every machine gets, whatever its role: what it takes to run coding
# agents, build apps and serve models. A factory machine gets exactly this
# list. Brewfile.personal adds what only Brian's own computers want.
# `install.sh --packages` installs both where they apply.
#
# Not here, because Homebrew is not how they install:
#   - Claude Code and oMLX: `install.sh --packages` downloads both
#   - Xcode: through the Xcodes app below

tap "hashicorp/tap"

# Browser automation for agents
brew "agent-browser"
# Container runtime; some MCP servers run as containers
brew "colima"
# Docker command-line client, used with colima
brew "docker"
# GitHub command-line tool
brew "gh"
# Distributed revision control system
brew "git"
# Go programming language
brew "go"
# Hermes agent
brew "hermes-agent"
# Lightweight and flexible command-line JSON processor
brew "jq"
# YAML parser, which building Ruby needs
brew "libyaml"
# Polyglot runtime manager; installs Ruby (see mise/config.toml)
brew "mise"
# Node.js, which agent-browser and npm-installed tools run on
brew "node"
# Pi coding agent
brew "pi-coding-agent"
# Codex status line and TOML configuration
brew "python"
# Search tool like grep and The Silver Searcher
brew "ripgrep"
# Rust compiler. Ruby is built with its YJIT speed-up only when this is present
brew "rust"
# Terminal multiplexer
brew "tmux"
# Run the MCP sync with its Python dependencies
brew "uv"
# Vi 'workalike' with many additional features
brew "vim"
# Image processing library the web app uses
brew "vips"
# Infrastructure as code
brew "hashicorp/tap/terraform"
# Sends a factory machine's stats to Grafana
brew "grafana-alloy"

# Claude desktop app
cask "claude"
# OpenAI's Codex coding agent
cask "codex"
# Web browser; the Rails browser tests drive it
cask "google-chrome"
# Private network between Brian's machines
cask "tailscale-app"
# Installs and switches Xcode versions
cask "xcodes-app"
