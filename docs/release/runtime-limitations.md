# How Rift filters, and its limits

This page describes what the signed Rift filters, what it doesn't, and how to
recover from a problem. A build you make from source without signing can't
filter.

## Requirements

- Apple silicon Mac
- macOS 15 or later
- The signed Rift app in `/Applications`, with its system extension and network
  filter approved

Rift doesn't support Intel Macs or remote administration.

## What Rift filters

Rift filters new TCP and UDP connections through the macOS content filter. It
doesn't filter other IP traffic, such as ICMP (`ping`), in any mode. It doesn't
read packet contents or full URLs.

A connection that is already open can stay open after a rule changes, until the
app or macOS opens a new one.

### Hosts and domains

- A host in a rule matches that exact name.
- A domain rule, shown as `*.name`, also matches every name under it.
- Rift doesn't allow a domain rule for a suffix that anyone can register
  names under, such as `co.uk`. It checks this against its bundled copy of the
  Public Suffix List.
- When two domain rules match, the more specific one applies.

### Priority and blocklists

- A rule marked High priority applies before every normal rule.
- A blocklist applies before every rule, including High priority rules. The
  only exception is a High priority Allow rule for one app to exact
  destinations.
- A rule can list up to 16 ports or port ranges.

### Accounts

- Rules apply to your account and to processes running as root.
- Blocklists apply to every account on the Mac.
- Connections from other accounts, and connections whose owner Rift can't
  determine, are allowed unless a blocklist covers them.

### Incoming connections

An incoming rule's destination is the service on this Mac: its address and
port. Two conditions describe the remote computer instead: a blocklist's
addresses, and **Local network**, which matches only when the remote computer
is on a network this Mac is connected to directly.

Because an incoming rule can't name the remote computer, Rift doesn't create an
Allow rule that overrides a blocklist for an incoming connection. To allow one,
turn off the blocklist entry.

## Alerts

In Ask Me mode, an alert that nobody answers allows its connection after 30
seconds for TCP and 8 seconds for UDP. To change this, go to **Settings ›
Alerts** and set:

- **Wait for an answer**: 15 seconds to 2 minutes
- **If I don’t answer**: **Allow the connection** or **Block the connection**

The filter enforces both settings. With **Block the connection** selected, the
filter also blocks a connection that needs an answer while Rift isn't open,
without waiting.

- UDP connections never wait longer than 8 seconds.
- The wait is limited to 2 minutes because how long macOS keeps a paused
  connection hasn't been measured.
- Before login, or while another account is in front, nobody can answer an
  alert, so connections that would ask are allowed. App rules and Block Unless
  Allowed still apply to your account and to root.

A filter older than protocol 1.4 uses a fixed wait. For those, Rift blocks by
answering just before the wait ends, which works only while Rift is open.

## When Rift has no valid policy

If the filter has no valid policy, it allows connections instead of blocking
them. This also happens when it can't save or read its policy. The Status page
shows a policy as enforced only after the filter confirms it.

## Profiles and riftctl

`riftctl profiles activate` doesn't make a change that weakens protection or
that Rift would ask you to confirm. This includes:

- Switching to a weaker mode, Pause Rules, or Block Unless Allowed
- Switching to a profile that turns off Block rules or turns on Allow rules

Make these changes in Rift.

## Blocklist formats

Rift reads these formats:

| Format | Matches |
|---|---|
| Hosts file | The exact names listed |
| Plain name | The name and every name under it |
| `*.name` | The name and every name under it |
| `\|\|name^` (Adblock) | The name and every name under it |

A suffix that anyone can register names under matches only itself.

Rift skips Adblock rules it can't apply as written: exceptions, element hiding,
and rules with paths, wildcards or options. Lists imported before Rift
supported subdomains match exact names until you import them again.

## Redundant rules

Rift lists a rule as Redundant only when deleting it can't change a decision:
another rule with the same action matches everything it matches, and no rule
with a different action matches the same connections. Some rules that aren't
needed aren't listed.

## Activity and history

With saved history off, Rift keeps up to 10 connections for 5 minutes while
the Map is visible, or 5 while only the menu-bar panel is open. It stops
collecting when these views are hidden or closed. Rules apply either way.

History can have gaps after the filter restarts, after a storage error, or when
Rift can't save activity. Byte totals in those periods are shown as lower
bounds. When Rift has no measurement, it shows the value as unavailable, not
as zero.

History stays on the Mac. Diagnostics are redacted and are never uploaded.

## Map

For each public destination, and for the remote computer of an incoming
connection, Rift looks up the country in a table bundled with the app. It then
estimates which undersea cables the connection uses. It never sends addresses
to a lookup service.

The Map shows estimates:

- The country can be wrong for VPNs, relays and content delivery networks.
- Solid cable lines come from OpenStreetMap, which doesn't include every cable.
  Dashed lines are sea routes between cable landing points.
- Rift can't see the path a connection actually takes.
- Local, private and unknown destinations aren't shown. Blocked connections
  show a marker without a path.

Apple Maps provides the map imagery. Rift doesn't send Apple any addresses,
hostnames, apps or decisions.

## Recover from a problem

### The filter needs attention

Open Rift and use the control on the Status page to retry the installation or
open the relevant macOS settings. Don't delete Rift while its filter is
active.

### Remove Rift

In **Settings › Advanced**, choose **Uninstall Network Filter…**. Rift first switches the filter to allow
everything and confirms the change, then asks macOS to remove the extension. If
Rift can't confirm the first step, it leaves the extension installed and shows
an error.

To check that the extension is gone, run:

```sh
systemextensionsctl list
```

### Damaged configuration

To restore an earlier configuration, go to **Settings › Advanced**, choose
**Import Configuration…**, and select an archive you exported. Rift keeps the
current configuration until the restore finishes.

If you have no archive, go to **Settings › Advanced** and choose **Reset
Configuration…**. This option appears only while the configuration database is
damaged. It keeps the filter installed, saves a private copy of the damaged
configuration, deletes your rules, profiles, groups and blocklists, and starts
in Allow and Watch. All connections are allowed until the reset finishes.

### Report a problem

Keep the affected files. Don't post connection data or rules publicly. Follow
the [security policy](../../SECURITY.md).
