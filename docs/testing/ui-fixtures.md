# UI fixtures

Rift's preview fixtures are compiled only in Debug builds. They use fixed sample
data and never connect to the system extension or change the Mac. Build the
`Rift-Dev` scheme, then launch the app with `--ui-fixture`:

```sh
open -n .build/DerivedData/Build/Products/Debug/Rift.app --args --ui-fixture
```

Add `--ui-fixture-state <state>` to review a specific state:

- `live`
- `empty`
- `burst` (streams four new connections a second, for profiling)
- `denied`
- `unresolved`
- `missing-origin`
- `rules-failure`
- `health-setup`
- `alert-delivery-failure`

For example:

```sh
open -n .build/DerivedData/Build/Products/Debug/Rift.app --args \
  --ui-fixture-state missing-origin --ui-fixture
```

Use `--ui-fixture --ui-fixture-status-menu` to render the menu-bar dashboard in
a Debug window without changing the real macOS status area.

Other preview options:

- `--ui-fixture-page rules` or `--ui-fixture-page status` opens that page.
- `--ui-fixture-table` opens the Map page with the connection table expanded.
- `--ui-fixture-select` selects a connection, which opens the inspector.
- `--ui-fixture-alert` shows a connection alert for a sample request.
- `--ui-fixture-settings` opens the Settings window.
- `--ui-fixture-dark` uses the dark appearance.
- `--ui-fixture-float` keeps preview windows above other apps without taking
  focus, so screenshots of the map render.
- `--ui-fixture-monitor` opens preview windows on the external display instead
  of the main one. With `--ui-fixture-float`, they float there, and without an
  external display they don't float at all.
- `--ui-fixture-min-size` shrinks preview windows to the minimum size.
- `--ui-fixture-hide` hides the app a few seconds after launch, to measure
  background cost.
- `--ui-fixture-alert-panel` shows the real alert panel with a 30 second
  deadline, and `--ui-fixture-alert-queue` shows it with two more waiting.
- `--ui-fixture-apply-rule block` blocks the first connection through the real
  action path, `undo` also undoes it, and `chooser` stops at the scope chooser.
- `--ui-fixture-country <code>` starts the Map narrowed to one country, such as
  `JP`, as if its marker was clicked.
- `--ui-fixture-past` starts the Map on the previous time range.
- `--ui-fixture-rule-editor` opens the rule editor on the Rules page.
- `--ui-fixture-status <state>` shows one status on Status, the menu-bar panel
  and the Map instead of Preview. The states are `cannot-filter`, `unreadable`,
  `setup`, `installing`, `approval`, `off`, `problem`, `connecting`,
  `unreachable`, `allowing`, `at-risk`, `not-current`, `waiting`, `watch`,
  `ask`, `block`, `paused` and `setup-question`, which also shows the last step
  of setup.

## Rules page

These options work with `--ui-fixture-page rules`:

- `--ui-fixture-rules <set>` chooses the rules. `everyday` is the default and has
  a rule in every state and a blocklist with 1,240 servers, `many` has 5,000
  rules, `few` has only the rules the other previews use, and `none` has no
  rules.
- `--ui-fixture-show <filter>` starts with a filter. The filters are `allow`,
  `block`, `temporary`, `needsReview`, `active`, `expired`, `incoming`, `ask`,
  `notify`, `hide`, `recentlyChanged`, `recentlyUsed`, `unused` and `redundant`.
- `--ui-fixture-search <text>` starts with a search.
- `--ui-fixture-rules-for <app>` lists the rules that can apply to an app, such
  as `Slack`.
- `--ui-fixture-collection <kind>` selects the first `profile`, `group` or
  `blocklist` in the sidebar.
- `--ui-fixture-precedence` sorts by precedence.
- `--ui-fixture-select-rules <count>` selects the first rules in the list.
- `--ui-fixture-delete-rules` asks whether to delete the selected rules.
- `--ui-fixture-columns all` shows every column, and `default` goes back to the
  columns shown at first. The choice stays for the next launch.
- `--ui-fixture-hide-inspector` hides the inspector.

Commands that change rules do nothing in the preview.

To check that a long list stays fast, open 5,000 rules, sort, filter and scroll:

```sh
open -n .build/DerivedData/Build/Products/Debug/Rift.app --args \
  --ui-fixture-page rules --ui-fixture-rules many --ui-fixture
```

The app logs how long it takes to load the rules, and to work out the rows each
time you sort, filter or search. Read the times with:

```sh
/usr/bin/log show --last 5m --info --predicate 'category == "rules-table"'
```

A Debug build on an Apple silicon Mac loads 5,000 rules in about 0.3 seconds,
off the main thread. It works out the rows in under 30 ms, and shows them in
about 0.1 seconds.

## Launch arguments

macOS reads launch arguments as `-key value` pairs, and treats a leftover word
as a document to open, which stops the window from appearing. Put options that
take a value first, for example:

```sh
open -n .build/DerivedData/Build/Products/Debug/Rift.app --args \
  -ApplePersistenceIgnoreState YES --ui-fixture-state burst --ui-fixture --ui-fixture-dark
```

`-ApplePersistenceIgnoreState YES` stops macOS from restoring a previous
preview's window state.

The Release verifier rejects fixture flags and their canaries in distributable
products.
