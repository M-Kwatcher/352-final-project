# 352 Final Project: Signed Software Releases

A tiny C++ "Hello, world" program whose releases are built and signed
automatically by GitHub Actions. Every release can be checked by users for:

- **Authenticity**: the release was produced by this project's release key,
  from a tag signed by a trusted developer.
- **Integrity**: the downloaded executable has not been modified.

## Repository layout

| Path | What it is |
|------|------------|
| `hello.cpp` | The program. Prints a greeting and the release version. |
| `.github/workflows/release.yml` | Release pipeline, runs on every pushed `v*` tag. |
| `keys/` | Public keys only (tag signer and release signer). |
| `scripts/verify-tag.sh` | Tag signature check used by the release workflow. |
| `scripts/verify-release.sh` | One-command check a user runs on a downloaded release. |
| `tests/` | Automated tests and tamper demos (see [Testing](#testing)). |
| `.github/workflows/tests.yml` | Runs the tests on every push. |

## How the pipeline works

When a tag such as `v1.0.0` is pushed, `release.yml`:

1. **Verifies the tag signature.** It imports the trusted tag-signer public
   key from the repository variable `TRUSTED_TAG_SIGNER_KEY` into an empty,
   throwaway keyring and checks the tag's signature with gpg (the same check
   `git verify-tag` does). It also checks that the
   signature came from exactly that key's fingerprint and that the checked-out
   commit is the one the tag points to. Unsigned, lightweight, or wrongly
   signed tags stop the workflow, so nothing is published.
2. **Builds the artifacts from the tagged commit**: `hello.exe` (Windows,
   cross-compiled with MinGW-w64, statically linked) and `hello-linux-x86_64`.
3. **Computes `SHA256SUMS`** listing the SHA-256 hash of each artifact.
4. **Signs `SHA256SUMS`** with the release private key from the
   `RELEASE_SIGNING_KEY` secret, producing the ASCII-armored detached
   signature `SHA256SUMS.asc`.
5. **Publishes a GitHub release** with `hello.exe`, `hello-linux-x86_64`,
   `SHA256SUMS`, and `SHA256SUMS.asc`.

### Why the trusted key is a repository variable

The public key used to check the tag is **not** read from a file in the
tagged commit. If it were, anyone able to push a commit could replace the key
with their own and sign a malicious tag with it. Repository variables can
only be changed by repository admins, outside the code being verified.

### Why two keys

- The **tag-signing key** is the developer's personal key. Its private half
  stays on the developer's machine.
- The **release-signing key** is a dedicated key used only by CI. Its private
  half is stored as an encrypted GitHub Actions secret, so a leak of the CI
  key does not expose the developer's personal key (and vice versa).

## Key fingerprints


| Key | Fingerprint |
|-----|-------------|
| Tag signer | `8F0C 372F 19C3 9220 2E46  8B46 C7F8 2FFC 640D 7642` |
| Release signer | `B948 D179 0609 CE44 12CC  4D98 CF13 81A9 5D26 2529` |

---

## One-time setup (maintainer)

Commands below work in **Git Bash** on Windows (it ships with `gpg`) or any
Linux/macOS shell. If you use Gpg4win instead, point Git at it with
`git config --global gpg.program "C:/Program Files (x86)/GnuPG/bin/gpg.exe"`.

### 1. Create the tag-signing key and configure Git

```sh
gpg --full-generate-key            # choose ECC (ed25519) or RSA 4096, set a passphrase
gpg --list-secret-keys --keyid-format=long
git config --global user.signingkey <TAG_SIGNER_FINGERPRINT>
git config --global tag.gpgSign true   # optional: always sign annotated tags
```

The key's email should match your Git `user.email`. Upload the public key to
GitHub (Settings > SSH and GPG keys) so tags show as "Verified".

### 2. Create the release-signing key (used only by CI)

```sh
gpg --batch --passphrase "" --quick-gen-key "352 Final Project Release Signing" ed25519 sign 2y
gpg --fingerprint "352 Final Project Release Signing"
```

### 3. Store keys in GitHub

Repository > Settings > Secrets and variables > Actions:

| Kind | Name | Value |
|------|------|-------|
| Secret | `RELEASE_SIGNING_KEY` | Output of `gpg --armor --export-secret-keys <RELEASE_KEY_FINGERPRINT>` |
| Secret | `RELEASE_SIGNING_PASSPHRASE` | Optional. Only needed if the release key has a passphrase; skip it otherwise |
| Variable | `TRUSTED_TAG_SIGNER_KEY` | Output of `gpg --armor --export <TAG_SIGNER_FINGERPRINT>` |
| Variable | `TRUSTED_TAG_SIGNER_FPR` | `<TAG_SIGNER_FINGERPRINT>` (optional extra pin) |

Never write the exported private key to a file inside this repository. Pipe
it to the clipboard instead, e.g. `gpg --armor --export-secret-keys <FPR> | clip`
in Git Bash on Windows.

### 4. Commit the public keys for users

```sh
gpg --armor --export <RELEASE_KEY_FINGERPRINT> > keys/release-signing-key.asc
gpg --armor --export <TAG_SIGNER_FINGERPRINT>  > keys/tag-signer-key.asc
git add keys/ && git commit -m "Add public keys" && git push
```

## Making a release (command line)

```sh
git switch main && git pull
git tag -s v1.0.0 -m "Release v1.0.0"   # -s = annotated + GPG signed
git tag -v v1.0.0                       # check the signature locally
git push origin v1.0.0                  # triggers the release workflow
```

Watch the run under the repository's **Actions** tab. When it finishes, the
release appears under **Releases** with all four assets.

---

## Verifying a release (users)

Download the executable, `SHA256SUMS`, and `SHA256SUMS.asc` from the release
page into one folder. The quick way, from a clone of this repo (Git Bash,
Linux or macOS):

```sh
scripts/verify-release.sh path/to/download-folder
```

It runs both checks below and prints `PASS` or `FAIL`. To do it by hand:

### 1. Import the release public key and check its fingerprint

```sh
curl -LO https://raw.githubusercontent.com/M-Kwatcher/352-final-project/main/keys/release-signing-key.asc
gpg --import release-signing-key.asc
gpg --fingerprint "352 Final Project Release Signing"
```

Compare the fingerprint with the **Release signer** fingerprint above.

### 2. Verify authenticity: the checksum file was signed by the release key

```sh
gpg --verify SHA256SUMS.asc SHA256SUMS
```

You should see `Good signature from "352 Final Project Release Signing"` and
the expected fingerprint. A `BAD signature` means `SHA256SUMS` was altered;
do not use the download. (A "not certified with a trusted signature" warning
just means you have not personally signed the key; the fingerprint check in
step 1 is what establishes trust.)

### 3. Verify integrity: the executable matches the signed checksum

Linux / macOS / Git Bash:

```sh
sha256sum --ignore-missing -c SHA256SUMS
# hello.exe: OK
```

Windows PowerShell:

```powershell
(Get-FileHash .\hello.exe -Algorithm SHA256).Hash.ToLower()
Select-String hello.exe .\SHA256SUMS
```

The two hashes must be identical.

Because the signature in step 2 covers `SHA256SUMS`, and `SHA256SUMS` covers
the executable, passing both steps proves the executable is exactly what the
release key signed.

### Optional: verify the source tag

```sh
gpg --import keys/tag-signer-key.asc
git fetch --tags
git tag -v v1.0.0
```

## Testing

Run everything locally (Git Bash on Windows, Linux or macOS; needs `git`,
`gpg`, `g++`, `sha256sum`):

```sh
bash tests/run-all.sh
```

The same tests run on GitHub on every push (`.github/workflows/tests.yml`).
All tests use throwaway keys created on the fly, never the real ones.

### `tests/test-tag-verification.sh` (requirement 3a)

Builds a temporary repo and runs `scripts/verify-tag.sh` against:

| Case | Expected |
|------|----------|
| Tag signed by the trusted key | accepted |
| Lightweight tag | rejected |
| Annotated tag without a signature | rejected |
| Tag signed by an attacker's key | rejected |
| Attacker's key swapped in as "trusted" | rejected by fingerprint pin |
| Valid signature copied onto a tag for a different commit (forgery) | rejected (BADSIG) |
| Signed tag that is not the checked-out commit | rejected |
| Trusted key not configured / tag missing | rejected |

### `tests/test-release-verification.sh` (requirements 3b-3d and 4)

Builds `hello` with the same commands as the release workflow, writes
`SHA256SUMS`, signs it, and checks `scripts/verify-release.sh`:

| Case | Expected |
|------|----------|
| Untouched release | passes |
| One byte of `hello.exe` changed | rejected (checksum mismatch) |
| Bytes appended to `hello.exe` | rejected (checksum mismatch) |
| `hello.exe` changed **and** `SHA256SUMS` recomputed | rejected (bad signature) |
| `SHA256SUMS` re-signed with an attacker's key | rejected |
| Attacker's public key supplied | rejected by fingerprint check |
| `SHA256SUMS.asc` missing or corrupted | rejected |
| Only `hello.exe` downloaded | passes |

### Tamper demo on a real release

Downloads the published release from GitHub, shows the matching hash, changes
one byte of `hello.exe`, and shows that the hash no longer matches the signed
`SHA256SUMS`. It then shows that rewriting `SHA256SUMS` to match only breaks
the signature instead.

```sh
bash tests/tamper-demo.sh            # latest release
bash tests/tamper-demo.sh v1.0.1     # a specific tag
bash tests/tamper-demo.sh ./download # assets you already downloaded
```

Windows PowerShell version:

```powershell
powershell -ExecutionPolicy Bypass -File tests\tamper-demo.ps1
powershell -ExecutionPolicy Bypass -File tests\tamper-demo.ps1 -Tag v1.0.1
```

### Checksum check (with optional modification)

`tests/checksum-check.sh` downloads a release's `hello.exe` and `SHA256SUMS`,
computes the SHA-256 of `hello.exe`, and shows whether it matches. No private
key is needed. `--modify` appends text to a copy of `hello.exe` first.

```sh
bash tests/checksum-check.sh                     # latest release: MATCH
bash tests/checksum-check.sh -t v1.0.2           # a specific release
bash tests/checksum-check.sh --modify "any text" # MISMATCH
bash tests/checksum-check.sh -d ./download       # files already downloaded
```

### Presentation walkthrough

`tests/presentation-demo.sh` goes through the project checklist in order,
pausing between steps and printing which GitHub page to open for the parts
that happen in the browser (Actions log, Secrets page, Releases page):

```sh
bash tests/presentation-demo.sh v1.0.2             # creates, pushes and demos a new tag
bash tests/presentation-demo.sh v1.0.1 --existing  # replays an existing release
```

### End-to-end checks in CI

- The release workflow's last step downloads the release it just published
  and runs `scripts/verify-release.sh` on it.
- `tests.yml` runs the tamper demo (bash on Ubuntu, PowerShell on Windows)
  against the latest published release and runs `hello.exe` on Windows.
- To see the workflow refuse an untrusted tag, push an unsigned one:
  `git tag v0.0.1-unsigned && git push origin v0.0.1-unsigned`. The run
  fails at "Verify tag signature" and no release is created. Delete it after
  with `git push --delete origin v0.0.1-unsigned && git tag -d v0.0.1-unsigned`.

### Known limitation

The workflow file and `scripts/verify-tag.sh` come from the tagged commit, so
someone with push access could edit them in a commit to skip the check. Two
GitHub settings close this gap: a **tag ruleset** (Settings > Rules) that
limits who can create `v*` tags, and a **branch ruleset** requiring reviews
on `main`.

## Building locally

```sh
g++ -std=c++17 -O2 hello.cpp -o hello
./hello
```
