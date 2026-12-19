# Threat model

This page describes what Rift trusts, what it doesn't, and how it protects its
policy.

## Components

| Component | Runs as | Owns |
|---|---|---|
| Rift app | You, sandboxed | `config.sqlite`, `history.sqlite`, configuration backups |
| Filter (system extension) | root | The compiled policy, its backup copy, expiry records, ownership state |
| `riftctl` | You | Nothing. It talks to the filter and the app. |

The app and the filter don't share files. The app sends the policy to the
filter over XPC, and the filter saves it in its own root-owned folder.

## Untrusted input

Rift treats these as untrusted:

- Connection metadata from the network
- The code identity of the process behind a connection
- Blocklist, `.lsrules`, and configuration archive files
- XPC messages
- SQLite files
- Requests from other user accounts

## Controls

### XPC

- The filter accepts connections only from the Rift app and `riftctl`, checked
  by signing identifier and Team ID. It doesn't identify clients by process ID.
- It checks the caller's user ID and login session from the audit token.
- Only one app instance controls the filter at a time.
- Each role, app or CLI, has its own set of allowed requests.
- Both sides agree on a protocol version before they exchange data.
- Messages have size and count limits.

### Policy updates

- Each policy update names its owner, its version number, and its hash. The
  filter rejects an update that doesn't match. The hash detects damage. It
  doesn't protect against root.
- `riftctl` sends configuration archives in pieces of 256 KiB or less, with
  total size, time, and concurrency limits.

### Files

- The filter uses fixed file paths and doesn't follow symbolic links.
- Folders have mode `0700` and files `0600`.
- The filter replaces files atomically, keeps two copies of the policy, and
  checks each one when it reads it. If ownership is unclear, it refuses
  changes.
- If the app's configuration is damaged, Rift doesn't replace it or rebuild it
  from the filter's copy. You choose to restore or reset it.
- If history is damaged, Rift moves it to a private folder and starts a new
  history.

### Connection handling

- While handling a connection, the filter doesn't read files, query a
  database, use DNS or the network, or check signatures. If it lacks
  information, it follows the documented fallback, which allows the connection.
- Connections from apps you hide for privacy never enter the filter's buffers,
  history, diagnostics, or counters. A notification for one uses a separate,
  short-lived queue.
- Notifications don't include destinations unless you turn on **Show
  destination details** in **Settings › Alerts**.

### Data

Rift has no analytics, telemetry, packet capture, or remote IP lookup, and it
subscribes to no list by default. Archives, lists, queues, history, and
displayed text have size limits.

### Uninstall

Uninstall happens in two steps. Rift first saves a state that allows all
connections, deletes the filter's policy files, and checks that they're gone.
Only then does it ask macOS to remove the extension. If a step fails, you can
retry it.

### Updates

Rift checks a Sparkle feed on GitHub. It installs an update only if:

- The archive has an EdDSA signature from Rift's update key. Sparkle checks it
  before it extracts the archive.
- The new app has a Developer ID signature from the same team as the installed
  copy.

Releases are notarized, but the updater doesn't check notarization. Access to
the GitHub repository alone isn't enough to ship code. The filter and
`riftctl` contain no update code. macOS replaces the filter when the new app
asks it to.

## Limits

- A process with root access can change the filter's policy files. Rift
  doesn't protect against root.
- Code running as you that escapes the sandbox can change the app's
  configuration database. The filter still accepts a policy only from the
  signed Rift app.
- Rift can't stop an administrator from turning it off.
- Someone with both Rift's update key and its Developer ID signing identity can
  ship an update. Both are kept on the maintainer's Mac, outside the repository
  and CI.
