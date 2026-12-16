# Security

## Reporting a vulnerability

Please report it privately, through GitHub's
[private vulnerability reporting](https://github.com/joshua-hvmn/gh-release-key/security/advisories/new),
not in a public issue. Expect an answer within a week. Fixes go out as a release, with an
advisory that credits you unless you'd rather it didn't.

## What gh-release-key protects

The assets, most valuable first:

1. **Your master key** and its passphrase: your identity, and every project's trust.
2. **Each repository's signing subkey:** anyone with it (and its passphrase) can sign that
   project's releases until it's revoked or expires.
3. **The binding between a subkey and its repository:** without it, a release signed by one
   project's subkey could pass for another's.

Who's trusted for what:

- **Your machine** while gh-release-key runs: your keyring, gpg-agent, `gh`'s login.
- **GitHub** to store environment secrets, and to enforce the environment's protections
  (required reviewers, deployment rules).
- **The keyserver** only to serve your key. Everything from it is checked against signatures
  your master key made, so it can withhold or delay a key, but not forge or alter one.

## What it guarantees, and how

| Guarantee                                                                                     | How                                                                                                                                                                                                                                                                                                                                    |
| --------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| gh-release-key never sees your master key's passphrase                                        | Unlocking the master key is left to gpg-agent and your pinentry. gpg's prompts are answered by keyword, and a passphrase prompt on that channel stops gh-release-key (`gpg_edit`)                                                                                                                                                      |
| The subkey bound is the key just made, and no other                                           | gpg-agent reports the keygrip it generated (`S KEYGRIP`), or on GnuPG that doesn't, it's the one new key in the agent (the lock keeps other runs out, and more than one is an error); the bound subkey must have that keygrip; and before anything is uploaded, it must open with this run's random passphrase, which no other key can |
| A CI subkey is never unprotected: not on disk, not in a pipe, not in memory outside gpg-agent | gpg-agent generates it already protected (`GENKEY --inq-passwd`), and it's bound to your master key as an existing key, so it's never re-encrypted                                                                                                                                                                                     |
| Its passphrase is random, and never in an argument, an environment variable, a file, or a log | `gpg --gen-random 2 30` (240 bits from libgcrypt's strong generator), handed on pipes and file descriptors only. The tests check every command's arguments and every file for it                                                                                                                                                       |
| The export is what CI will get, and works                                                     | Before anything is uploaded: imported into an empty keyring, it must hold only that subkey's secret (the master key as a stub), refuse a wrong passphrase, and sign as that subkey of your master key                                                                                                                                  |
| Keys are only ever tested on tmpfs                                                            | Scratch keyrings go in `$XDG_RUNTIME_DIR` or `/dev/shm`, and gh-release-key refuses to work where there's no tmpfs. They're removed, and their agents stopped, on exit                                                                                                                                                                 |
| After `new` or `rotate`, the subkey exists only in the environment                            | Its secret is deleted from your keyring, and the agent's cached passphrase cleared. `check` and `list` flag any copy left on a machine                                                                                                                                                                                                 |
| A failed run leaves nothing half-done                                                         | Until publishing, every step is undone on failure, interrupt or a no at the prompt: the subkey leaves your keyring and gpg-agent, and the secrets and variable leave GitHub                                                                                                                                                            |
| A subkey can only be read by an approved release job                                          | `new` and `rotate` require a reviewer, turn off admin bypass, allow only tags to deploy, and refuse while a `GPG_PRIVATE_KEY` or `GPG_PASSPHRASE` is readable outside the environment (a repository or organization secret), or while the repository's secrets can't be listed                                                         |
| One project's subkey can't vouch for another's releases                                       | The repository is in the binding signature, made by your master key and published with it; `verify` checks it, believing it only in a binding signature gpg has verified                                                                                                                                                               |
| The repository set up is the one its subkey's binding names                                   | Bindings name `https://github.com/<owner>/<repo>`, so every `gh` call goes to github.com: a `GH_HOST` naming another host is refused, and none is taken from the current directory's git remote                                                                                                                                        |
| A CI key doesn't outlive the care taken of it                                                 | Every subkey expires, 3 years at most; there's no "never"                                                                                                                                                                                                                                                                              |
| Runs don't step on each other                                                                 | A lock in gpg's home: one run changes keys at a time, and reads wait for it. It's on the keyring itself, so sessions with different runtime directories still share it                                                                                                                                                                 |
| gpg is never answered blind                                                                   | Prompts are answered by their keyword, menu entries chosen by their text (not their number), and any prompt not in the plan stops the run. A GnuPG that asks differently makes it stop, not guess; CI runs the suite on GnuPG 2.2, 2.3 and 2.4                                                                                         |
| Nothing it reads can make it run code                                                         | The config is parsed, never sourced, and refused if anyone else can write it. Repository names, fingerprints, environments, tag patterns and keyservers (hkps only) are validated before use                                                                                                                                           |

It also turns off `set -x` (which would print secrets) and core dumps, works with `umask 077`,
and stops at the first unexpected failure, saying where.

## What it doesn't protect against

- **A compromised machine.** Malware running as you can use your gpg-agent, read your keyring,
  and use `gh`'s token while you run gh-release-key (or any other time). Keep the master key offline
  or on a smartcard, and run gh-release-key where it is.
- **A compromised GitHub account.** An admin of the repository can change the environment's
  protections, approve a deployment, and so sign whatever they like with that repository's key.
  Use two-factor authentication, watch for deployment requests you didn't expect, and run
  `gh release-key check` regularly: it notices weakened protections.
- **The signing job's own code, and its runner.** Whatever runs in the environment's job, once
  approved, can read the key: the job's steps, the actions it uses, and the runner itself. Keep
  that job free of the repository's code and pin its actions by commit, as
  `examples/release.yml` does, and use GitHub-hosted runners (a self-hosted one is only as safe
  as the machine).
- **A keyserver that withholds.** It can't forge or alter your key, but it can serve an older
  copy: without an extension (CI's signing then fails, closed), or without a revocation (users
  keep trusting a revoked subkey). Even an honest one lags: keyserver.ubuntu.com is several
  servers that catch up with one another, so for about half an hour after a revocation a
  fresh fetch can miss it, and `verify` still passes what the key signed. After revoking, say
  so where your users look (a release note, the README); `revoke` reminds you.
- **Memory.** Bash can't wipe its variables: the random passphrase and the armored subkey sit in
  gh-release-key's memory for a few seconds, and could reach swap. Use encrypted swap (or none).
- **The passphrase as a second factor.** In CI it's stored next to the key, so it adds little
  there; it protects the export in transit and wherever a copy might end up (a log, a backup).
- **Keyservers that strip keys.** keys.openpgp.org drops user IDs that aren't verified, and gpg
  then refuses the key. The default, keyserver.ubuntu.com, serves keys whole.

## Why the notation is fixed

The `signs-for` notation is an identifier verifiers look for. If its name were configurable, a
verifier couldn't tell a missing claim from one under another name. It's specified in
[docs/notation.md](docs/notation.md).

## Revoking

If a subkey may have leaked, revoke it as compromised (`gh release-key revoke owner/repo --reason
compromised --remove-secrets`), then make a new one. The revocation is published with its
reason, which is how users decide whether to trust the releases it already signed.
