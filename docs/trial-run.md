# gh-release-key: trial run on a throwaway repo

Dec 11, 2026

## Before you start

This run tests every command with your real master key against a throwaway public repo, and records it so anyone can check the results. Allow about an hour and a half, much of it waiting on Actions. Fill in a row of Results after each check; if one fails, fix that before you use the tool on gh-release-key itself.

**What's permanent:** keyserver.ubuntu.com never deletes anything, so your public key will keep two trial subkeys whose bindings name the trial repo. Steps 7 and 8 revoke them, and they'd expire within 90 days anyway. Step 9 archives the trial repo instead of deleting it, because its runs and releases are part of the record.

You need:

- The master key's secret on this machine, and its passphrase (pinentry asks for it).
- `gh auth status` showing you logged in to github.com.
- Your clone of gh-release-key on `next`, with the git flow switch and the pre-trial PR (`check`'s exit status, the release workflow's setup notes) merged into it.
- An account on asciinema.org, for publishing the recordings.

Export these in the zsh session you'll use. The commands below use them, and each recording starts a new shell, which only sees exported variables.

```sh
export trial=joshua-hvmn/gh-release-key-trial
export master=4474376DA30B98D6FC34D217348CC5A7E89CC1CD   # your master key
export clone=~/personal-projects/gh-release-key            # adjust if yours lives elsewhere
export casts=~/tmp/trial-record                             # where the recordings go
```

**Recording.** Ticked boxes are only your word; recordings are evidence anyone can replay. Set up once:

```sh
sudo pacman -S asciinema
asciinema auth        # links this machine to your asciinema.org account
mkdir -p "$casts"
```

Run `asciinema auth` before you upload anything: asciinema.org deletes uploads from a machine that isn't linked to an account after 7 days.

Each step's commands start with `asciinema rec` and end with `exit`, which stops the recording (Ctrl-D does the same). `-i 2` shortens every pause to 2 seconds on playback, so waiting on pinentry or Actions doesn't drag; approving a run in the browser happens while the recording keeps going. If you redo a step, record it to a new file, such as `step-3-rerun.cast`, and keep the first: a failure and its fix both belong in the record.

Passphrases go into pinentry, never the terminal, and the tool prints no secrets. Still, replay each recording with `asciinema play` before you publish it, and look for anything personal, such as home paths.

**Commit the expectations first.** Before you run anything, export this doc to Markdown and commit it to gh-release-key as `docs/trial-run.md`, through a topic PR into `next`. The commit's date shows that the expected results were written before the run. Fill in Setup, at the end, on the day you run it.

## 1. Install from next

Install your clone as the gh extension, so the trial runs exactly what's merged. A local install is a symlink, so it runs whatever branch the clone has checked out. `init` then writes the config. It finds your master key itself; if more than one of your keys can certify, it lists them and asks you to run `gh release-key init --master "$master"`.

```sh
asciinema rec -i 2 -t "Step 1: install and init" "$casts/step-1.cast"
cd "$clone" && git switch next && git pull
gh extension remove release-key 2>/dev/null   # only if an older copy is installed
gh extension install .
gh release-key version
gh release-key list
gh release-key init
cat ~/.config/gh-release-key/config
stat -c '%a' ~/.config/gh-release-key/config
exit
```

- [x] `version` prints 0.1.0
- [x] `list` shows your existing signing subkeys (the commit subkey, wg-vpn's and git-workflow's) with `-` under SIGNS FOR, and `secret` under HERE only for the commit subkey
  - _The expectation was wrong: wg-vpn's and git-workflow's subkeys also have their secret on this machine. `list` reported it correctly._
- [x] `init` names your master key, the config holds `master = 4474…C1CD`, and its mode is `600`

## 2. Make the throwaway repo

The trial repo is the example workflow plus the three things it expects: a `VERSION` file, a `CHANGELOG.md`, and a `make check` that passes. It has to be public, because required reviewers on a private repo need a paid plan.

```sh
asciinema rec -i 2 -t "Step 2: trial repo" "$casts/step-2.cast"
mkdir -p ~/tmp/gh-release-key-trial && cd ~/tmp/gh-release-key-trial
git init -b main
mkdir -p .github/workflows
cp "$clone/examples/release.yml" .github/workflows/release.yml
echo 0.0.1 >VERSION
printf '# Changelog\n\n## v0.0.1\n\nA trial release.\n' >CHANGELOG.md
printf 'check:\n\t@echo nothing to check\n' >Makefile
printf '# gh-release-key-trial\n\nThrowaway repo for testing gh-release-key.\n' >README.md
git add -A && git commit -m "Trial repo for gh-release-key"
gh repo create "$trial" --public --source . --push --description "Throwaway: testing gh-release-key"
gh api "repos/$trial/environments" --jq .total_count
exit
```

_Note: Skipped recording, simple step with no anticipated errors_

- [x] The repo is public, with no Actions runs yet (the workflow runs only on tags)
- [x] The last command prints `0`: no environments yet, because `new` creates `release`

## 3. new: dry run, cancel, then for real

`new` runs three times, all in one recording: a dry run, a run you cancel (it must undo itself with your real gpg-agent), and the real one. The 30-day expiry keeps the trial keys short-lived.

**Dry run.**

```sh
asciinema rec -i 2 -t "Step 3: new" "$casts/step-3.cast"
gh release-key new "$trial" --expire 30d --dry-run
gh api "repos/$trial/environments" --jq .total_count
```

- [x] The plan names your master key, "ed25519, sign only, expires in 30d (30 days)", `https://github.com/joshua-hvmn/gh-release-key-trial`, you as required reviewer, and tags `v*`
- [x] It ends "Dry run: nothing was changed.", and the environment count is still `0`

**Cancel.** `gpgconf --reload gpg-agent` empties the agent's passphrase cache, so pinentry has to ask. Answer `y` at "Make it?", then press Cancel when pinentry asks for your master key's passphrase.

```sh
gpgconf --reload gpg-agent
gh release-key new "$trial" --expire 30d
gh release-key list
gh api "repos/$trial/environments" --jq .total_count
```

- [x] After gpg's log, it says "couldn't bind the new key to your master key" and "undone: nothing was published, and this run's key and secrets are gone"
- [x] `list` shows no new subkey, and the environment count is still `0`

**For real.** Answer `y` and enter the master passphrase. `new` generates the subkey, tests the export, configures the environment, publishes, checks the keyserver's copy, and deletes the subkey from this machine. The last four commands show what it set up on GitHub.

```sh
gh release-key new "$trial" --expire 30d
gh release-key list
gh api "repos/$trial/environments/release" --jq '{admins_can_bypass: .can_admins_bypass, reviewers: [.protection_rules[].reviewers[]?.reviewer.login]}'
gh api "repos/$trial/environments/release/deployment-branch-policies" --jq '[.branch_policies[] | {name, type}]'
gh secret list --env release --repo "$trial"
gh variable list --env release --repo "$trial"
exit
```

- [x] It ends "Done." with the new subkey's fingerprint; write it in Setup as key 1
  - _It also warned that the keyserver didn't show key 1 yet; step 4's `check`, 9 minutes later, found it (see Findings)._
- [x] `list` shows key 1 signing for `joshua-hvmn/gh-release-key-trial`, expiring 30 days from now, with `-` under HERE (no secret on this machine)
- [x] The environment has `admins_can_bypass: false`, you as its only reviewer, one tag rule `v*`, the secrets `GPG_PRIVATE_KEY` and `GPG_PASSPHRASE`, and `GPG_FINGERPRINT` set to key 1

## 4. check and snippet

`check` with no arguments audits every repo that has a bound subkey, which for now is only the trial. Key 1 expires within 60 days, so expect one warning and no failures.

```sh
asciinema rec -i 2 -t "Step 4: check and snippet" "$casts/step-4.cast"
gh release-key check; echo "exit $?"
gh release-key snippet "$trial"
gpg --list-options show-notations --check-sigs "$master"
exit
```

- [x] `check` shows the master key published on keyserver.ubuntu.com, the trial's binding naming the repo, and every environment line ok; its one warning is "subkey expires in 29 days", and it ends "0 failure(s), 1 warning(s)" and `exit 0`
- [x] `snippet` prints the README fingerprint lines, the PKGBUILD's `validpgpkeys`, and the gpg command that runs next
- [x] gpg shows `Signature notation: signs-for@joshua-hvmn.github.io=https://github.com/joshua-hvmn/gh-release-key-trial` under key 1, below its `sig!` line

Optional, read-only, and not part of the record: see what `check` makes of your real repos before you touch them. Expect a note that their hand-made subkeys' bindings don't name the repo, and a failure for any protection weaker than what `new` sets.

```sh
gh release-key check joshua-hvmn/wg-vpn joshua-hvmn/git-workflow joshua-hvmn/bt-reaper
```

## 5. A signed prerelease, then verify

This step is the real proof: CI signs with key 1 only after you approve, and `verify` accepts the result for this repo and no other.

```sh
asciinema rec -i 2 -t "Step 5: signed prerelease and verify" "$casts/step-5.cast"
cd ~/tmp/gh-release-key-trial
git tag -a v0.0.1-rc.1 -m v0.0.1-rc.1 && git push origin v0.0.1-rc.1
```

Leave the recording running and switch to the browser. Open the Release run under the trial repo's Actions tab. When `build` finishes, `publish` waits for you: Review deployments → tick `release` → Approve and deploy. When the run has finished, back in the terminal:

```sh
run=$(gh run list --repo "$trial" --workflow Release --limit 1 --json databaseId --jq '.[0].databaseId')
gh run view "$run" --repo "$trial"
gh run view "$run" --repo "$trial" --log | grep -E 'Signed |expires'
gh release view v0.0.1-rc.1 --repo "$trial"
```

GitHub deletes run logs after 90 days, so these lines in the recording are what keeps the Sign step's output.

- [x] `publish` waited for your approval before it started (the run page shows who approved it)
- [x] The Sign step warns that key 1 expires in 29 days, then logs `Signed gh-release-key-trial-v0.0.1-rc.1.tar.gz with <key 1>`
- [x] The prerelease has the tarball, `.sha256` and `.sig`, with "A trial release." as its notes

Now check the release the way a user would, then the two ways it must fail: another repo's name, and a changed file.

```sh
mkdir -p ~/tmp/trial-verify && cd ~/tmp/trial-verify
gh release download v0.0.1-rc.1 --repo "$trial"
f=gh-release-key-trial-v0.0.1-rc.1.tar.gz
gh release-key verify "$trial" "$f" --master "$master"
gh release-key verify joshua-hvmn/wg-vpn "$f" --master "$master"
cp "$f" changed.tar.gz && echo x >>changed.tar.gz
gh release-key verify "$trial" changed.tar.gz "$f.sig" --master "$master"
exit
```

- [x] The first reports a good signature by key 1, "the subkey for joshua-hvmn/gh-release-key-trial"
- [x] The second fails: "BAD: signed by a subkey for joshua-hvmn/gh-release-key-trial, not joshua-hvmn/wg-vpn"
- [x] The third fails: "BAD: the signature doesn't verify"

## 6. extend, then release again

`extend` signs a new binding for key 1 with a later expiry and publishes it; GitHub's secrets don't change. The second prerelease proves that CI picks up the new expiry from the keyserver.

```sh
asciinema rec -i 2 -t "Step 6: extend" "$casts/step-6.cast"
gh release-key extend "$trial" --expire 90d
gh release-key check "$trial"
cd ~/tmp/gh-release-key-trial
git tag -a v0.0.1-rc.2 -m v0.0.1-rc.2 && git push origin v0.0.1-rc.2
```

Approve the run in the browser as before. When it has finished:

```sh
run=$(gh run list --repo "$trial" --workflow Release --limit 1 --json databaseId --jq '.[0].databaseId')
gh run view "$run" --repo "$trial" --log | grep -E 'Signed |expires'
exit
```

- [x] The plan moves key 1's expiry from its 30-day date to 90 days from now, and says the keyserver change is permanent
- [x] `check` ends "0 failure(s), 0 warning(s)", with key 1 now expiring 90 days out
  - _The first `check` warned that the keyserver had another expiry; a re-run at 14:58, in the same recording, was clean._
- [ ] **FAIL** The rc.2 Sign step signs with key 1, with no expiry warning
  - _Signed with key 1, but warned "expires in 29 days": at 14:59, 4 minutes after `extend`, the runner got a keyserver copy without the new expiry (see Findings). Fixed in [6153621](https://github.com/joshua-hvmn/gh-release-key/commit/615362115cf94d90d2567d8b4f88f2fa726f4ad6)._
    run:

```sh
asciinema rec -i 2 -t "Step 6.1: extend, trial 2" "$casts/step-6.1.cast"
gh release-key check "$trial"
git tag -a v0.0.1-rc.3 -m v0.0.1-rc.3 && git push origin v0.0.1-rc.3
# Approve run
run=$(gh run list --repo "$trial" --workflow Release --limit 1 --json databaseId --jq '.[0].databaseId')
gh run view "$run" --repo "$trial" --log | grep -E 'Signed |expires'
exit
```

- [x] The rc.3 Sign step signs with key 1, with no expiry warning

## 7. rotate, then release again

`rotate --revoke-old` replaces key 1 with a new key 2 in the environment and revokes key 1 as superseded. After that, `verify` rejects rc.1, which key 1 signed: that's what a revocation costs.

```sh
asciinema rec -i 2 -t "Step 7: rotate" "$casts/step-7.cast"
gh release-key rotate "$trial" --expire 30d --revoke-old
gh release-key list
gh variable list --env release --repo "$trial"
cd ~/tmp/gh-release-key-trial
git tag -a v0.0.1-rc.4 -m v0.0.1-rc.4 && git push origin v0.0.1-rc.4
```

Approve the run in the browser. When it has finished:

```sh
run=$(gh run list --repo "$trial" --workflow Release --limit 1 --json databaseId --jq '.[0].databaseId')
gh run view "$run" --repo "$trial" --log | grep -E 'Signed |expires'
cd ~/tmp/trial-verify
gh release download v0.0.1-rc.4 --repo "$trial"
gh release-key verify "$trial" gh-release-key-trial-v0.0.1-rc.4.tar.gz --master "$master"
gh release-key verify "$trial" gh-release-key-trial-v0.0.1-rc.1.tar.gz --master "$master"
exit
```

- [x] The plan shows key 1 "revoked as superseded", a new 30-day subkey, the secrets and variable replaced, and the protections set again
- [x] `list` shows key 2 signing for the trial repo and key 1 as `revoked`, neither with a secret here; write key 2 in Setup
- [x] `GPG_FINGERPRINT` is key 2
- [x] The rc.4 Sign step signs with key 2
- [ ] **FAIL** `verify` accepts rc.4, and rejects rc.1 with "BAD: the subkey that signed it (key 1) is revoked"
  - _At 22:33 and 22:36, rc.4 was "BAD: the signature doesn't verify" and rc.1 "Good signature": the keyserver copy had neither key 2 nor key 1's revocation (see Findings). Fixed in [6153621](https://github.com/joshua-hvmn/gh-release-key/commit/615362115cf94d90d2567d8b4f88f2fa726f4ad6)._
    run:

```sh
asciinema rec -i 2 -t "Step 7.1: rotate, trial 2" "$casts/step-7.1.cast"
git tag -a v0.0.1-rc.5 -m v0.0.1-rc.5 && git push origin v0.0.1-rc.5
# Approve run
run=$(gh run list --repo "$trial" --workflow Release --limit 1 --json databaseId --jq '.[0].databaseId')
gh run view "$run" --repo "$trial" --log | grep -E 'Signed |expires'
### POST RUN COMMENT: I had deleted ~/tmp/trial-verify, so in the recording `cd` fails and I make the folder again
mkdir -p ~/tmp/trial-verify && cd ~/tmp/trial-verify
gh release download v0.0.1-rc.5 --repo "$trial"
gh release-key verify "$trial" gh-release-key-trial-v0.0.1-rc.5.tar.gz --master "$master"
gh release-key verify "$trial" gh-release-key-trial-v0.0.1-rc.1.tar.gz --master "$master"
exit
```

- [x] The rc.5 Sign step signs with key 2
- [x] `verify` accepts rc.5, and rejects rc.1 with "BAD: the subkey that signed it (key 1) is revoked"
  - _rc.1's tarball wasn't in the new folder, so the first `verify` of it says `no file`. I restored it off the recording (copied out of trash) and ran `verify` again._

## 8. Failure checks, then revoke

`check` and `rotate` must catch a weakened setup, and `revoke` must retire key 2 for good. Run the failure checks while key 2 is still active; all three parts go in one recording.

**A GPG secret outside the environment.** The value is fake, so it's fine on the command line.

```sh
asciinema rec -i 2 -t "Step 8: failure checks and revoke" "$casts/step-8.cast"
gh secret set GPG_PASSPHRASE --repo "$trial" --body not-a-real-one
gh release-key check "$trial"; echo "exit $?"
gh release-key rotate "$trial" --dry-run
gh secret delete GPG_PASSPHRASE --repo "$trial"
```

- [x] `check` fails with "GPG secrets outside the environment, readable by any workflow: GPG\_PASSPHRASE (secrets)" and `exit 1`
- [x] `rotate` refuses before showing a plan, for the same reason

**A branch allowed to deploy.**

```sh
base="repos/$trial/environments/release/deployment-branch-policies"
gh api -X POST "$base" -f name=main -f type=branch >/dev/null
gh release-key check "$trial"; echo "exit $?"
id=$(gh api "$base" --jq '.branch_policies[] | select(.type == "branch") | .id')
gh api -X DELETE "$base/$id"
gh release-key check "$trial"; echo "exit $?"
```

- [x] The first `check` fails with "branches can deploy to it: main" and `exit 1`; with the rule deleted, the second has no failures

**Revoke.** The first command must refuse, because a revocation needs a reason.

```sh
gh release-key revoke "$trial"
gh release-key revoke "$trial" --reason retired --remove-secrets
gh release-key list
gh secret list --env release --repo "$trial"
gh variable list --env release --repo "$trial"
gh release-key check "$trial"; echo "exit $?"
exit
```

- [x] Without `--reason` it stops, says why it needs one, and changes nothing
- [x] The plan names key 2 and the reason "retired", calls the revocation permanent and final, and says the environment's secrets and variable will be deleted; it asks "Revoke it? This can't be undone."
- [x] It ends "Revoked.", and `list` shows keys 1 and 2 as `revoked`
- [x] The environment lists no secrets and no variables, and `check` fails with "no subkey" and `exit 1`, as it should

## 9. Clean up

Archive the trial repo instead of deleting it. Its Actions runs, approvals and signed prereleases are the strongest evidence in the record, and an archived repo keeps them public and read-only. Remove only the local working folders; keep the config, the extension and the recordings.

```sh
asciinema rec -i 2 -t "Step 9: archive" "$casts/step-9.cast"
gh repo edit "$trial" --description "Archived trial run of gh-release-key; the record is docs/trial-run.md in joshua-hvmn/gh-release-key"
gh repo archive "$trial" --yes
gh repo view "$trial" --json isArchived,visibility
gh release-key list
rm -rf ~/tmp/gh-release-key-trial ~/tmp/trial-verify
exit
```

_Note: skipped recording._

- [x] The repo is archived and public, with its runs and five prereleases still there
- [x] `list` still shows keys 1 and 2 as `revoked`: they stay on the keyserver for good, and `verify` rejects anything they signed

The extension stays a symlink to your clone, so it follows whatever branch you check out. Once v0.1.0 is out, switch to the pinned release: `gh extension remove release-key && gh extension install joshua-hvmn/gh-release-key --pin v0.1.0`.

## 10. Publish the record

Publish the record before step 11, so v0.1.0 ships with it. The recordings go to two places: asciinema.org, where anyone can watch them in a browser, and the repo, so the record doesn't depend on asciinema.org staying up.

**Finish Results.** A failure stays in the table: write what happened, what you changed and the fix commit, then add a row for the re-run.

**Upload the recordings.** Each upload prints the recording's page on asciinema.org; put that link in Evidence for the step's rows. Uploads start out unlisted, so open each page's settings and make it public.

```sh
for f in "$casts"/*.cast; do asciinema upload "$f"; done
```

**Commit the record.** Export this doc to Markdown again and save it over `docs/trial-run.md`, with the recordings next to it in `docs/trial-run/`. The `.cast` files are small plain text, and anyone can replay one with `asciinema play`. The PR's diff against the first commit shows that only results were added.

```sh
cd "$clone" && git switch next && git pull
git b start topic trial-run-results
mkdir -p docs/trial-run && cp "$casts"/*.cast docs/trial-run/
# save the new export over docs/trial-run.md, and add the README lines below
git add docs/trial-run.md docs/trial-run README.md
git commit -m "Record the trial run's results"
git b finish
```

**Show it in the README.** GitHub doesn't run asciinema's player, so the README shows asciinema.org's preview image of the step 5 recording (the signed prerelease), and the image links to the player. Add these lines to the README's Development section, with `<id>` replaced by the end of the step 5 recording's URL:

```markdown
Tested end to end against a real key and repository: [trial run](docs/trial-run.md).

[![Step 5: a signed prerelease, then verify](https://asciinema.org/a/<id>.svg)](https://asciinema.org/a/<id>)
```

- [ ] On `next`, `docs/trial-run.md` has every row filled and every link working, and the README's image plays the step 5 recording

## 11. Then gh-release-key itself

Once every trial check has passed, or its failure is fixed, and the record is published, give gh-release-key its own key and cut v0.1.0-rc.1 on a release branch. In git flow, `git b start release minor` makes `release/v0.1.0` from `next` (the first minor version, since there's no release yet). `git b pre` tags each prerelease on that branch, and `git b finish` later merges it into `main` and `next` and tags v0.1.0. `VERSION` and `CHANGELOG.md` already say 0.1.0, so there's nothing to bump.

**The key.** If you already gave the repo a key by hand, `new` refuses and points you to `rotate`; use that instead.

```sh
gh release-key new joshua-hvmn/gh-release-key --dry-run
gh release-key new joshua-hvmn/gh-release-key
```

Wait about half an hour before `check` and the prerelease, so the keyserver has the new subkey (see the trial's Findings). Until then, `check` can fail with "doesn't have it active", and rc.1 can fail its check against the published key.

```sh
gh release-key check joshua-hvmn/gh-release-key
```

**The prerelease.**

```sh
cd "$clone" && git switch next && git pull
git b start release minor
git b pre -n
git b pre
gh run watch
```

`gh run watch` lists the runs in progress; if the new one isn't there yet, wait a few seconds and run it again. Approve the run, then check the release the way the README tells users to:

```sh
mkdir -p ~/tmp/grk-rc && cd ~/tmp/grk-rc
gh release download v0.1.0-rc.1 --repo joshua-hvmn/gh-release-key
gh release-key verify joshua-hvmn/gh-release-key gh-release-key-v0.1.0-rc.1.tar.gz
tar -xzf gh-release-key-v0.1.0-rc.1.tar.gz && make -C gh-release-key-v0.1.0-rc.1 installcheck
```

- [ ] `check` ends "0 failure(s), 0 warning(s)"
- [ ] The `build` job's lint, tests and installcheck pass, and the Sign step signs with the new subkey
- [ ] The prerelease has the tarball, `.sha256` and `.sig`, and no PKGBUILD (only stable releases get one)
- [ ] `verify` reports a good signature by "the subkey for joshua-hvmn/gh-release-key", and the tarball's `installcheck` passes

If rc.1 has a problem, fix it on the release branch and run `git b pre` again for rc.2. When a prerelease holds up, `git b finish` merges `release/v0.1.0` into `main` and `next`, tags v0.1.0, and pushes all three at once. That release also signs the AUR PKGBUILD.

## Setup

| Item                                                             | Value                                                           |
| ---------------------------------------------------------------- | --------------------------------------------------------------- |
| Date                                                             | 2026-12-14 (steps 1–8, 13:54–23:19 PST) and 2026-12-15 (step 9) |
| gh-release-key commit (`git -C "$clone" rev-parse --short HEAD`) | 1827837f0551f3af6cc53173f3dbeda17a279d2e                        |
| GnuPG (`gpg --version \| head -1`)                               | 2.4.9                                                           |
| gh (`gh --version \| head -1`)                                   | 2.107.0 (2026-12-10)                                            |
| asciinema (`asciinema --version`)                                | 3.2.1                                                           |
| Kernel (`uname -sr`)                                             | Linux 7.3.8-1-cachyos                                           |
| Master key                                                       | 4474376DA30B98D6FC34D217348CC5A7E89CC1CD                        |
| Trial repo                                                       | https://github.com/joshua-hvmn/gh-release-key-trial             |
| Key 1                                                            | 9194DF12A5E4430828BB555E933A06AD44450BFE                        |
| Key 2                                                            | EB7F02DCC6771E65F131675D09A961DCFE498C67                        |

## Results

Times are PST, from the recordings' prompts; the Actions logs are in UTC.

| Step       | Check                                                               | Result                                                                                                                                                                                                                                                                                                   | Evidence                                                                                                                                                                              |
| ---------- | ------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 1          | `version` prints 0.1.0                                              | Pass                                                                                                                                                                                                                                                                                                     | [step 1](trial-run/step-1.cast), [recording](https://asciinema.org/a/XLHyjvLKUP71PU7p)                                                                                                |
| 1          | `list` shows existing subkeys, none bound                           | Pass. The expectation was wrong: all three have their secret on this machine, not only the commit subkey                                                                                                                                                                                                 | [step 1](trial-run/step-1.cast), [recording](https://asciinema.org/a/XLHyjvLKUP71PU7p)                                                                                                |
| 1          | `init` finds the master; config mode 600                            | Pass                                                                                                                                                                                                                                                                                                     | [step 1](trial-run/step-1.cast), [recording](https://asciinema.org/a/XLHyjvLKUP71PU7p)                                                                                                |
| 2          | Trial repo public, workflow present, no runs                        | Pass                                                                                                                                                                                                                                                                                                     | Not recorded; [trial repo](https://github.com/joshua-hvmn/gh-release-key-trial)                                                                                                       |
| 2          | No environments yet                                                 | Pass                                                                                                                                                                                                                                                                                                     | Not recorded; step 3's dry run still counts `0`                                                                                                                                       |
| 3          | Dry run: plan names master, 30d, repo, reviewer, `v*`               | Pass                                                                                                                                                                                                                                                                                                     | [step 3](trial-run/step-3.cast), [recording](https://asciinema.org/a/jpyMH2GeDBzPzIxg)                                                                                                |
| 3          | Dry run: nothing changed                                            | Pass                                                                                                                                                                                                                                                                                                     | [step 3](trial-run/step-3.cast), [recording](https://asciinema.org/a/jpyMH2GeDBzPzIxg)                                                                                                |
| 3          | Cancel at pinentry: "undone" message                                | Pass                                                                                                                                                                                                                                                                                                     | [step 3](trial-run/step-3.cast), [recording](https://asciinema.org/a/jpyMH2GeDBzPzIxg)                                                                                                |
| 3          | Cancel: no subkey, no environment left                              | Pass                                                                                                                                                                                                                                                                                                     | [step 3](trial-run/step-3.cast), [recording](https://asciinema.org/a/jpyMH2GeDBzPzIxg)                                                                                                |
| 3          | `new`: "Done." with key 1                                           | Pass. It also warned the keyserver didn't show key 1 yet (keyserver lag; step 4 found it 9 minutes later)                                                                                                                                                                                                | [step 3](trial-run/step-3.cast), [recording](https://asciinema.org/a/jpyMH2GeDBzPzIxg)                                                                                                |
| 3          | `list`: key 1 bound to the trial repo, no secret here               | Pass                                                                                                                                                                                                                                                                                                     | [step 3](trial-run/step-3.cast), [recording](https://asciinema.org/a/jpyMH2GeDBzPzIxg)                                                                                                |
| 3          | Environment: reviewer, no bypass, `v*`, secrets, variable           | Pass                                                                                                                                                                                                                                                                                                     | [step 3](trial-run/step-3.cast), [recording](https://asciinema.org/a/jpyMH2GeDBzPzIxg)                                                                                                |
| 4          | `check`: 0 failures, 1 warning, exit 0                              | Pass                                                                                                                                                                                                                                                                                                     | [step 4](trial-run/step-4.cast), [recording](https://asciinema.org/a/MgSvQQcBTVtU3egt)                                                                                                |
| 4          | `snippet` prints the README lines, validpgpkeys and the gpg command | Pass                                                                                                                                                                                                                                                                                                     | [step 4](trial-run/step-4.cast), [recording](https://asciinema.org/a/MgSvQQcBTVtU3egt)                                                                                                |
| 4          | gpg shows the `signs-for` notation under key 1                      | Pass                                                                                                                                                                                                                                                                                                     | [step 4](trial-run/step-4.cast), [recording](https://asciinema.org/a/MgSvQQcBTVtU3egt)                                                                                                |
| 5          | `publish` waited for approval                                       | Pass                                                                                                                                                                                                                                                                                                     | [run 49411571171](https://github.com/joshua-hvmn/gh-release-key-trial/actions/runs/49411571171)                                                                                       |
| 5          | Sign step used key 1, warned of expiry                              | Pass                                                                                                                                                                                                                                                                                                     | [step 5](trial-run/step-5.cast), [recording](https://asciinema.org/a/G4GEJfJYpzf8DEHK)                                                                                                |
| 5          | Prerelease has tarball, `.sha256`, `.sig`, notes                    | Pass                                                                                                                                                                                                                                                                                                     | [step 5](trial-run/step-5.cast), [recording](https://asciinema.org/a/G4GEJfJYpzf8DEHK)                                                                                                |
| 5          | `verify`: good for the trial repo                                   | Pass                                                                                                                                                                                                                                                                                                     | [step 5](trial-run/step-5.cast), [recording](https://asciinema.org/a/G4GEJfJYpzf8DEHK)                                                                                                |
| 5          | `verify`: BAD for wg-vpn                                            | Pass                                                                                                                                                                                                                                                                                                     | [step 5](trial-run/step-5.cast), [recording](https://asciinema.org/a/G4GEJfJYpzf8DEHK)                                                                                                |
| 5          | `verify`: BAD for a changed file                                    | Pass                                                                                                                                                                                                                                                                                                     | [step 5](trial-run/step-5.cast), [recording](https://asciinema.org/a/G4GEJfJYpzf8DEHK)                                                                                                |
| 6          | `extend` plan: key 1 to 90 days                                     | Pass. It also warned the keyserver didn't show the new expiry yet                                                                                                                                                                                                                                        | [step 6](trial-run/step-6.cast), [recording](https://asciinema.org/a/2erfMxrlPUT5XVWr)                                                                                                |
| 6          | `check` clean after extend                                          | Pass on the second run. At 14:55 it warned the keyserver had another expiry; at 14:58, clean                                                                                                                                                                                                             | [step 6](trial-run/step-6.cast), [recording](https://asciinema.org/a/2erfMxrlPUT5XVWr)                                                                                                |
| 6          | rc.2 signed by key 1, no expiry warning                             | **Fail.** Signed by key 1, but warned "expires in 29 days": at 14:59, 4 minutes after `extend`, the runner fetched a keyserver copy without the new expiry. Fix: [6153621](https://github.com/joshua-hvmn/gh-release-key/commit/615362115cf94d90d2567d8b4f88f2fa726f4ad6)                                | [step 6](trial-run/step-6.cast), [recording](https://asciinema.org/a/2erfMxrlPUT5XVWr)                                                                                                |
| 6 (re-run) | rc.3 signed by key 1, no expiry warning                             | Pass (15:09, 14 minutes after `extend`)                                                                                                                                                                                                                                                                  | [step 6.1](trial-run/step-6.1.cast), [recording](https://asciinema.org/a/0jCT6x2A2udSwzd8)                                                                                            |
| 7          | `rotate` plan: key 1 superseded, protections set                    | Pass                                                                                                                                                                                                                                                                                                     | [step 7](trial-run/step-7.cast), [recording](https://asciinema.org/a/cTXIALbldOygb4vB)                                                                                                |
| 7          | `list`: key 2 bound, key 1 revoked                                  | Pass                                                                                                                                                                                                                                                                                                     | [step 7](trial-run/step-7.cast), [recording](https://asciinema.org/a/cTXIALbldOygb4vB)                                                                                                |
| 7          | `GPG_FINGERPRINT` = key 2                                           | Pass                                                                                                                                                                                                                                                                                                     | [step 7](trial-run/step-7.cast), [recording](https://asciinema.org/a/cTXIALbldOygb4vB)                                                                                                |
| 7          | rc.4 signed by key 2                                                | Pass. Its "expires in 29 days" warning is key 2's own (a 30-day key)                                                                                                                                                                                                                                     | [step 7](trial-run/step-7.cast), [recording](https://asciinema.org/a/cTXIALbldOygb4vB)                                                                                                |
| 7          | `verify`: rc.4 good, rc.1 BAD (revoked)                             | **Fail.** At 22:33 and 22:36, 5 to 8 minutes after `rotate`: rc.4 "BAD: the signature doesn't verify", rc.1 "Good signature". The keyserver copy had neither key 2 nor key 1's revocation. Fix: [6153621](https://github.com/joshua-hvmn/gh-release-key/commit/615362115cf94d90d2567d8b4f88f2fa726f4ad6) | [step 7](trial-run/step-7.cast), [recording](https://asciinema.org/a/cTXIALbldOygb4vB)                                                                                                |
| 7 (re-run) | rc.5 signed by key 2                                                | Pass                                                                                                                                                                                                                                                                                                     | [step 7.1](trial-run/step-7.1.cast), [recording](https://asciinema.org/a/jewHSBJBXOmqW7Rb)                                                                                            |
| 7 (re-run) | `verify`: rc.5 good, rc.1 BAD (revoked)                             | Pass (22:57–22:58, 30 minutes after `rotate`). rc.1's tarball was restored off the recording                                                                                                                                                                                                             | [step 7.1](trial-run/step-7.1.cast), [recording](https://asciinema.org/a/jewHSBJBXOmqW7Rb)                                                                                            |
| 8          | Outside secret: `check` fails, exit 1                               | Pass                                                                                                                                                                                                                                                                                                     | [step 8](trial-run/step-8.cast), [recording](https://asciinema.org/a/iUN9B7Ne4MslzZ1f)                                                                                                |
| 8          | Outside secret: `rotate` refuses                                    | Pass                                                                                                                                                                                                                                                                                                     | [step 8](trial-run/step-8.cast), [recording](https://asciinema.org/a/iUN9B7Ne4MslzZ1f)                                                                                                |
| 8          | Branch rule: `check` fails, then clean again                        | Pass                                                                                                                                                                                                                                                                                                     | [step 8](trial-run/step-8.cast), [recording](https://asciinema.org/a/iUN9B7Ne4MslzZ1f)                                                                                                |
| 8          | `revoke` without `--reason` refused                                 | Pass                                                                                                                                                                                                                                                                                                     | [step 8](trial-run/step-8.cast), [recording](https://asciinema.org/a/iUN9B7Ne4MslzZ1f)                                                                                                |
| 8          | `revoke` plan: key 2, retired, permanent                            | Pass                                                                                                                                                                                                                                                                                                     | [step 8](trial-run/step-8.cast), [recording](https://asciinema.org/a/iUN9B7Ne4MslzZ1f)                                                                                                |
| 8          | "Revoked."; keys 1 and 2 revoked                                    | Pass. It also warned the keyserver didn't show the revocation yet                                                                                                                                                                                                                                        | [step 8](trial-run/step-8.cast), [recording](https://asciinema.org/a/iUN9B7Ne4MslzZ1f)                                                                                                |
| 8          | Environment empty; `check` fails "no subkey"                        | Pass                                                                                                                                                                                                                                                                                                     | [step 8](trial-run/step-8.cast), [recording](https://asciinema.org/a/iUN9B7Ne4MslzZ1f)                                                                                                |
| 9          | Trial repo archived, runs and releases public                       | Pass                                                                                                                                                                                                                                                                                                     | Not recorded; [trial repo](https://github.com/joshua-hvmn/gh-release-key-trial) shows Archived, with [five prereleases](https://github.com/joshua-hvmn/gh-release-key-trial/releases) |
| 9          | Keys 1 and 2 stay revoked on the keyserver                          | Pass                                                                                                                                                                                                                                                                                                     | Not recorded; step 8's `list`, and step 7.1's rc.1 "is revoked"                                                                                                                       |

## Findings

**Keyserver lag.** keyserver.ubuntu.com is several servers that catch up with one another. Right after each change, some requests still got the old copy:

| When                | Change                | What lagged                                                                                                                        |
| ------------------- | --------------------- | ---------------------------------------------------------------------------------------------------------------------------------- |
| Step 3, 14:22       | `new` published key 1 | `new`'s own check didn't see it; `check` did 9 minutes later                                                                       |
| Step 6, 14:55–14:59 | `extend` to 90 days   | `extend`'s check, the first `check`, and the rc.2 runner 4 minutes later; `check` at 14:58 was clean                               |
| Step 7, 22:28–22:36 | `rotate --revoke-old` | `rotate`'s own check passed, then `verify` 5 to 8 minutes later got a copy without key 2 or the revocation; right 30 minutes later |
| Step 8, 23:18       | `revoke` key 2        | `revoke`'s check didn't see the revocation yet                                                                                     |

`rotate`'s check passed at 22:28 and `verify` got a stale copy at 22:33, so one fresh answer doesn't mean every server has caught up.

**What changed** ([6153621](https://github.com/joshua-hvmn/gh-release-key/commit/615362115cf94d90d2567d8b4f88f2fa726f4ad6), merged into `next` in [0547253](https://github.com/joshua-hvmn/gh-release-key/commit/054725332666759f797f5a06c9529138ce504be1)): `verify` now says "NOT VERIFIED" when the signing subkey isn't in the keyserver's copy, instead of calling a good release BAD. `new`, `rotate`, `extend` and `revoke` say to wait about half an hour after a change, and so do `check`'s keyserver lines. `rotate --revoke-old` now reports the revocation (in step 7 it printed nothing after publishing it). The README and SECURITY.md describe the lag.

**What can't be fixed in the tool:** for that half hour after a revocation, a fresh fetch can miss it, so `verify` (and plain gpg) still passes what the revoked key signed. `revoke` says so, and so does SECURITY.md.

The fix was tested by the unit suite. Step 11 then runs `new`, `check` and `verify` against the real keyserver again.
