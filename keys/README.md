# Public keys

Only **public** keys belong in this folder. Private keys must never be committed.

| File | Purpose |
|------|---------|
| `release-signing-key.asc` | Public half of the CI release key. Users import it to verify `SHA256SUMS.asc`. |
| `tag-signer-key.asc` | Public half of the developer key that signs `v*` tags. Users can import it to run `git verify-tag`. |

Export them with:

```sh
gpg --armor --export <RELEASE_KEY_FINGERPRINT>    > keys/release-signing-key.asc
gpg --armor --export <TAG_SIGNER_FINGERPRINT>     > keys/tag-signer-key.asc
```

The fingerprints are also listed in the top-level README so users can check
that the key they imported is the right one.
