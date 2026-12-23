# Rift

Rift is an open-source network firewall for Apple silicon Macs. It shows which
apps connect to which servers, lets you allow or block them, and shows each
connection's likely route over undersea cables on a map.

![Rift in dark mode: the Map page traces connections from San Francisco to Europe above a table of apps and decisions, the Rules page sits behind it, and a connection alert asks whether Slack may connect to wss-primary.slack.com](docs/images/overview.webp)

> **Early release.** Rift 0.5.0 passed live filtering tests on one Mac.
> Clean-install, update, fault, and long-running tests aren't done, and Rift
> hasn't had an independent security review.

## Features

- **Modes:** Ask Me, Allow and Watch, Block Unless Allowed, and Pause Rules.
- **Rules** for apps, servers, and domains, in one table.
- **Groups and profiles.** Profiles can switch by network.
- **Blocklists** that you import or subscribe to.
- **`.lsrules` files.** Import them, export selected rules as one, or subscribe
  to a rule group.
- **Connection alerts** in Ask Me mode. An answer creates a rule for the domain
  by default. In an alert with a warning, such as for an unsigned app, Return
  blocks the connection.
- **Internet Access Policy.** If an app includes one, alerts and the Map show
  what its developer says each connection is for.
- **Map** of connections with a timeline and a searchable table. Routes are
  estimates.
- **Review** page with the apps that connected without a rule, and the alerts
  nobody answered.
- **Menu bar menu** with the mode, profile, recently blocked connections, and
  temporary rules. You can allow a blocked connection for 5 minutes.
- **Lock Configuration** (⌘L). Changes need Touch ID or your login password.
- **`riftctl`**, a command-line tool at `Rift.app/Contents/Helpers/riftctl`.
- **Automatic updates**, signed and notarized.

## Requirements

- Apple silicon Mac
- macOS 15 or later

## Install

1. Download the `.zip` from the
   [latest release](https://github.com/kewonit/rift/releases/latest) and open it.
2. Move Rift to the Applications folder and open it from there. macOS runs
   Rift's filter only from the Applications folder.
3. Approve the system extension and network filter when macOS asks.

Rift checks GitHub for updates once a day. Turn this off in Settings › General.

## Privacy

- Rift doesn't read packet contents or full URLs, has no analytics, and doesn't
  upload diagnostics.
- Connection history stays on the Mac.
- The Map looks up each connection's country in a table bundled with the app.
  Apple Maps provides the map imagery and gets no connection details.
- The daily update check sends nothing about your connections, rules, or Mac.

Read the [privacy notice](PRIVACY.md) for details.

## Safety

If Rift has no valid policy, it allows connections instead of blocking them.
Before you rely on Rift, read
[how Rift filters, and its limits](docs/release/runtime-limitations.md). It also
explains how to remove Rift.

## Build from source

Requires Xcode 27.2 or later.

```sh
./Scripts/test-nonfiltering.sh
```

This command runs the package tests and builds an unsigned Release copy. An
unsigned copy runs the interface but can't filter. To build a copy that
filters, you need an Apple Developer Program team. See
[Build and sign Rift](docs/release/build-signing.md).

Run `./Scripts/release-local-audit.sh` before you open a pull request.

## Documentation

- [Changelog](CHANGELOG.md)
- [Privacy notice](PRIVACY.md)
- [Threat model](docs/security/threat-model.md)
- [How Rift filters, and its limits](docs/release/runtime-limitations.md)
- [Build and sign Rift](docs/release/build-signing.md)
- [UI fixtures](docs/testing/ui-fixtures.md)
- [Third-party notices](THIRD_PARTY_NOTICES.md) and
  [SBOM](docs/release/sbom.spdx.json)

## Contributing

Read the [contribution guide](CONTRIBUTING.md). Report vulnerabilities
privately as described in the [security policy](SECURITY.md).

## License

[Apache License 2.0](LICENSE)
