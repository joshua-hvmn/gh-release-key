bats_require_minimum_version 1.5.0

REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"

# Data under one directory on tmpfs (gh-release-key insists on one): your
# keyring, the keyserver's, the GitHub mock's state. Short paths, because
# gpg-agent's sockets live there. The mocks, which must run, go in bats' own
# directory instead: /dev/shm is mounted noexec in containers.
setup_env() {
    TESTROOT=$(mktemp -d "${TEST_TMPFS:-/dev/shm}/cst.XXXXXX")
    TESTBIN=$BATS_TEST_TMPDIR/bin
    export GNUPGHOME=$TESTROOT/gnupg MOCK_KS=$TESTROOT/ks MOCK_GH=$TESTROOT/gh MOCK_LOG=$TESTROOT/log
    export XDG_RUNTIME_DIR=$TESTROOT/run XDG_CONFIG_HOME=$TESTROOT/config HOME=$TESTROOT/home
    mkdir -p "$GNUPGHOME" "$MOCK_KS" "$MOCK_GH/fail" "$XDG_RUNTIME_DIR" "$XDG_CONFIG_HOME" "$HOME" "$TESTBIN"
    chmod 700 "$GNUPGHOME" "$MOCK_KS" "$XDG_RUNTIME_DIR"
    : >"$MOCK_LOG"
    unset GPG_TTY NO_COLOR GH_RELEASE_KEY_SCRATCH GH_HOST

    REAL_GPG=$(command -v gpg)
    export REAL_GPG
    cp "$BATS_TEST_DIRNAME"/mocks/* "$TESTBIN/"
    export PATH="$TESTBIN:$REPO_ROOT:$PATH"
    export TESTBIN
    mocks_in_charge

    # A keyserver that can't exist (.invalid never resolves), in case anything
    # ever got past the mock
    mkdir -p "$XDG_CONFIG_HOME/gh-release-key"
    echo 'keyserver = hkps://keyserver.invalid' >"$XDG_CONFIG_HOME/gh-release-key/config"

    # Your master key: certify-only, with no passphrase, so nothing waits on a pinentry
    "$REAL_GPG" --batch --passphrase '' --quick-gen-key 'Test Master <master@example.com>' ed25519 cert 2y 2>/dev/null
    MASTER=$("$REAL_GPG" --batch --with-colons --list-keys | awk -F: '/^fpr/ { print $10; exit }')
    export MASTER

    echo '{"id": 1001, "login": "tester"}' >"$MOCK_GH/user.json"
    gh_repo tester/proj
}

## The tests talk to mocks, never to GitHub or a keyserver: refuse to run
## unless gh and gpg are the mocks, and the mocks actually run
mocks_in_charge() {
    local t
    for t in gh gpg; do
        if [[ "$(type -P "$t")" != "$TESTBIN/$t" ]]; then
            echo "setup: '$t' resolves to $(type -P "$t"), not the mock in $TESTBIN" >&3
            return 1
        fi
    done
    if ! "$TESTBIN/gh" auth status >/dev/null 2>&1 || ! "$TESTBIN/gpg" --version >/dev/null 2>&1; then
        echo "setup: the mocks in $TESTBIN can't run (is $TESTBIN mounted noexec? set TMPDIR elsewhere)" >&3
        return 1
    fi
    grep -qx 'gpg --version' "$MOCK_LOG" || {
        echo "setup: gpg --version didn't go through the mock" >&3
        return 1
    }
    : >"$MOCK_LOG"
}

teardown_env() {
    local d rc=0
    # Every test also checks that each gh call was for github.com
    if grep -q 'WRONG HOST' "$MOCK_LOG" 2>/dev/null; then
        grep 'WRONG HOST' "$MOCK_LOG" >&3
        rc=1
    fi
    for d in "$GNUPGHOME" "$MOCK_KS" "$TESTROOT"/s.* "$XDG_RUNTIME_DIR"/gh-release-key.*; do
        [[ -d $d ]] && GNUPGHOME=$d gpgconf --kill all >/dev/null 2>&1
    done
    cd / # a test may have left bats in a directory that's about to go
    rm -rf "$TESTROOT"
    return "$rc"
}

## A GitHub repository you can see (admin unless told "noadmin")
gh_repo() {
    local d="$MOCK_GH/repos/${1,,}" admin=true
    [[ ${2:-} == noadmin ]] && admin=false
    mkdir -p "$d"
    printf '{"full_name": "%s", "permissions": {"admin": %s}}\n' "$1" "$admin" >"$d/repo.json"
}
gh_dir() { printf '%s/repos/%s' "$MOCK_GH" "${1,,}"; }
env_dir() { printf '%s/env/%s' "$(gh_dir "$1")" "${2:-release}"; }

## Skip a test that needs new or rotate to bind a key: GnuPG 2.3.0 to 2.3.4
## can't (they read an existing key's keygrip from the terminal only), and
## gh-release-key refuses there (tested on every version with a faked one)
requires_binding() {
    local v
    v=$("$REAL_GPG" --version | awk 'NR == 1 { print $NF }')
    if [[ $v =~ ^2\.3\.[0-4]$ ]]; then
        skip "GnuPG $v can't bind an existing key from a script"
    fi
}

## The master key's subkeys: "fpr validity caps notation" lines
subkeys() {
    "$REAL_GPG" --batch --with-colons --fixed-list-mode --list-options show-notations --list-sigs "$MASTER" |
        awk -F: '$1 == "sub" { v = $2; c = $12 } $1 == "fpr" && v != "" { print $10, v, c; v = "" }'
}
subkey_count() { "$REAL_GPG" --batch --with-colons --list-keys "$MASTER" | grep -c '^sub' || true; }
newest_subkey() { "$REAL_GPG" --batch --with-colons --list-keys "$MASTER" | awk -F: '/^fpr/ { f = $10 } END { print f }'; }

## The notation a subkey's binding names (from the human-readable listing)
notation_of() {
    "$REAL_GPG" --batch --with-subkey-fingerprints --list-options show-notations --list-sigs "$MASTER" |
        awk -v f="$1" '$1 == f { on = 1; next } on && /Signature notation:/ { print $3; exit } /^sub/ { on = 0 }'
}

## Does the secret of <fpr> live in your keyring?
has_local_secret() {
    "$REAL_GPG" --batch --with-colons --with-subkey-fingerprints --list-secret-keys "$MASTER" |
        awk -F: -v f="$1" '$1 == "ssb" { s = $15 } $1 == "fpr" && $10 == f && s != "#" { ok = 1 } END { exit !ok }'
}

## Sign with what GitHub holds for <repo>, the way the release workflow does:
## a fresh keyring, the published master key, the secret, its passphrase. Prints
## the VALIDSIG line.
ci_sign() {
    local e h
    e=$(env_dir "$1")
    h=$(mktemp -d "$TESTROOT/s.XXXXXX")
    chmod 700 "$h"
    GNUPGHOME=$MOCK_KS "$REAL_GPG" --batch --export "$MASTER" | GNUPGHOME=$h "$REAL_GPG" --batch --import 2>/dev/null
    GNUPGHOME=$h "$REAL_GPG" --batch --import "$e/secrets/GPG_PRIVATE_KEY" 2>/dev/null
    echo payload >"$h/msg"
    GNUPGHOME=$h "$REAL_GPG" --batch --pinentry-mode loopback --passphrase-file "$e/secrets/GPG_PASSPHRASE" \
        --local-user "$(cat "$e/vars/GPG_FINGERPRINT")!" --detach-sign --output "$h/msg.sig" "$h/msg" 2>/dev/null || return 1
    GNUPGHOME=$h "$REAL_GPG" --batch --status-fd 1 --verify "$h/msg.sig" "$h/msg" 2>/dev/null | grep VALIDSIG
}

# Assert a substring appears (or doesn't) in the mock log
assert_log() {
    grep -qF -- "$1" "$MOCK_LOG" || {
        echo "expected in log: $1" >&3
        return 1
    }
}
assert_not_log() {
    ! grep -qF -- "$1" "$MOCK_LOG" || {
        echo "unexpected in log: $1" >&3
        return 1
    }
}
