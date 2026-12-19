# Contributing

## Set up

Use Xcode 27.2 or later. Rift uses Swift 6 with strict concurrency checking.

Before you open a pull request, run:

```sh
./Scripts/release-local-audit.sh
```

The audit runs the package tests, builds an unsigned Release copy, and checks
the source tree. GitHub Actions runs the unsigned build on `main`.

To check interface changes without the filter, use the
[UI fixtures](docs/testing/ui-fixtures.md).

## Rules for changes

- Keep each production Swift file under 500 lines.
- Follow the existing formatting.
- Add tests with fixed size limits for parsers and state machines.
- Don't add packet capture, remote IP lookups, blocklist downloads over HTTP,
  broad signing requirements, or unbounded buffers.
- Keep map data bundled. To rebuild it, run `Scripts/build-network-data.sh`.

## Signed builds

To test the network filter, you need an Apple Developer Program team with the
Network Extension entitlement. See [Build and sign Rift](docs/release/build-signing.md).

Don't commit Team IDs, signing identities, profiles, certificates, notarization
credentials, or secrets.
