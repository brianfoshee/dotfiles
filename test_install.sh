#!/bin/bash
# Tests for install.sh. Each test copies the tracked files into a throwaway
# home folder and runs the installer there, so nothing on this machine changes.
#
#   bash test_install.sh

set -u

REPO="$(cd "$(dirname "$0")" && pwd)"
FAILED=0
SCRATCH="$(mktemp -d)"
trap 'rm -rf "$SCRATCH"' EXIT

# Make a home folder holding a copy of the repo's tracked and new files.
new_home() {
    local home
    home="$(mktemp -d "$SCRATCH/home.XXXXXX")"
    mkdir -p "$home/.dotfiles"
    (cd "$REPO" && git ls-files -z --cached --others --exclude-standard |
        tar -cf - --null -T - 2>/dev/null) | tar -xf - -C "$home/.dotfiles"
    echo "$home"
}

# Run the installer in that home. Arguments after the home go to install.sh.
# PATH holds the system's programs and the home's stand-ins (see stub), never
# the agents or Homebrew installed on this machine.
run_install() {
    local home="$1"
    shift
    (cd "$home" && HOME="$home" PATH="$home/stubs:/usr/bin:/bin" \
        bash "$home/.dotfiles/install.sh" "$@") >"$home/install.log" 2>&1
}

ok() { echo "ok   $1"; }
fail() {
    echo "FAIL $1"
    FAILED=1
}
check() {
    local name="$1"
    shift
    if "$@"; then ok "$name"; else fail "$name"; fi
}
links_to() { [ "$(readlink "$1")" = "$2" ]; }
holds() { grep -qsF -- "$2" "$1"; }
lacks() { [ -f "$1" ] && ! grep -qiF -- "$2" "$1"; }

test_gitconfig_is_linked_and_seeded() {
    local home
    home="$(new_home)"
    run_install "$home"
    check "gitconfig: ~/.gitconfig links to the tracked file" \
        links_to "$home/.gitconfig" "$home/.dotfiles/gitconfig"
    check "gitconfig: ~/.gitconfig.local is seeded from the example" \
        cmp -s "$home/.gitconfig.local" "$home/.dotfiles/gitconfig.local.example"
    check "gitconfig: the tracked file names no email" \
        lacks "$home/.dotfiles/gitconfig" "email"
}

test_existing_gitconfig_becomes_the_local_file() {
    local home
    home="$(new_home)"
    printf '[user]\n\tname = Someone\n\temail = someone@example.com\n' >"$home/.gitconfig"
    run_install "$home"
    check "gitconfig: an existing ~/.gitconfig moves to ~/.gitconfig.local" \
        holds "$home/.gitconfig.local" "someone@example.com"
    check "gitconfig: ~/.gitconfig is then the link" \
        links_to "$home/.gitconfig" "$home/.dotfiles/gitconfig"
    check "gitconfig: git still reads the identity through the include" \
        test "$(HOME="$home" git config --global --includes user.email)" = "someone@example.com"
}

test_existing_local_gitconfig_is_kept() {
    local home
    home="$(new_home)"
    printf '[user]\n\temail = old@example.com\n' >"$home/.gitconfig"
    printf '[user]\n\temail = kept@example.com\n' >"$home/.gitconfig.local"
    run_install "$home"
    check "gitconfig: ~/.gitconfig is linked beside an existing local file" \
        links_to "$home/.gitconfig" "$home/.dotfiles/gitconfig"
    check "gitconfig: an existing ~/.gitconfig.local is not overwritten" \
        holds "$home/.gitconfig.local" "kept@example.com"
}

# A stand-in program on PATH that records how it was called. A third argument
# is more shell for it to run, such as an answer to print.
stub() {
    local home="$1" name="$2" extra="${3:-}"
    mkdir -p "$home/stubs"
    printf '#!/bin/bash\necho "%s $*" >>"%s/calls.log"\n%s\n' "$name" "$home" "$extra" >"$home/stubs/$name"
    chmod +x "$home/stubs/$name"
}

test_packages_are_left_alone_by_default() {
    local home
    home="$(new_home)"
    stub "$home" brew
    run_install "$home"
    check "packages: a plain run installs none" test ! -e "$home/calls.log"
}

test_packages_installs_the_shared_and_role_lists() {
    local home
    home="$(new_home)"
    stub "$home" brew
    mkdir -p "$home/.oh-my-zsh/themes"
    DOTFILES_ROLE=factory run_install "$home" --packages
    check "packages: installs the shared list" \
        holds "$home/calls.log" "brew bundle --file=$home/.dotfiles/Brewfile"
    check "packages: installs the role's list" \
        holds "$home/calls.log" "brew bundle --file=$home/.dotfiles/Brewfile.factory"
    check "packages: leaves the other role's list alone" \
        lacks "$home/calls.log" "Brewfile.personal"
}

test_packages_gets_oh_my_zsh_when_missing() {
    local home
    home="$(new_home)"
    stub "$home" brew
    stub "$home" git
    run_install "$home" --packages
    check "packages: clones oh-my-zsh into ~/.oh-my-zsh" \
        holds "$home/calls.log" "git clone --depth 1 https://github.com/ohmyzsh/ohmyzsh.git $home/.oh-my-zsh"
}

test_packages_needs_homebrew() {
    local home status
    home="$(new_home)"
    run_install "$home" --packages
    status=$?
    check "packages: stops when Homebrew is missing" test "$status" -ne 0
    check "packages: says Homebrew is missing" holds "$home/install.log" "Homebrew is not installed"
}

test_unknown_option_is_refused() {
    local home status
    home="$(new_home)"
    run_install "$home" --nonsense
    status=$?
    check "options: an unknown one stops the install" test "$status" -ne 0
    check "options: nothing is linked" test ! -e "$home/.zshrc"
}

test_mise_config_is_linked() {
    local home
    home="$(new_home)"
    run_install "$home"
    check "mise: ~/.config/mise/config.toml links to the tracked file" \
        links_to "$home/.config/mise/config.toml" "$home/.dotfiles/mise/config.toml"
    check "mise: project .ruby-version files are read" \
        holds "$home/.dotfiles/mise/config.toml" 'idiomatic_version_file_enable_tools = ["ruby"]'
}

test_packages_installs_the_mise_tools_after_linking() {
    local home
    home="$(new_home)"
    stub "$home" brew
    stub "$home" mise "[ -L \"$home/.config/mise/config.toml\" ] && echo 'mise saw its config' >>\"$home/calls.log\""
    mkdir -p "$home/.oh-my-zsh/themes"
    run_install "$home" --packages
    check "mise: --packages runs mise install" holds "$home/calls.log" "mise install"
    check "mise: its config is linked before it runs" holds "$home/calls.log" "mise saw its config"
}

test_agents_not_installed_get_no_folders() {
    local home
    home="$(new_home)"
    run_install "$home"
    check "agents: no ~/.pi without Pi" test ! -e "$home/.pi"
    check "agents: no ~/.hermes without Hermes" test ! -e "$home/.hermes"
}

test_pi_reads_the_shared_rules() {
    local home
    home="$(new_home)"
    stub "$home" pi
    run_install "$home"
    check "pi: ~/.pi/agent/AGENTS.md links to the built rules" \
        links_to "$home/.pi/agent/AGENTS.md" "$home/.dotfiles/agents/AGENTS.md"
}

test_hermes_reads_the_shared_rules_and_skills() {
    local home
    home="$(new_home)"
    stub "$home" hermes '[ "$1 $2" = "config get" ] && echo "[]"'
    run_install "$home"
    check "hermes: ~/.hermes/SOUL.md links to the built rules" \
        links_to "$home/.hermes/SOUL.md" "$home/.dotfiles/agents/AGENTS.md"
    check "hermes: is told to read ~/.agents/skills" \
        holds "$home/calls.log" 'hermes config set skills.external_dirs ["~/.agents/skills"]'
}

test_hermes_skills_setting_is_left_when_already_right() {
    local home
    home="$(new_home)"
    stub "$home" hermes '[ "$1 $2" = "config get" ] && echo "  - ~/.agents/skills"'
    run_install "$home"
    check "hermes: an existing ~/.agents/skills entry is not set again" \
        lacks "$home/calls.log" "config set"
}

test_hermes_other_skill_folders_are_not_overwritten() {
    local home
    home="$(new_home)"
    stub "$home" hermes '[ "$1 $2" = "config get" ] && echo "  - /some/other/skills"'
    run_install "$home"
    check "hermes: a list of other folders is not replaced" \
        lacks "$home/calls.log" "config set"
    check "hermes: says to add the folder by hand" \
        holds "$home/install.log" "add ~/.agents/skills to skills.external_dirs"
}

test_gitconfig_is_linked_and_seeded
test_existing_gitconfig_becomes_the_local_file
test_existing_local_gitconfig_is_kept
test_packages_are_left_alone_by_default
test_packages_installs_the_shared_and_role_lists
test_packages_gets_oh_my_zsh_when_missing
test_packages_needs_homebrew
test_unknown_option_is_refused
test_mise_config_is_linked
test_packages_installs_the_mise_tools_after_linking
test_agents_not_installed_get_no_folders
test_pi_reads_the_shared_rules
test_hermes_reads_the_shared_rules_and_skills
test_hermes_skills_setting_is_left_when_already_right
test_hermes_other_skill_folders_are_not_overwritten

exit $FAILED
