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
run_install() {
    local home="$1"
    shift
    (cd "$home" && HOME="$home" bash "$home/.dotfiles/install.sh" "$@") >"$home/install.log" 2>&1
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

# A stand-in program on PATH that records how it was called.
stub() {
    local home="$1" name="$2"
    mkdir -p "$home/stubs"
    printf '#!/bin/bash\necho "%s $*" >>"%s/calls.log"\n' "$name" "$home" >"$home/stubs/$name"
    chmod +x "$home/stubs/$name"
}

test_packages_are_left_alone_by_default() {
    local home
    home="$(new_home)"
    stub "$home" brew
    (cd "$home" && HOME="$home" PATH="$home/stubs:$PATH" bash "$home/.dotfiles/install.sh") >"$home/install.log" 2>&1
    check "packages: a plain run installs none" test ! -e "$home/calls.log"
}

test_packages_installs_the_shared_and_role_lists() {
    local home
    home="$(new_home)"
    stub "$home" brew
    mkdir -p "$home/.oh-my-zsh/themes"
    (cd "$home" && HOME="$home" PATH="$home/stubs:$PATH" DOTFILES_ROLE=factory \
        bash "$home/.dotfiles/install.sh" --packages) >"$home/install.log" 2>&1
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
    (cd "$home" && HOME="$home" PATH="$home/stubs:$PATH" \
        bash "$home/.dotfiles/install.sh" --packages) >"$home/install.log" 2>&1
    check "packages: clones oh-my-zsh into ~/.oh-my-zsh" \
        holds "$home/calls.log" "git clone --depth 1 https://github.com/ohmyzsh/ohmyzsh.git $home/.oh-my-zsh"
}

test_packages_needs_homebrew() {
    local home status
    home="$(new_home)"
    (cd "$home" && HOME="$home" PATH="/usr/bin:/bin" bash "$home/.dotfiles/install.sh" --packages) >"$home/install.log" 2>&1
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

test_gitconfig_is_linked_and_seeded
test_existing_gitconfig_becomes_the_local_file
test_existing_local_gitconfig_is_kept
test_packages_are_left_alone_by_default
test_packages_installs_the_shared_and_role_lists
test_packages_gets_oh_my_zsh_when_missing
test_packages_needs_homebrew
test_unknown_option_is_refused

exit $FAILED
