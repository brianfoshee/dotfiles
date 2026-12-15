#!/bin/bash
# Tests for install.sh, install_omlx.sh and brew_upgrade.sh. Each test copies the tracked files into a throwaway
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
    # No test reaches the network: curl is a stand-in, and oMLX counts as
    # installed unless a test removes it.
    stub "$home" curl
    mkdir -p "$home/Applications/oMLX.app"
    # No test loads a job on this machine: launchctl is a stand-in too.
    stub "$home" launchctl
    echo "$home"
}

# Run the installer in that home. Arguments after the home go to install.sh.
# PATH holds the system's programs and the home's stand-ins (see stub), never
# the agents or Homebrew installed on this machine.
run_install() {
    local home="$1"
    shift
    (cd "$home" && HOME="$home" PATH="$home/stubs:/usr/bin:/bin" OMLX_APP_DIR="$home/Applications" \
        bash "$home/.dotfiles/install.sh" "$@") >"$home/install.log" 2>&1
}

# Run the oMLX downloader in that home, on the macOS version given.
run_omlx() {
    local home="$1" macos="$2"
    stub "$home" sw_vers "echo $macos"
    (cd "$home" && HOME="$home" PATH="$home/stubs:/usr/bin:/bin" OMLX_APP_DIR="$home/Applications" \
        bash "$home/.dotfiles/install_omlx.sh") >"$home/omlx.log" 2>&1
}

# Stand-ins for what the oMLX downloader calls: a release list from GitHub, a
# disk image that holds the app, and a signature by the team given.
omlx_stubs() {
    local home="$1" team="$2"
    rm -rf "$home/Applications/oMLX.app"
    cat >"$home/releases.json" <<'JSON'
[
  {"tag_name": "v0.9.0rc1", "assets": [
    {"name": "oMLX-0.9.0rc1-macos26-27.dmg", "browser_download_url": "https://example.com/oMLX-0.9.0rc1-macos26-27.dmg"}]},
  {"tag_name": "v0.8.5", "assets": [
    {"name": "omlx-0.8.5-cp313.whl", "browser_download_url": "https://example.com/omlx-0.8.5-cp313.whl"},
    {"name": "oMLX-0.8.5-macos15-sequoia.dmg", "browser_download_url": "https://example.com/oMLX-0.8.5-macos15-sequoia.dmg"},
    {"name": "oMLX-0.8.5-macos26-27.dmg", "browser_download_url": "https://example.com/oMLX-0.8.5-macos26-27.dmg"}]},
  {"tag_name": "v0.8.4", "assets": [
    {"name": "oMLX-0.8.4-macos26-27.dmg", "browser_download_url": "https://example.com/oMLX-0.8.4-macos26-27.dmg"}]}
]
JSON
    stub "$home" curl "case \"\$*\" in *api.github.com*) cat \"$home/releases.json\" ;; esac"
    stub "$home" hdiutil "[ \"\$1\" = attach ] && mkdir -p \"\${@: -1}/oMLX.app\" && touch \"\${@: -1}/oMLX.app/from-the-image\"; true"
    stub "$home" codesign "echo TeamIdentifier=$team >&2"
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
    DOTFILES_ROLE=personal run_install "$home" --packages
    check "packages: installs the shared list" \
        holds "$home/calls.log" "brew bundle --file=$home/.dotfiles/Brewfile"
    check "packages: installs the role's list" \
        holds "$home/calls.log" "brew bundle --file=$home/.dotfiles/Brewfile.personal"
}

test_packages_for_a_role_with_no_list_of_its_own() {
    local home status
    home="$(packages_home)"
    DOTFILES_ROLE=factory run_install "$home" --packages
    status=$?
    check "packages: a role with no list still installs" test "$status" -eq 0
    check "packages: it gets the shared list" \
        holds "$home/calls.log" "brew bundle --file=$home/.dotfiles/Brewfile"
    check "packages: and no other" lacks "$home/calls.log" "Brewfile."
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

test_packages_installs_claude_code_when_missing() {
    local home
    home="$(new_home)"
    stub "$home" brew
    stub "$home" mise
    mkdir -p "$home/.oh-my-zsh/themes"
    run_install "$home" --packages
    check "claude code: its installer is fetched" \
        holds "$home/calls.log" "curl -fsSL https://claude.ai/install.sh"
}

test_packages_leaves_an_installed_claude_code() {
    local home
    home="$(new_home)"
    stub "$home" brew
    stub "$home" mise
    mkdir -p "$home/.oh-my-zsh/themes" "$home/.local/bin"
    printf '#!/bin/bash\n' >"$home/.local/bin/claude"
    chmod +x "$home/.local/bin/claude"
    run_install "$home" --packages
    check "claude code: an installed one is not fetched again" \
        lacks "$home/calls.log" "claude.ai/install.sh"
}

test_omlx_is_left_alone_when_installed() {
    local home
    home="$(new_home)"
    run_omlx "$home" 27.2.1
    check "omlx: nothing is downloaded when the app is there" \
        lacks "$home/omlx.log" "Downloading"
}

test_omlx_installs_the_newest_full_release_for_this_macos() {
    local home
    home="$(new_home)"
    omlx_stubs "$home" PSK5Q5T46L
    run_omlx "$home" 27.2.1
    check "omlx: downloads the newest release that is not a test build" \
        holds "$home/calls.log" "https://example.com/oMLX-0.8.5-macos26-27.dmg"
    check "omlx: skips the release candidate" lacks "$home/calls.log" "0.9.0rc1-macos"
    check "omlx: the app from the image lands in Applications" \
        test -e "$home/Applications/oMLX.app/from-the-image"
    check "omlx: the image is ejected" holds "$home/calls.log" "hdiutil detach"
}

test_omlx_picks_the_image_for_macos_15() {
    local home
    home="$(new_home)"
    omlx_stubs "$home" PSK5Q5T46L
    run_omlx "$home" 15.6
    check "omlx: macOS 15 gets the Sequoia image" \
        holds "$home/calls.log" "https://example.com/oMLX-0.8.5-macos15-sequoia.dmg"
}

test_omlx_refuses_an_app_signed_by_someone_else() {
    local home status
    home="$(new_home)"
    omlx_stubs "$home" SOMEONEELSE
    run_omlx "$home" 27.2.1
    status=$?
    check "omlx: stops on the wrong signer" test "$status" -ne 0
    check "omlx: installs nothing" test ! -e "$home/Applications/oMLX.app"
    check "omlx: says who signed it" holds "$home/omlx.log" "SOMEONEELSE"
}

test_omlx_refuses_a_macos_it_has_no_image_for() {
    local home status
    home="$(new_home)"
    omlx_stubs "$home" PSK5Q5T46L
    run_omlx "$home" 14.7
    status=$?
    check "omlx: stops on a macOS with no image" test "$status" -ne 0
    check "omlx: downloads nothing for it" lacks "$home/calls.log" ".dmg"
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

UPGRADE_JOB="Library/LaunchAgents/com.brianfoshee.brew-upgrade.plist"

test_factory_gets_the_nightly_upgrade_job() {
    local home
    home="$(packages_home)"
    DOTFILES_ROLE=factory run_install "$home" --packages
    check "upgrade job: a factory machine gets the job file" \
        plutil -lint -s "$home/$UPGRADE_JOB"
    check "upgrade job: it runs the upgrade script in this home" \
        holds "$home/$UPGRADE_JOB" "<string>$home/.dotfiles/brew_upgrade.sh</string>"
    check "upgrade job: it logs in this home" \
        holds "$home/$UPGRADE_JOB" "<string>$home/Library/Logs/brew-upgrade.log</string>"
    check "upgrade job: the job is loaded" \
        holds "$home/calls.log" "launchctl bootstrap gui/$(id -u) $home/$UPGRADE_JOB"
}

test_personal_gets_no_upgrade_job() {
    local home
    home="$(new_home)"
    stub "$home" brew
    stub "$home" mise
    mkdir -p "$home/.oh-my-zsh/themes"
    DOTFILES_ROLE=personal run_install "$home" --packages
    check "upgrade job: a personal machine gets no job file" test ! -e "$home/$UPGRADE_JOB"
    check "upgrade job: and loads nothing" lacks "$home/calls.log" "launchctl"
}

test_plain_run_leaves_the_upgrade_job_alone() {
    local home
    home="$(new_home)"
    DOTFILES_ROLE=factory run_install "$home"
    check "upgrade job: a plain run writes no job file" test ! -e "$home/$UPGRADE_JOB"
}

# Run the upgrade script in that home.
run_upgrade() {
    local home="$1"
    (cd "$home" && HOME="$home" PATH="$home/stubs:/usr/bin:/bin" \
        bash "$home/.dotfiles/brew_upgrade.sh") >"$home/upgrade.log" 2>&1
}

test_upgrade_updates_upgrades_and_cleans_up() {
    local home
    home="$(new_home)"
    stub "$home" brew
    run_upgrade "$home"
    check "upgrade: updates, upgrades, then cleans up" \
        test "$(tr '\n' ',' <"$home/calls.log")" = "brew update,brew upgrade,brew cleanup,"
}

test_upgrade_stops_when_the_update_fails() {
    local home status
    home="$(new_home)"
    stub "$home" brew '[ "$1" != update ]'
    run_upgrade "$home"
    status=$?
    check "upgrade: fails when the update fails" test "$status" -ne 0
    check "upgrade: and upgrades nothing" lacks "$home/calls.log" "brew upgrade"
}

# A home ready for --packages, with a stand-in Homebrew whose folder is
# $home/brew.
packages_home() {
    local home
    home="$(new_home)"
    stub "$home" brew "[ \"\$1\" = --prefix ] && echo \"$home/brew\"; true"
    stub "$home" mise
    mkdir -p "$home/.oh-my-zsh/themes"
    echo "$home"
}

test_factory_gets_the_stats_config_and_waits_for_the_address() {
    local home alloy
    home="$(packages_home)"
    alloy="$home/brew/etc/grafana-alloy"
    DOTFILES_ROLE=factory run_install "$home" --packages
    check "stats: the tracked config is linked into Alloy's folder" \
        links_to "$alloy/machine.alloy" "$home/.dotfiles/alloy/machine.alloy"
    check "stats: remote.alloy is seeded from the example" \
        cmp -s "$alloy/remote.alloy" "$home/.dotfiles/alloy/remote.alloy.example"
    check "stats: remote.alloy is readable by its owner only" \
        test "$(stat -f %Lp "$alloy/remote.alloy")" = 600
    check "stats: the service waits until remote.alloy is filled in" \
        lacks "$home/calls.log" "brew services"
    check "stats: says what to fill in" holds "$home/install.log" "$alloy/remote.alloy"
}

test_factory_starts_the_stats_service_once_filled_in() {
    local home alloy
    home="$(packages_home)"
    alloy="$home/brew/etc/grafana-alloy"
    mkdir -p "$alloy"
    echo 'prometheus.remote_write "grafana" { }' >"$alloy/remote.alloy"
    DOTFILES_ROLE=factory run_install "$home" --packages
    check "stats: a filled-in remote.alloy is kept" \
        holds "$alloy/remote.alloy" 'prometheus.remote_write "grafana" { }'
    check "stats: the service is started" \
        holds "$home/calls.log" "brew services restart grafana-alloy"
}

test_factory_gets_the_omlx_stats_job() {
    local home job
    home="$(packages_home)"
    job="$home/Library/LaunchAgents/com.brianfoshee.omlx-stats.plist"
    DOTFILES_ROLE=factory run_install "$home" --packages
    check "omlx stats: a factory machine gets the job file" plutil -lint -s "$job"
    # Run the job's own command, with a script that records what it was given.
    echo 'export OMLX_API_KEY=from-zshrc-local' >"$home/.zshrc.local"
    printf 'import os\nopen(os.path.expanduser("~/ran"), "w").write(os.environ.get("OMLX_API_KEY", "none"))\n' \
        >"$home/.dotfiles/omlx_stats.py"
    HOME="$home" /bin/zsh -c "$(plutil -extract ProgramArguments.2 raw "$job")"
    check "omlx stats: the job runs the script with the key from ~/.zshrc.local" \
        test "$(cat "$home/ran" 2>/dev/null)" = from-zshrc-local
    rm "$home/.zshrc.local" "$home/ran"
    HOME="$home" /bin/zsh -c "$(plutil -extract ProgramArguments.2 raw "$job")"
    check "omlx stats: and still runs it on a machine with no ~/.zshrc.local" \
        test "$(cat "$home/ran" 2>/dev/null)" = none
    check "omlx stats: the job is loaded" \
        holds "$home/calls.log" "launchctl bootstrap gui/$(id -u) $job"
    check "omlx stats: the folder Alloy reads is there" \
        test -d "$home/.local/state/omlx-stats"
}

test_personal_sends_no_stats() {
    local home
    home="$(packages_home)"
    DOTFILES_ROLE=personal run_install "$home" --packages
    check "stats: a personal machine gets no Alloy config" \
        test ! -e "$home/brew/etc/grafana-alloy"
    check "stats: and starts no service" lacks "$home/calls.log" "brew services"
    check "stats: and gets no jobs" test ! -e "$home/Library/LaunchAgents"
}

test_gitconfig_is_linked_and_seeded
test_factory_gets_the_stats_config_and_waits_for_the_address
test_factory_starts_the_stats_service_once_filled_in
test_personal_sends_no_stats
test_factory_gets_the_omlx_stats_job
test_factory_gets_the_nightly_upgrade_job
test_personal_gets_no_upgrade_job
test_plain_run_leaves_the_upgrade_job_alone
test_upgrade_updates_upgrades_and_cleans_up
test_upgrade_stops_when_the_update_fails
test_existing_gitconfig_becomes_the_local_file
test_existing_local_gitconfig_is_kept
test_packages_are_left_alone_by_default
test_packages_installs_the_shared_and_role_lists
test_packages_for_a_role_with_no_list_of_its_own
test_packages_gets_oh_my_zsh_when_missing
test_packages_needs_homebrew
test_unknown_option_is_refused
test_mise_config_is_linked
test_packages_installs_the_mise_tools_after_linking
test_packages_installs_claude_code_when_missing
test_packages_leaves_an_installed_claude_code
test_omlx_is_left_alone_when_installed
test_omlx_installs_the_newest_full_release_for_this_macos
test_omlx_picks_the_image_for_macos_15
test_omlx_refuses_an_app_signed_by_someone_else
test_omlx_refuses_a_macos_it_has_no_image_for
test_agents_not_installed_get_no_folders
test_pi_reads_the_shared_rules
test_hermes_reads_the_shared_rules_and_skills
test_hermes_skills_setting_is_left_when_already_right
test_hermes_other_skill_folders_are_not_overwritten

exit $FAILED
