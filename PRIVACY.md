# Privacy

Rift makes firewall decisions on the Mac. It has no analytics, advertising
code, or telemetry. It doesn't read packet contents, doesn't upload
diagnostics, and doesn't send destination IP addresses to any service.

Rift connects to the internet only for these reasons:

- A daily update check, described in [Update checks](#update-checks)
- Blocklists and rule groups you subscribe to, described in
  [Subscriptions](#subscriptions)
- Map imagery from Apple Maps, described in [Map](#map)

This page describes Rift 0.5.0.

## Data stored on the Mac

### Configuration

The app stores your rules, profiles, groups, blocklists, notes, and settings in
its own container. Rules include the code identity or path of each app.

The filter stores only the compiled policy, a backup copy, expiry records, and
recovery state, in a root-owned folder. It doesn't store connection history.

### Connection history

Setup offers to keep connection history for 7 days. You can turn it off in
setup or in **Settings › History**.

With history off, Rift saves no connections. It keeps up to 10 recent
connections in memory for 5 minutes while the Map is visible, or 5 while only
the menu bar menu is open, and clears them when these views close.

With history on, Rift keeps connections until either limit in **Settings ›
History** is reached:

| Limit | Range | Default |
|---|---|---|
| Connections | 1,000 to 200,000 | 50,000 |
| Days | 1 day to 1 year | 30 days, or 7 when turned on in setup |

Each entry includes the decision, the destination, byte totals when macOS
reports them, the process ID, and the path of the program. The path can
contain your account name. A JSON history export includes these fields.
Diagnostics don't.

Turning history off keeps existing entries. To delete them, choose **Clear
History**.

Rule-use counters are stored separately from history and recorded only while
history is on. You can clear them separately.

### Other data

- **Lock state.** Whether the configuration is locked is saved in the app's
  preferences. Unlocking uses the macOS Touch ID or password prompt. Rift never
  sees your fingerprint or password.
- **App icons.** Rift reads app names and icons from apps installed on the Mac.
  It shows an icon only when the app's code signature matches. Icons stay in
  memory and aren't saved or exported.
- **Your location on the Map.** If you place this Mac on the Map, Rift saves
  the location rounded to 0.25°. Rift doesn't look up your location or use
  Location Services. To remove it, choose **Clear My Location** in the Map's
  **My Location** menu.
- **Hidden apps.** Connections from apps you hide for privacy don't appear in
  history or totals.

Notifications, prompts, history, logs and diagnostics never include full URLs
or packet contents. Notifications include server names only if you
turn on **Show server names** in **Settings › Alerts**.

## Map

The Map uses Apple Maps for imagery and labels. Apple Maps contacts Apple while
the Map is visible and when you pan or zoom. Rift doesn't send Apple any
addresses, hostnames, apps, rules, decisions, or history.

To draw routes, Rift looks up each destination's country in a table bundled
with the app, on the Mac. It then estimates a path from your location to that
country over the bundled cable map. Countries and paths are shown only while
the Map is open and aren't saved. They can be wrong for VPNs, relays, and
content delivery networks.

## Switching profiles by network

**Settings › Networks** is off by default. When you turn it on, Rift remembers
the networks the Mac joins, on this Mac only, so you can choose a profile for
each. It recognizes a network by its router's address.

If you also turn on **Recognize Wi-Fi networks by name**, macOS asks whether
Rift can use Location Services, because macOS requires that permission to read
Wi-Fi names. Rift reads only the network name.

## Subscriptions

Rift downloads a blocklist or rule group only from an address you enter. It
suggests no lists and adds no subscriptions by itself.

- **Blocklists.** Subscribe in **Settings › Profiles & Blocklists**. Rift downloads the
  list, then checks for a new version while it's running: every hour, day, or
  week, or only when you choose **Update Now** or **Update All
  Subscriptions**. The default is daily.
- **Rule groups.** Subscribe with **Subscribe to Rule Group…** on the Rules
  page. Rift downloads the `.lsrules` file and shows what it would add. It adds
  nothing until you confirm. It checks for updates on the same schedule as a
  blocklist. By default, Allow rules that arrive in an update stay off until
  you turn them on.

Rift downloads only over HTTPS. It sends no cookies or details about the Mac
and identifies itself as "Rift". The server sees your IP address and the time
of each check. Removing the subscription stops the checks.

## Connection explanations

Alerts and the Map inspector describe common macOS services using notes built
into Rift.

For apps signed with a Developer ID or from the Mac App Store, they also show
the app's Internet Access Policy, if the developer includes one. Rift reads it
from the app on disk, uses it only if the app's signature covers it, and keeps
it in memory only.

If history has been on for at least a day, an alert can say that this is the
first time an app has connected to a domain. This comes from your history on
the Mac.

**Search the Web** opens your browser with a DuckDuckGo search for the app's
identifier and the destination. The search happens only when you click it.

## Update checks

Once a day, Rift downloads a small update feed from GitHub. GitHub sees your IP
address and Rift's version. Rift sends no connections, rules, history, or
details about the Mac.

To stop the daily check, turn off **Check for updates automatically** in
**Settings › General**. **Check for Updates…** in the Rift menu still works.

Rift installs an update only if it's signed with Rift's update key and by the
same Apple Developer ID team as the installed copy. Every release is notarized
by Apple.

## Exports

| Export | Includes | Excludes |
|---|---|---|
| Configuration archive | Rules, profiles, groups, blocklists, subscription addresses, alert settings, **Settings › Networks** (network names and router addresses) | History, counters, machine identifiers, signing material |
| Rules or `.lsrules` file | App identifiers or paths, destinations, notes | Everything else |
| Diagnostics | Counts and redacted state. Optional recent activity and rule summaries use pseudonyms that are only consistent within one file. | Readable destinations, paths, and rule contents |

Rift creates diagnostics only when you ask. It shows their contents first and
never uploads them.

`riftctl` can show status and profiles and save diagnostics. It can export
history only if you turn on **Allow access from Terminal** in **Settings ›
Advanced**, because any app running as you can run `riftctl`.

Review exported files before you share them. Don't post connection data or
Apple signing credentials in a public issue.

## Removing Rift

Uninstalling the network filter keeps your configuration and history. Clear
them separately.

If you delete the app without uninstalling the filter first, the filter and its
last policy can stay active. See
[Recover from a problem](docs/release/runtime-limitations.md#recover-from-a-problem).
