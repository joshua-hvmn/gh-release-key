#!/usr/bin/env bats
# gh-release-key against the real gpg (in throwaway keyrings on tmpfs), a mocked
# GitHub (test/mocks/gh) and a keyserver that's a keyring (test/mocks/gpg).
#
# Each @test runs in its own subshell, so the test that replaces MASTER (with a
# protected master key) changes it for itself only, as meant. $stderr is set by
# bats' `run --separate-stderr` (older shellcheck doesn't know).
# shellcheck disable=SC2030,SC2031,SC2154

load test_helper

setup() {
    setup_env
}

teardown() {
    teardown_env
}

secret() { cat "$(env_dir "$1")/secrets/$2"; }
variable() { cat "$(env_dir "$1")/vars/$2"; }

# --- basics -------------------------------------------------------------------

@test "help and version" {
    run gh-release-key help
    [ "$status" -eq 0 ]
    [[ "$output" == "Usage: gh-release-key"* ]]
    run gh-release-key version
    [ "$output" = "gh-release-key $(tr -d '[:space:]' <"$REPO_ROOT/VERSION")" ]
    run gh-release-key frobnicate
    [ "$status" -eq 1 ]
}

@test "run as a gh extension, it suggests 'gh release-key' commands" {
    ext=$BATS_TEST_TMPDIR/share/gh/extensions/gh-release-key
    mkdir -p "$ext"
    cp "$REPO_ROOT/gh-release-key" "$REPO_ROOT/VERSION" "$ext/"
    run "$ext/gh-release-key" help
    [[ "${lines[0]}" == "Usage: gh release-key <command> [options]" ]]
    run "$ext/gh-release-key" version
    [ "$output" = "gh-release-key $(tr -d '[:space:]' <"$REPO_ROOT/VERSION")" ]
    run gh-release-key help
    [[ "${lines[0]}" == "Usage: gh-release-key <command> [options]" ]]
}

@test "refuses bad input before touching anything" {
    run gh-release-key new 'not a repo' --yes
    [[ "$output" == *"isn't owner/repo"* ]]
    run gh-release-key new tester/proj --yes --expire 0
    [[ "$output" == *"--expire must be 1d to 3y"* ]]
    run gh-release-key new tester/proj --yes --expire 4y
    [[ "$output" == *"--expire must be 1d to 3y"* ]]
    run gh-release-key new tester/proj --yes --keyserver hkp://keys.example
    [[ "$output" == *"hkps://"* ]]
    run gh-release-key new tester/proj --yes --reason compromised
    [[ "$output" == *"new doesn't take --reason"* ]]
    run gh-release-key new tester/proj --yes --master 1234
    [[ "$output" == *"40-digit fingerprint"* ]]
    [ "$(subkey_count)" -eq 0 ]
    [ ! -e "$(env_dir tester/proj)" ]
}

@test "github.com only: another GH_HOST is refused, and every gh call names github.com" {
    run env GH_HOST=ghe.example.com gh-release-key new tester/proj --yes
    [ "$status" -eq 1 ]
    [[ "$output" == *"works with github.com only (GH_HOST is ghe.example.com)"* ]]
    run ! grep -q '^gh ' "$MOCK_LOG"
    # With GH_HOST unset, gh could pick a host itself; it's pinned (teardown
    # checks every call, in every test)
    run gh-release-key check tester/proj
    grep -q '^gh api repos/tester/proj ' "$MOCK_LOG"
}

@test "config: read, validated, and refused if others can write it" {
    mkdir -p "$XDG_CONFIG_HOME/gh-release-key"
    printf 'master = %s\nexpire = 6m\nkeyserver = hkps://keyserver.invalid\n' "$MASTER" >"$XDG_CONFIG_HOME/gh-release-key/config"
    chmod 600 "$XDG_CONFIG_HOME/gh-release-key/config"
    run gh-release-key list
    [ "$status" -eq 0 ]
    printf 'colour = blue\n' >"$XDG_CONFIG_HOME/gh-release-key/config"
    run gh-release-key list
    [[ "$output" == *"unknown setting 'colour'"* ]]
    printf 'master = %s\nkeyserver = hkps://keyserver.invalid\n' "$MASTER" >"$XDG_CONFIG_HOME/gh-release-key/config"
    chmod 666 "$XDG_CONFIG_HOME/gh-release-key/config"
    run gh-release-key list
    [[ "$output" == *"writable by others"* ]]
}

@test "init: finds the master key and writes a private config" {
    run gh-release-key init --yes
    [ "$status" -eq 0 ]
    grep -qx "master = $MASTER" "$XDG_CONFIG_HOME/gh-release-key/config"
    [ "$(stat -c %a "$XDG_CONFIG_HOME/gh-release-key/config")" = 600 ]
}

@test "the master key: several candidates need --master, and a stub can't make subkeys" {
    "$REAL_GPG" --batch --passphrase '' --quick-gen-key 'Other <other@example.com>' ed25519 cert 1y 2>/dev/null
    run gh-release-key new tester/proj --yes
    [[ "$output" == *"several of your keys can certify"* ]]
    [[ "$output" == *"$MASTER  Test Master <master@example.com>"* ]] # it lists them
    [[ "$output" == *"Other <other@example.com>"* ]]
    # With the secret gone (a stub, as with an offline master key)
    keygrip=$("$REAL_GPG" --batch --with-colons --with-keygrip --list-keys "$MASTER" | awk -F: '/^grp/ { print $10; exit }')
    gpg-connect-agent "DELETE_KEY --force $keygrip" /bye >/dev/null
    run gh-release-key new tester/proj --yes --master "$MASTER"
    [[ "$output" == *"secret isn't on this machine"* ]]
}

# --- new ------------------------------------------------------------------------

@test "new: a sign-only subkey, bound to the repository, that CI can use, and no copy here" {
    requires_binding
    run --separate-stderr gh-release-key new tester/proj --yes --expire 6m
    [ "$status" -eq 0 ]
    [ "$(subkey_count)" -eq 1 ]
    fpr=$(newest_subkey)
    [[ "$(subkeys)" == "$fpr u s" ]]
    [ "$(notation_of "$fpr")" = "signs-for@joshua-hvmn.github.io=https://github.com/tester/proj" ]
    # expires in about six months
    exp=$("$REAL_GPG" --batch --with-colons --list-keys "$MASTER" | awk -F: '$1 == "sub" { print $7 }')
    days=$(((exp - $(date +%s)) / 86400))
    [ "$days" -ge 178 ] && [ "$days" -le 181 ]

    # What GitHub holds signs as that subkey of the master key
    [ "$(variable tester/proj GPG_FINGERPRINT)" = "$fpr" ]
    run ci_sign tester/proj
    [ "$status" -eq 0 ]
    [[ "$output" == "[GNUPG:] VALIDSIG $fpr "*" $MASTER" ]]
    # ...and holds nothing of the master key's secret
    h=$(mktemp -d "$TESTROOT/s.XXXXXX")
    GNUPGHOME=$h "$REAL_GPG" --batch --import "$(env_dir tester/proj)/secrets/GPG_PRIVATE_KEY" 2>/dev/null
    [ "$(GNUPGHOME=$h "$REAL_GPG" --batch --with-colons --list-secret-keys | awk -F: '$1 == "sec" { print $15 }')" = '#' ]
    # The passphrase is random, and the key doesn't open without it
    [[ "$(secret tester/proj GPG_PASSPHRASE)" =~ ^[A-Za-z0-9+/]{40}$ ]]

    # This machine has no copy, and gpg-agent no longer holds its passphrase
    run ! has_local_secret "$fpr"
    run gpg-connect-agent 'KEYINFO --list' /bye
    [[ "$output" != *" 1 P "* ]]
    # The keyserver has it
    GNUPGHOME=$MOCK_KS "$REAL_GPG" --batch --with-colons --list-keys "$MASTER" | grep -q "fpr:::::::::$fpr:"
    # No scratch space left behind
    [ -z "$(ls -A "$XDG_RUNTIME_DIR")" ]
}

@test "new: secrets never travel in arguments or land in a file outside GitHub's store" {
    requires_binding
    gh-release-key new tester/proj --yes
    pass=$(secret tester/proj GPG_PASSPHRASE)
    key_line=$(sed -n 3p "$(env_dir tester/proj)/secrets/GPG_PRIVATE_KEY")
    assert_not_log "SECRET-IN-ARGV"
    assert_not_log "$pass"
    assert_not_log "$key_line"
    run grep -rlF --exclude-dir=gh -- "$pass" "$TESTROOT" "$TESTBIN"
    [ "$status" -eq 1 ]
}

@test "new: xtrace is turned off, so even bash -x prints no secret" {
    requires_binding
    run --separate-stderr bash -x "$REPO_ROOT/gh-release-key" new tester/proj --yes
    [ "$status" -eq 0 ]
    [[ "$stderr" == *"turned off xtrace"* ]]
    pass=$(secret tester/proj GPG_PASSPHRASE)
    [[ "$stderr" != *"$pass"* ]]
}

@test "new: the environment gets a reviewer, no admin bypass, and only tags deploy" {
    requires_binding
    gh-release-key new tester/proj --yes --tag-pattern 'v[0-9]*'
    e=$(env_dir tester/proj)
    [ "$(jq -c '.protection_rules[0].reviewers' "$e/env.json")" = '[{"type":"User","reviewer":{"id":1001,"login":"tester"}}]' ]
    [ "$(jq .can_admins_bypass "$e/env.json")" = false ]
    [ "$(jq -c .deployment_branch_policy "$e/env.json")" = '{"protected_branches":false,"custom_branch_policies":true}' ]
    [ "$(jq -c .branch_policies "$e/policies.json")" = '[{"name":"v[0-9]*","type":"tag"}]' ]
}

@test "new: keeps an environment's existing reviewers and wait timer" {
    requires_binding
    e=$(env_dir tester/proj)
    mkdir -p "$e"
    echo '{"name":"release","can_admins_bypass":true,"protection_rules":[{"type":"wait_timer","wait_timer":30},{"type":"required_reviewers","prevent_self_review":true,"reviewers":[{"type":"Team","reviewer":{"id":77,"slug":"maintainers"}}]}],"deployment_branch_policy":null}' >"$e/env.json"
    gh-release-key new tester/proj --yes
    reviewers='.protection_rules[] | select(.type == "required_reviewers")'
    [ "$(jq -c "[$reviewers | .reviewers[] | {type, id: .reviewer.id}]" "$e/env.json")" = '[{"type":"Team","id":77}]' ]
    [ "$(jq "$reviewers | .prevent_self_review" "$e/env.json")" = true ]
    [ "$(jq '.protection_rules[] | select(.type == "wait_timer") | .wait_timer' "$e/env.json")" = 30 ]
}

@test "new: refuses a repository that already has a key, or GPG secrets outside the environment" {
    requires_binding
    gh-release-key new tester/proj --yes
    run gh-release-key new tester/proj --yes
    [ "$status" -eq 1 ]
    [[ "$output" == *"use 'gh-release-key rotate tester/proj'"* ]]
    [ "$(subkey_count)" -eq 1 ]

    gh_repo tester/other
    mkdir -p "$(gh_dir tester/other)/secrets"
    echo leaked >"$(gh_dir tester/other)/secrets/GPG_PRIVATE_KEY"
    run gh-release-key new tester/other --yes
    [ "$status" -eq 1 ]
    [[ "$output" == *"GPG secrets outside the environment"* ]]
    [ "$(subkey_count)" -eq 1 ]
}

@test "new: refuses without admin access, an unknown repository, or no gh login" {
    gh_repo tester/theirs noadmin
    run gh-release-key new tester/theirs --yes
    [[ "$output" == *"need admin access"* ]]
    run gh-release-key new tester/nope --yes
    [[ "$output" == *"no repository tester/nope"* ]]
    touch "$MOCK_GH/fail/auth"
    run gh-release-key new tester/proj --yes
    [[ "$output" == *"gh isn't logged in"* ]]
    [ "$(subkey_count)" -eq 0 ]
}

@test "new: asks first, and without a terminal (or a yes) changes nothing" {
    requires_binding
    run setsid -w gh-release-key new tester/proj </dev/null
    [ "$status" -eq 1 ]
    [[ "$output" == *"nothing was changed"* ]]
    [ "$(subkey_count)" -eq 0 ]
    [ ! -e "$(env_dir tester/proj)/secrets" ]
}

@test "new: GitHub refusing a secret undoes everything; nothing is published" {
    requires_binding
    touch "$MOCK_GH/fail/secret-set"
    run gh-release-key new tester/proj --yes
    [ "$status" -eq 1 ]
    [[ "$output" == *"undone: nothing was published"* ]]
    [ "$(subkey_count)" -eq 0 ]
    [ -z "$(ls -A "$(env_dir tester/proj)/secrets" 2>/dev/null)" ]
    [ ! -e "$(env_dir tester/proj)/vars/GPG_FINGERPRINT" ]
    run gpg-connect-agent 'KEYINFO --list' /bye
    [ "$(grep -c '^S KEYINFO' <<<"$output")" -eq 1 ] # only the master key
    run env GNUPGHOME="$MOCK_KS" "$REAL_GPG" --batch --list-keys "$MASTER"
    [ "$status" -ne 0 ]
}

@test "new: the keyserver refusing undoes everything, including GitHub's secrets" {
    requires_binding
    touch "$MOCK_KS/fail"
    run gh-release-key new tester/proj --yes
    [ "$status" -eq 1 ]
    [[ "$output" == *"couldn't publish"* ]]
    [[ "$output" == *"undone"* ]]
    [ "$(subkey_count)" -eq 0 ]
    [ -z "$(ls -A "$(env_dir tester/proj)/secrets")" ]
    [ ! -e "$(env_dir tester/proj)/vars/GPG_FINGERPRINT" ]
}

@test "new: one run at a time, per keyring" {
    flock "$GNUPGHOME/gh-release-key.lock" sleep 30 &
    holder=$!
    sleep 0.5
    run gh-release-key new tester/proj --yes
    kill "$holder" 2>/dev/null || true
    [ "$status" -eq 1 ]
    [[ "$output" == *"another gh-release-key is changing keys"* ]]
    [ "$(subkey_count)" -eq 0 ]
}

@test "reading waits for a run that's changing keys, rather than reading halfway through" {
    requires_binding
    gh-release-key new tester/proj --yes
    flock "$GNUPGHOME/gh-release-key.lock" sleep 3 &
    sleep 0.5
    start=$(date +%s)
    run gh-release-key list
    [ "$status" -eq 0 ]
    [ $(($(date +%s) - start)) -ge 2 ]
    [[ "$output" == *tester/proj* ]]
}

@test "new --dry-run: every check, the plan, and nothing else" {
    requires_binding
    run gh-release-key new tester/proj --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"New subkey"* ]]
    [[ "$output" == *"Dry run: nothing was changed."* ]]
    [ "$(subkey_count)" -eq 0 ]
    [ ! -e "$(env_dir tester/proj)" ]
    assert_not_log "--send-keys"
    # ...and it still refuses what new would refuse
    gh_repo tester/theirs noadmin
    run gh-release-key new tester/theirs --dry-run
    [ "$status" -eq 1 ]
}

@test "the plan says when the master key would expire before the subkey" {
    requires_binding
    run gh-release-key new tester/proj --dry-run --expire 3y # the master key has 2 years
    [ "$status" -eq 0 ]
    [[ "$output" == *"your master key expires first"*"gpg --quick-set-expire $MASTER 2y"* ]]
    run gh-release-key new tester/proj --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" != *"expires first"* ]]
}

@test "new: refuses a gpg-agent that won't use its cache for signing" {
    echo ignore-cache-for-signing >"$GNUPGHOME/gpg-agent.conf"
    gpgconf --kill gpg-agent
    run gh-release-key new tester/proj --yes
    [ "$status" -eq 1 ]
    [[ "$output" == *"ignore-cache-for-signing"* ]]
    [ "$(subkey_count)" -eq 0 ]
}

@test "on GnuPG 2.3.0 to 2.3.4, new and rotate refuse before changing anything, and say why" {
    # A repository with a key made by hand, for rotate
    "$REAL_GPG" --batch --passphrase '' --quick-add-key "$MASTER" ed25519 sign 1y 2>/dev/null
    e=$(env_dir tester/proj)
    mkdir -p "$e/vars" "$e/secrets"
    echo '{"name":"release","can_admins_bypass":false,"protection_rules":[],"deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}}' >"$e/env.json"
    newest_subkey >"$e/vars/GPG_FINGERPRINT"
    before=$(subkey_count)
    for cmd in "new tester/other" "rotate tester/proj"; do
        gh_repo tester/other
        # shellcheck disable=SC2086 # the command and its argument
        MOCK_GPG_VERSION=2.3.3 run gh-release-key $cmd --yes
        [ "$status" -eq 1 ]
        [[ "$output" == *"GnuPG 2.3.3 asks for an existing key's keygrip on the terminal only"* ]]
        [[ "$output" != *"Master key"* ]] # before the plan
    done
    [ "$(subkey_count)" -eq "$before" ]
    assert_not_log "gh secret set"
    # 2.3.5 can, and so can 2.2
    MOCK_GPG_VERSION=2.3.5 run gh-release-key new tester/other --dry-run
    [[ "$output" == *"Dry run: nothing was changed."* ]]
    MOCK_GPG_VERSION=2.2.40 run gh-release-key new tester/other --dry-run
    [[ "$output" == *"Dry run: nothing was changed."* ]]
}

@test "new: no tmpfs to work in, no key" {
    requires_binding
    disk=$BATS_TEST_TMPDIR
    [[ "$(stat -f -c %T "$disk")" != tmpfs ]] || skip "no disk-backed directory here to try"
    GH_RELEASE_KEY_SCRATCH=$disk run gh-release-key new tester/proj --yes
    [ "$status" -eq 1 ]
    [[ "$output" == *"isn't on tmpfs"* ]]
    [ "$(subkey_count)" -eq 0 ]
}

# --- list, check, snippet -------------------------------------------------------

@test "list: subkeys and the repositories they sign for" {
    requires_binding
    gh-release-key new tester/proj --yes
    "$REAL_GPG" --batch --passphrase '' --quick-add-key "$MASTER" ed25519 sign 1y 2>/dev/null
    run gh-release-key list
    [ "$status" -eq 0 ]
    [[ "${lines[0]}" == SUBKEY* ]]
    [[ "${lines[1]}" =~ ^[0-9A-F]{40}\ +tester/proj\ +[0-9-]{10}\ +active\ +-$ ]]
    [[ "${lines[2]}" =~ ^[0-9A-F]{40}\ +-\ +[0-9-]{10}\ +active\ +secret$ ]] # made by hand, bound to nothing
}

@test "check: a fresh repository passes" {
    requires_binding
    gh-release-key new tester/proj --yes
    run gh-release-key check tester/proj
    [ "$status" -eq 0 ]
    [[ "$output" == *"0 failure(s), 0 warning(s)"* ]]
    # With no repository named, it checks every bound one
    run gh-release-key check
    [ "$status" -eq 0 ]
    [[ "$output" == *"tester/proj"* ]]
}

@test "check: a fingerprint written by hand, with spaces and in lower case, is the same key" {
    requires_binding
    gh-release-key new tester/proj --yes
    fpr=$(newest_subkey)
    e=$(env_dir tester/proj)
    printf '%s %s  %s\n' "${fpr:0:4}" "${fpr:4:16}" "${fpr:20}" | tr 'A-F' 'a-f' >"$e/vars/GPG_FINGERPRINT"
    run gh-release-key check tester/proj
    [ "$status" -eq 0 ]
    [[ "$output" == *"0 failure(s), 0 warning(s)"* ]]
}

@test "check: finds weakened protections, a wrong variable and leaked secrets" {
    requires_binding
    gh-release-key new tester/proj --yes
    e=$(env_dir tester/proj)
    jq '.can_admins_bypass = true | .protection_rules = []' "$e/env.json" >"$e/x" && mv "$e/x" "$e/env.json"
    jq '.branch_policies += [{"name": "main", "type": "branch"}]' "$e/policies.json" >"$e/x" && mv "$e/x" "$e/policies.json"
    echo 0123456789ABCDEF0123456789ABCDEF01234567 >"$e/vars/GPG_FINGERPRINT"
    mkdir -p "$(gh_dir tester/proj)/org-secrets"
    echo x >"$(gh_dir tester/proj)/org-secrets/GPG_PASSPHRASE"
    run gh-release-key check tester/proj
    [ "$status" -eq 1 ]
    # It ends on its count, not on the "unexpected failure" a crash prints
    [[ "$output" == *" failure(s), "*" warning(s)" ]]
    [[ "$output" == *"FAIL  no required reviewers"* ]]
    [[ "$output" == *"warn  admins can bypass"* ]]
    [[ "$output" == *"FAIL  branches can deploy to it: main"* ]]
    [[ "$output" == *"isn't a subkey of the master key"* ]]
    [[ "$output" == *"FAIL  GPG secrets outside the environment"*"GPG_PASSPHRASE (organization-secrets)"* ]]
}

@test "check: an expiry the keyserver doesn't have yet, and a key made outside gh-release-key" {
    requires_binding
    gh-release-key new tester/proj --yes
    fpr=$(newest_subkey)
    "$REAL_GPG" --batch --quick-set-expire "$MASTER" 2y "$fpr" 2>/dev/null # not published
    run gh-release-key check tester/proj
    [[ "$output" == *"warn  the keyserver has another expiry"* ]]

    # A repository whose environment names a hand-made subkey (as before gh-release-key)
    "$REAL_GPG" --batch --passphrase '' --quick-add-key "$MASTER" ed25519 sign 1y 2>/dev/null
    hand=$(newest_subkey)
    gh_repo tester/old
    e=$(env_dir tester/old)
    mkdir -p "$e/vars" "$e/secrets"
    echo '{"name":"release","can_admins_bypass":false,"protection_rules":[{"type":"required_reviewers","prevent_self_review":false,"reviewers":[{"type":"User","reviewer":{"id":1001,"login":"tester"}}]}],"deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}}' >"$e/env.json"
    echo '{"branch_policies":[{"name":"v*","type":"tag"}]}' >"$e/policies.json"
    echo "$hand" >"$e/vars/GPG_FINGERPRINT"
    touch "$e/secrets/GPG_PRIVATE_KEY" "$e/secrets/GPG_PASSPHRASE"
    run gh-release-key check tester/old
    [[ "$output" == *"its binding doesn't name the repository"* ]]
    [[ "$output" == *"a copy of its secret is on this machine"* ]]
    [[ "$output" == *"FAIL  the keyserver doesn't have it active"* ]]
}

@test "snippet: the README and PKGBUILD lines" {
    requires_binding
    gh-release-key new tester/proj --yes
    fpr=$(newest_subkey)
    run gh-release-key snippet tester/proj
    [ "$status" -eq 0 ]
    [[ "$output" == *"${MASTER:0:4} ${MASTER:4:4}"* ]]
    [[ "$output" == *"${fpr:0:4} ${fpr:4:4}"*"${fpr:20:4}"* ]]
    [[ "$output" == *"validpgpkeys=('$MASTER')"* ]]
    [[ "$output" == *"signs-for@joshua-hvmn.github.io=https://github.com/tester/proj"* ]]
    # The gpg command it gives readers does show the notation
    cmd=$(grep '^gpg --list-options' <<<"$output")
    read -ra words <<<"${cmd#gpg }"
    run "$REAL_GPG" --batch "${words[@]}"
    [[ "$output" == *"Signature notation: signs-for@joshua-hvmn.github.io=https://github.com/tester/proj"* ]]
}

# --- extend, rotate, revoke -----------------------------------------------------

@test "extend: a later expiry, published, and still bound to the repository" {
    requires_binding
    gh-release-key new tester/proj --yes --expire 30d
    fpr=$(newest_subkey)
    run gh-release-key extend tester/proj --yes --expire 2y
    [ "$status" -eq 0 ]
    exp=$("$REAL_GPG" --batch --with-colons --list-keys "$MASTER" | awk -F: '$1 == "sub" { print $7 }')
    [ $(((exp - $(date +%s)) / 86400)) -ge 729 ]
    ks=$(GNUPGHOME=$MOCK_KS "$REAL_GPG" --batch --with-colons --list-keys "$MASTER" | awk -F: '$1 == "sub" { print $7 }')
    [ "$ks" = "$exp" ]
    [ "$(notation_of "$fpr")" = "signs-for@joshua-hvmn.github.io=https://github.com/tester/proj" ]
    # CI, which merges the published key (and so its new binding) into the
    # secret's, still signs
    run ci_sign tester/proj
    [[ "$output" == "[GNUPG:] VALIDSIG $fpr "* ]]
    run gh-release-key check tester/proj
    [ "$status" -eq 0 ]
}

@test "rotate: a new key in GitHub; the old one left to expire, or revoked" {
    requires_binding
    gh-release-key new tester/proj --yes
    old=$(newest_subkey)
    run gh-release-key rotate tester/proj --yes
    [ "$status" -eq 0 ]
    new=$(newest_subkey)
    [ "$new" != "$old" ]
    [ "$(variable tester/proj GPG_FINGERPRINT)" = "$new" ]
    run ci_sign tester/proj
    [[ "$output" == "[GNUPG:] VALIDSIG $new "* ]]
    [[ "$(subkeys)" == *"$old u s"* ]] # still valid, nowhere in CI
    run ! has_local_secret "$new"

    run gh-release-key rotate tester/proj --yes --revoke-old
    [ "$status" -eq 0 ]
    [[ "$(subkeys)" == *"$new r s"* ]]
    # It says the old key is revoked, and ends with what to do next
    [[ "$output" == *"Revoked ${new:0:4} ${new:4:4}"*"as superseded."*"Next: "*"wait about half an hour"* ]]
    [[ "$output" != *"doesn't show the revocation"* ]]
    GNUPGHOME=$MOCK_KS "$REAL_GPG" --batch --with-colons --list-keys "$MASTER" | grep -q "^sub:r:"
    run gh-release-key check tester/proj
    [ "$status" -eq 0 ]
}

@test "rotate: a repository set up by hand gets a bound key" {
    requires_binding
    "$REAL_GPG" --batch --passphrase '' --quick-add-key "$MASTER" ed25519 sign 1y 2>/dev/null
    hand=$(newest_subkey)
    gh-release-key new tester/proj --yes # makes the environment
    e=$(env_dir tester/proj)
    echo "$hand" >"$e/vars/GPG_FINGERPRINT"
    has_local_secret "$hand"
    run gh-release-key rotate tester/proj --yes
    [ "$status" -eq 0 ]
    [[ "$output" == *"Old subkey   ${hand:0:4} ${hand:4:4}"* ]]
    [[ "$output" == *"its secret on this machine is deleted"* ]]
    run ! has_local_secret "$hand"
    [ "$(notation_of "$(variable tester/proj GPG_FINGERPRINT)")" = "signs-for@joshua-hvmn.github.io=https://github.com/tester/proj" ]
}

@test "rotate: GitHub refusing the new secrets, after publishing, says what that leaves" {
    requires_binding
    gh-release-key new tester/proj --yes
    old=$(newest_subkey)
    touch "$MOCK_GH/fail/secret-set"
    run gh-release-key rotate tester/proj --yes
    [ "$status" -eq 1 ]
    new=$(newest_subkey)
    [ "$new" != "$old" ]
    [[ "$output" == *"GitHub refused the new secrets"* ]]
    [[ "$output" == *"may now be part old, part new"*"Run 'gh-release-key rotate tester/proj' again"* ]]
    # Published, so not undone; but no copy of it here
    GNUPGHOME=$MOCK_KS "$REAL_GPG" --batch --with-colons --list-keys "$MASTER" | grep -q ":$new:"
    run ! has_local_secret "$new"
    [ "$(variable tester/proj GPG_FINGERPRINT)" = "$old" ]
    # and running it again, as told, finishes the job
    rm "$MOCK_GH/fail/secret-set"
    run gh-release-key rotate tester/proj --yes
    [ "$status" -eq 0 ]
    run ci_sign tester/proj
    [[ "$output" == "[GNUPG:] VALIDSIG $(newest_subkey) "* ]]
}

@test "an environment whose variable names the master key: check says so, rotate says what to do" {
    requires_binding
    gh-release-key new tester/proj --yes
    echo "$MASTER" >"$(env_dir tester/proj)/vars/GPG_FINGERPRINT"
    run gh-release-key check tester/proj
    [ "$status" -eq 1 ]
    [[ "$output" == *"FAIL  GPG_FINGERPRINT is the master key's fingerprint"* ]]
    run gh-release-key rotate tester/proj --yes
    [ "$status" -eq 1 ]
    [[ "$output" == *"is your master key's fingerprint"*"gh variable set GPG_FINGERPRINT --env release --repo tester/proj"* ]]
    [ "$(subkey_count)" -eq 1 ]
}

@test "repository secrets that can't be listed aren't taken for none" {
    requires_binding
    gh-release-key new tester/proj --yes
    touch "$MOCK_GH/fail/repo-secrets"
    run gh-release-key check tester/proj
    [ "$status" -eq 1 ]
    [[ "$output" == *"FAIL  couldn't list the repository's secrets"* ]]
    run gh-release-key rotate tester/proj --yes
    [ "$status" -eq 1 ]
    [[ "$output" == *"couldn't list tester/proj's repository secrets"* ]]
    gh_repo tester/two
    run gh-release-key new tester/two --yes
    [ "$status" -eq 1 ]
    [[ "$output" == *"couldn't list tester/two's repository secrets"* ]]
    [ "$(subkey_count)" -eq 1 ]
}

@test "revoke --remove-secrets leaves an environment alone that signs with another key" {
    requires_binding
    gh-release-key new tester/proj --yes
    old=$(newest_subkey)
    gh-release-key rotate tester/proj --yes
    new=$(newest_subkey)
    run gh-release-key revoke tester/proj --yes --key "$old" --reason superseded --remove-secrets
    [ "$status" -eq 1 ]
    [[ "$output" == *"signs with $new, not $old"* ]]
    [[ "$(subkeys)" == *"$old u s"* ]] # not revoked either
    run gh-release-key revoke tester/proj --yes --key "$old" --reason superseded
    [ "$status" -eq 0 ]
    [[ "$(subkeys)" == *"$old r s"* ]]
    [ "$(variable tester/proj GPG_FINGERPRINT)" = "$new" ]
    [ -s "$(env_dir tester/proj)/secrets/GPG_PRIVATE_KEY" ]
    # and a revoked key can't be extended
    run gh-release-key revoke tester/proj --yes --reason retired
    run gh-release-key extend tester/proj --yes
    [ "$status" -eq 1 ]
    [[ "$output" == *"is revoked"* ]]
}

@test "revoke: needs a reason, then revokes, publishes, and can remove the secrets" {
    requires_binding
    gh-release-key new tester/proj --yes
    fpr=$(newest_subkey)
    run gh-release-key revoke tester/proj --yes
    [[ "$output" == *"say why with --reason"* ]]
    run gh-release-key revoke tester/proj --yes --reason compromised --remove-secrets
    [ "$status" -eq 0 ]
    [[ "$(subkeys)" == "$fpr r s" ]]
    GNUPGHOME=$MOCK_KS "$REAL_GPG" --batch --with-colons --list-keys "$MASTER" | grep -q "^sub:r:"
    [ -z "$(ls -A "$(env_dir tester/proj)/secrets")" ]
    [ ! -e "$(env_dir tester/proj)/vars/GPG_FINGERPRINT" ]
    # The reason is in the published revocation
    GNUPGHOME=$MOCK_KS "$REAL_GPG" --batch --export "$MASTER" | "$REAL_GPG" --list-packets 2>/dev/null | grep -q 'revocation reason 0x02'
}

# --- verify ---------------------------------------------------------------------

@test "verify: a release signed by the repository's subkey passes; another repository's doesn't" {
    requires_binding
    gh-release-key new tester/proj --yes
    gh_repo tester/other
    gh-release-key new tester/other --yes
    h=$(mktemp -d "$TESTROOT/s.XXXXXX")
    echo release >"$TESTROOT/proj-v1.tar.gz"
    # Sign as CI would, with tester/other's secrets
    GNUPGHOME=$MOCK_KS "$REAL_GPG" --batch --export "$MASTER" | GNUPGHOME=$h "$REAL_GPG" --batch --import 2>/dev/null
    e=$(env_dir tester/proj)
    GNUPGHOME=$h "$REAL_GPG" --batch --import "$e/secrets/GPG_PRIVATE_KEY" 2>/dev/null
    GNUPGHOME=$h "$REAL_GPG" --batch --pinentry-mode loopback --passphrase-file "$e/secrets/GPG_PASSPHRASE" \
        --local-user "$(cat "$e/vars/GPG_FINGERPRINT")!" --armor --detach-sign --output "$TESTROOT/proj-v1.tar.gz.asc" "$TESTROOT/proj-v1.tar.gz"

    run gh-release-key verify tester/proj "$TESTROOT/proj-v1.tar.gz" --master "$MASTER"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Good signature"*"the subkey for tester/proj"* ]]
    run gh-release-key verify tester/other "$TESTROOT/proj-v1.tar.gz" --master "$MASTER"
    [ "$status" -eq 1 ]
    [[ "$output" == *"BAD: signed by a subkey for tester/proj, not tester/other"* ]]
    echo tampered >>"$TESTROOT/proj-v1.tar.gz"
    run gh-release-key verify tester/proj "$TESTROOT/proj-v1.tar.gz" --master "$MASTER"
    [ "$status" -eq 1 ]
    [[ "$output" == *"BAD: the signature doesn't verify"* ]]
}

@test "verify: a subkey the keyserver's copy doesn't have yet is 'not verified', not BAD" {
    gpg --batch --keyserver hkps://x --send-keys "$MASTER" # the mock keyserver, before the subkey
    "$REAL_GPG" --batch --passphrase '' --quick-add-key "$MASTER" ed25519 sign 1y 2>/dev/null
    sub=$(newest_subkey)
    echo release >"$TESTROOT/f"
    "$REAL_GPG" --batch --local-user "$sub!" --detach-sign --output "$TESTROOT/f.sig" "$TESTROOT/f"
    run gh-release-key verify tester/proj "$TESTROOT/f" --master "$MASTER"
    [ "$status" -eq 1 ]
    [[ "$output" == *"NOT VERIFIED: it's signed by key ${sub:24:16}, which isn't in hkps://keyserver.invalid's copy"* ]]
    [[ "$output" == *"may not have caught up"* ]]
    [[ "$output" != *"Good signature"* && "$output" != *"BAD:"* ]]
}

@test "verify: a signature by an unbound subkey, or another master key, fails" {
    "$REAL_GPG" --batch --passphrase '' --quick-add-key "$MASTER" ed25519 sign 1y 2>/dev/null
    hand=$(newest_subkey)
    gpg --batch --keyserver hkps://x --send-keys "$MASTER" # the mock keyserver
    echo release >"$TESTROOT/f"
    "$REAL_GPG" --batch --local-user "$hand!" --detach-sign --output "$TESTROOT/f.sig" "$TESTROOT/f"
    run gh-release-key verify tester/proj "$TESTROOT/f" --master "$MASTER"
    [ "$status" -eq 1 ]
    [[ "$output" == *"not tester/proj"* ]]
    other=0123456789ABCDEF0123456789ABCDEF01234567
    run gh-release-key verify tester/proj "$TESTROOT/f" --master "$other"
    [ "$status" -eq 1 ]
}

# --- a master key with a passphrase -------------------------------------------

@test "a protected master key: its passphrase goes only to the pinentry, never to gh-release-key" {
    requires_binding
    # Replace the master key with one that has a passphrase, unlocked by a
    # pinentry (test/mocks/pinentry) that logs what gpg-agent asks it
    pass='correct horse battery staple'
    printf '%s' "$pass" >"$TESTBIN/pinentry.pass"
    gpgconf --kill gpg-agent
    rm -rf "$GNUPGHOME"
    mkdir -m 700 "$GNUPGHOME"
    echo "pinentry-program $TESTBIN/pinentry" >"$GNUPGHOME/gpg-agent.conf"
    "$REAL_GPG" --batch --pinentry-mode loopback --passphrase "$pass" \
        --quick-gen-key 'Test Master <master@example.com>' ed25519 cert 2y 2>/dev/null
    MASTER=$("$REAL_GPG" --batch --with-colons --list-keys | awk -F: '/^fpr/ { print $10; exit }')
    gpgconf --kill gpg-agent # forget the passphrase
    # Even a gpg.conf that says loopback doesn't put it on gh-release-key's channel
    echo 'pinentry-mode loopback' >"$GNUPGHOME/gpg.conf"

    run --separate-stderr timeout 120 gh-release-key new tester/proj --yes
    [ "$status" -eq 0 ]
    run ci_sign tester/proj
    [ "$status" -eq 0 ]
    # The pinentry was asked, and only about the master key
    [ -s "$TESTBIN/pinentry.log" ]
    run ! grep -v "ID ${MASTER:24:16}," "$TESTBIN/pinentry.log"
    # The master passphrase never reached a command line, GitHub, or a file
    assert_not_log "$pass"
    run grep -rlF --exclude=pinentry.pass --exclude-dir=gnupg -- "$pass" "$TESTROOT" "$TESTBIN"
    [ "$status" -eq 1 ]
}

# --- the release workflow -------------------------------------------------------

## The run: script of a step of examples/release.yml
workflow_step() {
    awk -v step="      - name: $1" '
        $0 == step { found = 1; next }
        found && /^        run: \|$/ { run = 1; next }
        run && /^      - / { exit }
        run { sub(/^          /, ""); print }' "$REPO_ROOT/examples/release.yml"
}

@test "the example workflow's Sign step signs with what new uploaded, and checks it" {
    requires_binding
    gh-release-key new tester/proj --yes
    e=$(env_dir tester/proj)
    workflow_step Sign >"$TESTROOT/sign.sh"
    [ -s "$TESTROOT/sign.sh" ]
    w=$(mktemp -d "$TESTROOT/s.XXXXXX")
    echo release >"$w/proj-v1.0.0.tar.gz"
    cd "$w"
    run env TARBALL=proj-v1.0.0.tar.gz KEYSERVER=hkps://keyserver.invalid \
        GPG_PRIVATE_KEY="$(cat "$e/secrets/GPG_PRIVATE_KEY")" GPG_PASSPHRASE="$(cat "$e/secrets/GPG_PASSPHRASE")" \
        GPG_FINGERPRINT="$(cat "$e/vars/GPG_FINGERPRINT")" bash -e "$TESTROOT/sign.sh"
    [ "$status" -eq 0 ]
    fpr=$(cat "$e/vars/GPG_FINGERPRINT")
    [[ "$output" == *"Signed proj-v1.0.0.tar.gz with $fpr"* ]]
    [[ "$output" != *"::error::"* ]]
    run gh-release-key verify tester/proj "$w/proj-v1.0.0.tar.gz" --master "$MASTER"
    [ "$status" -eq 0 ]

    # A variable naming some other key fails the step, before anything is published
    rm -f "$w/proj-v1.0.0.tar.gz.sig"
    run env TARBALL=proj-v1.0.0.tar.gz KEYSERVER=hkps://keyserver.invalid \
        GPG_PRIVATE_KEY="$(cat "$e/secrets/GPG_PRIVATE_KEY")" GPG_PASSPHRASE="$(cat "$e/secrets/GPG_PASSPHRASE")" \
        GPG_FINGERPRINT=0123456789ABCDEF0123456789ABCDEF01234567 bash -e "$TESTROOT/sign.sh"
    [ "$status" -ne 0 ]
    [[ "$output" == *"::error::"* ]]
    [ ! -e "$w/proj-v1.0.0.tar.gz.sig" ]
}
