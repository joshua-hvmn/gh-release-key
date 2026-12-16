# gh-release-key

Per-repository OpenPGP signing subkeys for GitHub Actions releases, made so that each key
exists in exactly one place: its repository's protected `release` environment.

```console
$ gh release-key new joshua-hvmn/bt-reaper
```

That one command makes a signing subkey under your master key, sets up the repository's
environment (secrets, a required reviewer, tags-only deployment), publishes your key, and
deletes the subkey from your machine. Your users keep verifying against one fingerprint, your
master key, and each subkey's signed binding says which repository it signs for.

## The model

- **One master key** certifies everything. It's the only fingerprint you publish and people
  trust. It never goes near CI.
- **One signing subkey per repository.** It lives only in that repository's `release`
  environment on GitHub, which waits for your approval before a job can read it. A leak means
  revoking one subkey, not your identity, and not your other projects.
- **The binding names the repository.** The master key's signature that binds a subkey carries
  a notation, `signs-for@joshua-hvmn.github.io=https://github.com/owner/repo`. It's signed and
  published with your key, so a release signed by another project's subkey can't pass for this
  one's, and gh-release-key needs no state file: the key itself records what each subkey is for.
  [docs/notation.md](docs/notation.md) specifies it, so other tools can check it too.
- **CI signs, after you approve.** The release workflow splits building (no secrets) from
  signing (the environment's job, which never runs the repository's code). See
  [The release workflow](#the-release-workflow).

## What `new` does, in order

1. **Checks before changing anything.** Your master key's secret is here (a smartcard is
   fine), `gh` is logged in with admin on the repository, the repository has no key yet, no
   `GPG_PRIVATE_KEY` or `GPG_PASSPHRASE` is readable outside the environment (a repository or organization secret
   would bypass the approval), and the environment doesn't let branches deploy.
2. **Shows the plan and asks** (`--yes` skips the question, not the plan; `--dry-run` stops
   there).
3. **Has gpg-agent generate the key, already protected** by a random passphrase
   (`gpg --gen-random`). The passphrase reaches the agent on a pipe, never as an argument, so
   it's never in `ps`, `/proc`, your shell history or a file. The new key is never unprotected,
   anywhere. The agent names the key it made (or, on GnuPG that doesn't, it's the one new key
   in the agent), and the subkey bound must have that keygrip.
4. **Binds it to your master key** as a sign-only subkey, with the repository in the binding
   signature. Your pinentry asks for the master key's passphrase (up to twice); gh-release-key never
   sees it. The result is checked, not assumed: sign-only, expiring, bound to that repository.
5. **Tests the export the way CI will use it,** in a throwaway keyring on tmpfs: it holds only
   that subkey's secret, it doesn't open without the passphrase, and with it it makes a
   signature that verifies as that subkey of your master key.
6. **Sets up the environment:** your existing reviewers (or you), admins can't bypass the
   review, only tags matching `v*` deploy. The key and passphrase go to `gh secret set` on its
   standard input; the subkey's fingerprint becomes the variable `GPG_FINGERPRINT`.
7. **Publishes your key** to the keyserver, then checks the published copy.
8. **Deletes the subkey's secret from your keyring.** GitHub's environment is the only copy.

If anything fails before publishing, it's all undone: the subkey leaves your keyring and
gpg-agent, and the secrets and variable leave GitHub. Publishing is the one step that can't be
undone (a published key can be revoked, never removed), so it comes last.

## Requirements

- Linux, with a tmpfs to work in (`$XDG_RUNTIME_DIR`, or `/dev/shm`). Keys are never tested on
  a disk; with no tmpfs, gh-release-key refuses.
- Bash 4.4 or later, GNU coreutils and awk, `flock` (util-linux)
- GnuPG 2.2 or later. GnuPG 2.3.0 to 2.3.4 (RHEL 9 has 2.3.3) read an existing key's keygrip
  from the terminal only, so `new` and `rotate` can't bind a key there and refuse to start; the
  other commands work
- [`gh`](https://cli.github.com), logged in (`gh auth login`) as an admin of the repository, on
  github.com (bindings name github.com, so GitHub Enterprise isn't supported)
- A master key that can certify. If you don't have one:
  `gpg --quick-gen-key 'Your Name <you@example.com>' ed25519 cert 2y`
- Required reviewers need a public repository, or a paid GitHub plan for private ones.

## Installation

As a [gh extension](https://cli.github.com/manual/gh_extension), pinned to a release:

```sh
gh extension install joshua-hvmn/gh-release-key --pin v0.1.0
gh release-key help
```

That clones the repository at the tag; it doesn't check a signature. For that, install from the
signed release tarball (replace `v0.1.0`):

```sh
VERSION=v0.1.0
base=https://github.com/joshua-hvmn/gh-release-key/releases/download/$VERSION
curl -LO "$base/gh-release-key-$VERSION.tar.gz" -LO "$base/gh-release-key-$VERSION.tar.gz.sig"
gpg --keyserver keyserver.ubuntu.com --recv-keys 4474376DA30B98D6FC34D217348CC5A7E89CC1CD
gpg --verify "gh-release-key-$VERSION.tar.gz.sig" "gh-release-key-$VERSION.tar.gz"
tar -xzf "gh-release-key-$VERSION.tar.gz" && cd "gh-release-key-$VERSION"
make test-unit                     # optional: needs bats and jq
sudo make install                  # or: make install prefix="$HOME/.local"
```

Installed that way it's `gh-release-key` on your PATH (gh doesn't run `gh-*` commands from
PATH as subcommands); everything here works the same with `gh-release-key` in place of
`gh release-key`. This project's releases are signed the way it signs yours (see
[Verifying a release](#verifying-a-release)).

## Usage

```sh
gh release-key new owner/repo           # a key and a protected environment for a repository
gh release-key snippet owner/repo       # the README and PKGBUILD lines for it
gh release-key check                    # audit every repository that has a key
```

Then cut a prerelease (`git tag v1.0.0-rc.1 && git push --tags`), approve the run, and look
for `Signed ... with <subkey>` in its log.

| Command                          | What it does                                                                                                                         |
| -------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------ |
| `new <owner/repo>`               | Everything in [What `new` does](#what-new-does-in-order)                                                                             |
| `rotate <owner/repo>`            | A new key in the environment; the old one is left to expire with no copy anywhere (`--revoke-old` revokes it instead)                |
| `extend <owner/repo>...`         | Pushes back expiries and publishes them. Needs only the master key: the subkeys' secrets aren't involved                             |
| `revoke <owner/repo> --reason r` | Revokes and publishes (`compromised`, `superseded` or `retired`). `--remove-secrets` also empties the environment                    |
| `check [owner/repo]...`          | Audits the key, the keyserver's copy and the environment's protections; exits 1 on any failure, so it can run on a schedule          |
| `list`                           | Your master key's signing subkeys, what each signs for, when it expires, and whether its secret is on this machine (it shouldn't be) |
| `snippet <owner/repo>`           | The fingerprints, formatted for a README, and the PKGBUILD lines                                                                     |
| `verify <owner/repo> <file>`     | For your users: checks a release's signature and that its subkey signs for that repository                                           |
| `init`                           | Writes a config file. Optional: the master key is detected when you have one                                                         |

Every command that changes something prints its plan and asks first; `--dry-run` runs every
check, prints the plan, and stops. Only one run changes keys at a time (per keyring), and the
commands that only read wait for it to finish. Options: `--expire`
(default `1y`, at most `3y`; a CI key always expires), `--env` (default `release`),
`--tag-pattern` (default `v*`), `--keyserver` (default `hkps://keyserver.ubuntu.com`),
`--master`. `gh release-key help` has them all.

### Configuration

None is needed if one of your secret keys can certify. Otherwise, or to change the defaults,
`gh release-key init --master <fpr>` writes `~/.config/gh-release-key/config`:

```ini
master = 4474376DA30B98D6FC34D217348CC5A7E89CC1CD
keyserver = hkps://keyserver.ubuntu.com
environment = release
expire = 1y
tag-pattern = v*
```

It's read as data, never run, and gh-release-key refuses it if anyone but you can write to it. A
value it doesn't accept is an error, not a default.

### A master key kept offline

Point `GNUPGHOME` at it for the commands that need it (`new`, `rotate`, `extend`, `revoke`):

```sh
GNUPGHOME=/run/media/you/keys/gnupg gh release-key extend owner/repo
```

`check`, `list`, `snippet` and `verify` need only the public key.

### A master key on a smartcard

Works as it is: the card signs, and your pinentry asks for its PIN. Before changing anything,
gh-release-key checks that the card holding the master key is inserted.

## The release workflow

[`examples/release.yml`](examples/release.yml) is a complete one; copy it and change the two
steps marked `CHANGE`. Whatever you use, the job that signs should:

- run in the environment (`environment: release`), so it waits for approval and is the only
  job that can read the secrets;
- never check out or run the repository's code, so nothing in a pull request can reach the
  key. It gets the build's output as an artifact and checks it against a hash the build job
  passed as a job output;
- fetch your master key from the keyserver and merge it in before signing, so an extended
  expiry (or a revocation) applies without touching the secrets;
- check that the signature verifies as `GPG_FINGERPRINT`, and that the published key verifies
  it too, so a wrong key in the secret or an unpublished subkey fails the release instead of
  reaching users.

## Keeping keys healthy

- **Expiry:** subkeys expire after `--expire` (one year by default). `gh release-key check` warns 60
  days ahead; `gh release-key extend owner/repo` fixes it, with no change to GitHub's secrets.
- **The master key** needs extending too, before it expires:
  `gpg --quick-set-expire <master> 2y && gpg --keyserver keyserver.ubuntu.com --send-keys <master>`.
  `check` warns 90 days ahead, and `new`, `rotate` and `extend` say when it would expire before
  the subkey.
- **A lost CI passphrase** doesn't matter: nobody needs to know it. `rotate` makes a new key.
- **A leak, or a repository you retire:** `gh release-key revoke owner/repo --reason compromised
--remove-secrets`. Pick the reason that's true; it's published, and it's how people judge the
  releases the key already signed. gpg still reports those as good signatures from a revoked
  key. Stricter tools (makepkg, Sequoia) reject them, so plan to re-sign or re-release AUR
  packages.
- **After any change** (`new`, `rotate`, `extend`, `revoke`), give the keyserver about half an
  hour. keyserver.ubuntu.com is several servers that catch up with one another: in the
  [trial run](docs/trial-run.md), fetches 4 to 8 minutes after a change still got the old copy,
  and 30 minutes after, the new one. Until then, a release can fail its check against the
  published key, CI can warn about an expiry you've already extended, and `verify` can miss a
  new subkey or a revocation.
- **Rotating without a leak** doesn't need a revocation: the old subkey's only copy was the
  secret `rotate` overwrote, so it's left to expire, and releases it signed keep verifying.

Run `gh release-key check` now and then, or on a schedule. It exits 1 if anything's wrong.

## Verifying a release

What your users do, with nothing but gpg:

```sh
gpg --keyserver keyserver.ubuntu.com --recv-keys <master>
gpg --verify project-vX.Y.Z.tar.gz.sig project-vX.Y.Z.tar.gz
# "Good signature", and "using EDDSA key <subkey>"
gpg --list-options show-notations --check-sigs <master>
# under that subkey, below its "sig!" (a good signature, checked):
#   Signature notation: signs-for@joshua-hvmn.github.io=https://github.com/owner/project
```

or, with gh-release-key installed (`gh extension install joshua-hvmn/gh-release-key`), all in
one (it needs only the master key's fingerprint):

```sh
gh release-key verify owner/project project-vX.Y.Z.tar.gz --master <master>
```

`gh release-key snippet owner/repo` prints a README section that says this, with your fingerprints.

This project's own releases are signed by the master key
`4474 376D A30B 98D6 FC34  D217 348C C5A7 E89C C1CD` (confirm it somewhere other than this
repository), with a subkey bound to `https://github.com/joshua-hvmn/gh-release-key`:

```sh
gh release-key verify joshua-hvmn/gh-release-key gh-release-key-vX.Y.Z.tar.gz --master 4474376DA30B98D6FC34D217348CC5A7E89CC1CD
```

## Subkeys made by hand

Subkeys made before gh-release-key (or without it) work as they are: `check` finds a repository's
subkey from its `GPG_FINGERPRINT` variable, and says its binding doesn't name the repository.
`gh release-key rotate owner/repo` replaces it with one that does. If the variable holds your
primary key's fingerprint, as some setups did, set it to the subkey's first: CI then signs with
a key you named, and gh-release-key knows which one it's replacing.

## When something breaks

| Symptom                                           | Cause                                                    | Fix                                                                            |
| ------------------------------------------------- | -------------------------------------------------------- | ------------------------------------------------------------------------------ |
| CI: `Signing failed`                              | The key expired, or the secrets were edited by hand      | `gh release-key check owner/repo`, then `extend` or `rotate`                   |
| CI: `does not verify against GPG_FINGERPRINT`     | The secret holds a different key than the variable       | `gh release-key rotate owner/repo`                                             |
| CI: `Your key on ... can't verify this signature` | Not published, or `new`/`rotate` ran < 30 min ago        | Wait, or `gpg --keyserver keyserver.ubuntu.com --send-keys <master>`           |
| CI: `expires in N days`                           | Getting close to expiry (or `extend` ran < 30 min ago)   | `gh release-key extend owner/repo`                                             |
| Run stuck on "Waiting"                            | It needs a reviewer's approval                           | Approve it on the run's page (the request lasts 30 days)                       |
| Run blocked: "not allowed to deploy"              | The environment has no rule for that tag                 | `gh release-key check` says which; `--tag-pattern` sets it                     |
| `gpg-agent has ignore-cache-for-signing set`      | The new key's back-signature can't use the agent's cache | Take it out of `gpg-agent.conf` for the run, then `gpgconf --reload gpg-agent` |
| `another gh-release-key is changing keys`         | Another run is using the same keyring                    | Wait for it to finish                                                          |
| `found no tmpfs to work in`                       | No `$XDG_RUNTIME_DIR` or `/dev/shm`                      | Log in with a systemd session, or set `GH_RELEASE_KEY_SCRATCH` to a tmpfs      |
| `the master key's secret isn't on this machine`   | The master key is offline                                | `GNUPGHOME=<its directory> gh release-key ...`                                 |
| `works with github.com only`                      | `GH_HOST` names another host, like GitHub Enterprise     | Run it with `GH_HOST` unset: bindings name github.com                          |
| `is your master key's fingerprint`                | `GPG_FINGERPRINT` names the primary key (older setups)   | Set it to the subkey's, or delete the GPG secrets and variable, then `new`     |
| `couldn't list ... repository secrets`            | GitHub didn't answer; nothing was changed                | Try again: a GPG secret there would be readable by any workflow                |
| `verify`: `NOT VERIFIED`                          | Keyserver lag, or a key that isn't the project's         | Try again in half an hour; if it still fails, don't trust the file             |
| Users: `No public key`                            | They have an old copy of your key                        | `gpg --keyserver keyserver.ubuntu.com --refresh-keys`                          |

## Security

[SECURITY.md](SECURITY.md) says what gh-release-key protects against, what it doesn't, and how to
report a vulnerability.

## Development

git flow, with [git-workflow](https://github.com/joshua-hvmn/git-workflow) (see
[`.gitworkflow`](.gitworkflow)) and [CONTRIBUTING.md](CONTRIBUTING.md): work goes into `next`,
and `main` holds releases.

```sh
make lint          # shellcheck and shfmt
make test-unit     # bats: the real gpg, with GitHub and the keyserver mocked
make installcheck  # install into a temporary prefix, run it, uninstall
```

Tested end to end against a real key and repository: [trial run](docs/trial-run.md).

[![Step 5: a signed prerelease, then verify](https://asciinema.org/a/G4GEJfJYpzf8DEHK.svg)](https://asciinema.org/a/G4GEJfJYpzf8DEHK)

## License

[MIT](LICENSE)
