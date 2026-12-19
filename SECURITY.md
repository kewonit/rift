# Security policy

## Report a vulnerability

Report vulnerabilities through GitHub's
[private vulnerability reporting](https://github.com/kewonit/rift/security/advisories/new).
Don't open a public issue.

Include:

- The Rift version and macOS build
- Steps to reproduce, with private details removed
- Whether the network filter was on

Don't include connection data, rules, signing keys, provisioning profiles, or
notarization credentials.

Rift has no bug bounty and no response-time commitment.

## Supported versions

Only the latest release gets security fixes. Fixes ship in the next release.

## Scope

- If the filter has no valid policy, it allows connections.
- Rift doesn't protect against a process with root access.
- Code running as you that escapes the sandbox can change the app's
  configuration. It can't write the filter's root-owned policy files.

For details, see the [threat model](docs/security/threat-model.md).
