# Contributing to gh-release-key

## Development setup

```sh
git clone https://github.com/joshua-hvmn/gh-release-key.git
cd gh-release-key
make lint
make test-unit
make installcheck
```

You need `shellcheck`, `shfmt`, `bats`, `jq` and GnuPG. The tests never touch your keys or
GitHub: each one runs the real gpg on throwaway keyrings under `/dev/shm` (or `$TEST_TMPFS`),
against a mocked `gh` (`test/mocks/gh`), a keyserver that's a keyring (`test/mocks/gpg`) and a
pinentry (`test/mocks/pinentry`). The mocks run from bats' directory under `$TMPDIR`, because
`/dev/shm` is often mounted `noexec`. Setup refuses to start unless `gh` and `gpg` are the mocks
and they run, and the tests' keyserver is `hkps://keyserver.invalid`, so nothing can ever reach
GitHub or a real keyserver.

## Code style

- Bash 4.4+, `set -Eeuo pipefail`, 4-space indent (`shfmt -i 4`), `shellcheck` clean
- A secret is never an argument, an environment variable or a file: pass it on a pipe or a
  file descriptor (`3< <(printf '%s' "$secret")`), with `printf`, a builtin
- Every command that changes something prints its plan and asks first, and undoes what it can
  if it fails before publishing
- Check what was made, not what was asked for (`make_subkey` reads the new subkey back)
- Answer gpg's prompts with `gpg_edit`, by keyword, never by feeding lines blind; pick menu
  entries by their text (`@existing-key`), not their number

## Tests

- `test/gh-release-key.bats`: the commands, end to end. A new command or option needs a test, and
  a security property needs one that would fail if it broke (see the "secrets never travel"
  and "protected master key" tests)
- The mocks fail on calls they don't know. Add a call the way the real `gh` answers it
- `test/packaging.bats`: the PKGBUILD template and `packaging/render`

## Workflow

git flow, with [git-workflow](https://github.com/joshua-hvmn/git-workflow) if you use it. Work
goes into `next`, and `main` holds releases, so open pull requests against `next`:

```sh
git b start topic my-change   # from next
git c describe the change
git b finish                  # pushes it and opens a pull request into next
```

A release gets its own branch from `next`: `git b start release minor` (or `patch`, or a version)
makes `release/vX.Y.Z` and offers to set `VERSION`; add its `## vX.Y.Z` section to `CHANGELOG.md`
there. `git b pre` tags a prerelease to test, and `git b finish` merges the branch into `main` and
`next`, tags the release, and pushes all three at once.

## Pull requests

1. Keep the change focused.
2. Update or add tests for any behavioural change.
3. Run `make check installcheck`.

Security problems go to SECURITY.md's private channel, not a pull request.
