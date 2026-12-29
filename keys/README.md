# Development signing key

`concat-dev.keystore` is the public development key used for the APKs built by
this port. It is not a production or store signing key.

- Format: PKCS12
- Key alias: `concat`
- Store password: `concat`
- Key password: `concat`
- Certificate: `CN=Concat, O=Concat`
- Certificate SHA-256:
  `3F:6C:4C:8D:D9:CA:A7:F6:49:5F:E0:7E:8D:0E:06:F0:44:FC:DA:6A:21:1C:5A:A3:F5:84:57:34:EE:C3:BC:F4`

The build script uses this key only when `CARGO_APK_RELEASE_KEYSTORE` and
`CARGO_APK_RELEASE_KEYSTORE_PASSWORD` are not already set. Supply your own
keystore through those variables for a private or production build.

`scripts/make-dev-keystore.sh --force` regenerates the file with the same
alias and password, but a regenerated key has a different certificate and
cannot update an installed build signed with this one.
