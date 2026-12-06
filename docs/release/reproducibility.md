# Reproducibility and symbols

The maintained local lane builds an unsigned Apple silicon product. The
reference environment, recorded on 2026-12-06, uses macOS 27.0.1 (`26A434`),
Xcode 27.2 (`27B52`), and Apple Swift 6.4.2; GitHub Actions uses the same
Xcode. The signed Rift 0.5.0 download was built with it on 2026-12-06. Older
Swift toolchains copy string catalogs into Swift packages without compiling
them, so package tests that check plural text fail there. The deployment
target is macOS 15.
All three shipped executables contain only `arm64`.

Run from a clean source checkout:

```sh
./Scripts/release-local-audit.sh
```

The script validates source and release metadata, runs all package suites, builds
with signing disabled, and inspects
`.build/DerivedData/Build/Products/Release`. The SHA-256 hash of the workspace
dependency lock is
`8a862ae10e2744d0e5dd6fea4ea9912546b7928e975cf353a67444dc5deb895c` for
Rift 0.5.0. Dependency revisions also appear in the SPDX SBOM
and third-party notices.

## Keep symbol bundles

The Release build emits these symbol bundles:

- `Rift.app.dSYM`
- `io.rift.firewall.filter.systemextension.dSYM`
- `riftctl.dSYM`

Product verification requires each `arm64` DWARF UUID to match its
corresponding binary. Retain the three symbol bundles privately with the exact
source revision and published artifact hashes. Symbols contain debugging
information and are not bundled with the user download.

## Understand reproducibility limits

Canonical policy artifacts and their cross-architecture golden fixtures are
deterministic. Whole Xcode products are not promised to be byte-for-byte
reproducible across different SDK and toolchain paths. Developer ID signatures,
secure timestamps, and notarization tickets are intentionally nondeterministic.
A binary release must instead be traceable to a source tag, dependency lock,
toolchain record, matching dSYMs, entitlements, designated requirements, and
published SHA-256 hashes.
