# Build and sign Rift

This page covers building Rift, signing it for development, and publishing a
release.

## Build without signing

Run the following command:

```sh
./Scripts/test-nonfiltering.sh
```

The script runs the package tests, creates a Release build with signing turned
off, and checks the architecture and contents of each product. It needs no
Apple account. The build runs the interface but can't turn on the network
filter.

Rift builds for Apple silicon (`arm64`) only, with a deployment target of
macOS 15.

## Sign for development

To test the network filter, you need an Apple Developer Program team. A free
Personal Team can't sign the filter.

1. In the developer portal, create App IDs for `io.rift.firewall` and
   `io.rift.firewall.filter` with these capabilities:
   - App Groups
   - System Extension
   - Network Extensions
2. Create an App Group and assign it to both App IDs.
3. Sign the app and the extension with an Apple Development identity and
   matching development profiles. Use the `content-filter-provider`
   entitlement value for both.
4. If you use automatic signing, set `REGISTER_APP_GROUPS = YES`. Check that
   each embedded profile includes the App Group. If Xcode keeps an older
   profile, create new macOS App Development profiles for both App IDs and
   select them.
5. Copy the signed app to `/Applications` and open that copy.
6. Approve the system extension and the network filter when macOS asks.

Keep System Integrity Protection on. You don't need `systemextensionsctl`
developer mode. For details, see Apple's
[Network Extension development guide](https://developer.apple.com/forums/thread/725805).

The app and the extension communicate through a Mach service named
`group.io.rift.firewall.control.<version>.<build>`. The name must start with
the App Group identifier, without the Team ID in front. It includes the version
and build to avoid a
[registration issue during upgrades](https://developer.apple.com/forums/thread/779395)
(`FB17032197`).

## Sign a release

Rift is distributed as a Developer ID build on GitHub. Mac App Store
distribution isn't set up.

A release needs:

- A Team ID, supplied outside the source
- Developer ID profiles for `io.rift.firewall` and `io.rift.firewall.filter`
- The App Group, the Mach service, the Network Extension entitlement, and the
  hardened runtime

The command-line tool, `Contents/Helpers/riftctl`, has the identifier
`io.rift.firewall.cli`. It has no App Group, Network Extension, keychain,
database, or network entitlement.

When you sign by hand:

1. Sign `riftctl` and the system extension before the app, with timestamps.
2. Don't use `codesign --deep`.
3. Check the designated requirement and entitlements of all three products.
4. Notarize the release and staple the ticket.

## Publish an update

Installed copies of Rift use Sparkle to check
`https://github.com/kewonit/rift/releases/latest/download/appcast.xml` once a
day. They install a new version only if it has Rift's EdDSA update signature
and a Developer ID signature from the same team. When the new copy opens, it
replaces the system extension.

1. Increase `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in
   `Configuration/Base.xcconfig`. Sparkle compares `CURRENT_PROJECT_VERSION`,
   so it must always increase.
2. Add the release notes to `CHANGELOG.md` under a `## <version>` heading that
   matches `MARKETING_VERSION`. They become the GitHub release notes.
3. Merge to `main`, then run `Scripts/release.sh --publish`.

The script builds, signs, notarizes, staples, signs the archive for Sparkle,
and writes `appcast.xml`. It asks before it tags the version and creates the
GitHub release. Without `--publish`, it builds into `.build/release/` and
stops. To test an update before you publish it, use `--download-base` with a
local web server.

The script reads these from the Mac:

- The Developer ID identity and provisioning profiles
- The notary profile, `RIFT_NOTARY_PROFILE` (default `rift`)
- The Sparkle key, `RIFT_SPARKLE_ACCOUNT` (default `rift`)

None of them are in the repository. Back up the Sparkle key with Sparkle's
`generate_keys -x`. Without it, installed copies can't accept a new version.

## Keep symbols

A Release build creates three symbol bundles:

- `Rift.app.dSYM`
- `io.rift.firewall.filter.systemextension.dSYM`
- `riftctl.dSYM`

Keep them privately, with the source revision and the SHA-256 hash of each
published file. They aren't included in the download.

## Reproducibility

Rift 0.5.0 was built on macOS 27.0.1 (`26A434`) with Xcode 27.2 (`27B52`) and
Swift 6.4.2. GitHub Actions uses the same Xcode. Older Swift toolchains don't
compile string catalogs in Swift packages, so some package tests fail with
them.

Compiled policies are deterministic. Whole app builds aren't byte-for-byte
reproducible, and signatures, timestamps and notarization tickets differ on
every build. To trace a release to its source, use the source tag, the
dependency locks, the toolchain above, the symbol bundles, and the published
hashes.

## Dependencies

| Component | Version | License | Used for |
|---|---|---|---|
| GRDB.swift | 7.10.0 | MIT | The app's configuration and history databases |
| Swift Argument Parser | 1.8.2 | Apache-2.0 | `riftctl` arguments |
| Sparkle | 2.10.0 | MIT | Updates, in the app only |
| ip-location-db server-country | `6953822` | PDDL-1.0 | `ip-country.bin`, the Map's country lookup |
| OpenStreetMap undersea cables | Snapshot 2026-10-25 | ODbL-1.0 | Cable lines in `network-map.json` |
| Natural Earth admin-0 countries | 1:50m 5.1.1 | Public domain | `country-grid.bin`, country labels and land |

The three lockfiles pin every package to an exact revision.
`Scripts/release-local-audit.sh` checks that the lockfiles, the
[SBOM](sbom.spdx.json) and the [third-party notices](../../THIRD_PARTY_NOTICES.md)
list the same revisions. `Scripts/build-network-data.sh` rebuilds the map data
and checks each source against a pinned SHA-256 hash.

Before you change a dependency, review its license, its own dependencies, and
which products link it.
