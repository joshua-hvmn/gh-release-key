# The `signs-for` notation

A small convention for saying, inside an OpenPGP key, which repository a signing subkey signs
releases for. gh-release-key writes it and checks it; anything that reads OpenPGP keys can
check it too.

## Where it is

In the **subkey binding signature** (signature type `0x18`) that binds a signing subkey to its
primary key: a notation data subpacket (type 20) in the **hashed** area, flagged
human-readable.

| Field | Value                                       |
| ----- | ------------------------------------------- |
| Name  | `signs-for@joshua-hvmn.github.io`           |
| Value | `https://github.com/<owner>/<repository>`   |
| Flags | human-readable (`0x80000000`); not critical |

For example:

```
signs-for@joshua-hvmn.github.io=https://github.com/joshua-hvmn/bt-reaper
```

## What it means

The primary key's holder says this subkey exists to sign releases of that repository, and no
other. Because the binding signature is made by the primary key, the claim is as strong as the
primary key, and it travels with the published key: a keyserver can't add, change or remove it
without breaking the signature.

A verifier that trusts the primary key, and finds a release signed by one of its subkeys,
accepts the release for a repository only if that subkey's binding names that repository.
Without this, a subkey made for one project, if it leaked, could sign releases that pass for
any other project of the same author.

- One subkey names one repository. A subkey with no `signs-for` notation makes no claim
  (gh-release-key reports it as "made outside gh-release-key").
- GitHub owner and repository names are compared without regard to case.
- Revocation and expiry work as usual: a revoked or expired subkey vouches for nothing new,
  whatever it names.
- Extending a subkey's expiry makes a new binding signature; GnuPG copies the notation into it,
  so the claim survives.

## Checking it

With GnuPG:

```sh
gpg --list-options show-notations --check-sigs <primary key>
# under the subkey, below its "sig!" (a good signature, checked):
#   Signature notation: signs-for@joshua-hvmn.github.io=https://github.com/owner/repo
```

Machine-readably, the subpacket appears in `gpg --with-colons --list-options
show-sig-subpackets=20 --check-sigs <primary key>` as an `spk:20:` record after the subkey's
binding signature (`sig` with class `18x`): 4 bytes of flags, 2 of name length, 2 of value
length, then the name and the value, with bytes gpg can't print percent-escaped. Believe it
only after a signature gpg has verified (`sig:!:`): `--list-sigs` shows signatures without
checking them.

Or with gh-release-key: `gh release-key verify owner/repo <file> --master <primary key>`.

## Why the name is fixed

The notation is an identifier verifiers look for, like a protocol's name. If each user could
choose their own, a verifier couldn't tell a missing claim from one under another name, and
"bound to this repository" would mean whatever the configuration said. The name's domain part
is only a namespace, as OpenPGP asks for user notations; nothing is fetched from it.
