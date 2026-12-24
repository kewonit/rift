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
- `long-names` (long server names, an app in several countries, a mixed
  decision and more items to review)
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

Use `--ui-fixture --ui-fixture-status-menu` to show every item of the menu bar
menu as text in a window. Add `--ui-fixture-open-menu <menu>` to also open the
real menu over that window: `menu` for the whole menu, or `mode`, `profile`,
`blocked` or `temporary` for a submenu. `blocked/blocked` and
`temporary/temporary` open the menu of the first entry in those submenus.

Other preview options:

- `--ui-fixture-page <page>` opens `review`, `rules` or `status`.
- `--ui-fixture-table` opens the Map page with the connection table expanded.
- `--ui-fixture-select` selects a connection, which opens the inspector.
- `--ui-fixture-alert` shows a connection alert for a sample request in the main
  window.
- `--ui-fixture-settings` opens the Settings window.
- `--ui-fixture-settings-pane <pane>` opens it on `general`, `alerts`,
  `history`, `profiles`, `networks` or `advanced`.
- `--ui-fixture-locked` starts with the configuration locked. It doesn't change
  the saved setting.
- `--ui-fixture-menu-command <command>` runs a menu bar command, for the alert
  it shows: `pause`, `block`, `quit` or `allow`, which allows the newest
  blocked connection for 5 minutes.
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
- `--ui-fixture-alert-case <case>` changes the alert's connection. It works with
  each of the three alert options above. The cases are:
  - `first-contact`, `address` (no server name), `incoming`, `system` and
    `unidentified`.
  - `unsigned`, and `helper` (a signed app with an unsigned helper).
  - `international`, `lookalike` (a long name that starts like another one) and
    `long-domain`.
  - `developer` (the developer says what blocking breaks), `developer-long`, and
    `crowded` (`long-domain` with the longest developer text).
  - `profile` (a profile is active), `same-app` (the waiting connections are from
    one app) and `blocks` (the filter blocks when nobody answers).
- `--ui-fixture-alert-details` opens the alert's Details.
- `--ui-fixture-alert-screen-height <points>` fits the alert in a screen with
  that much usable height.
- `--ui-fixture-alert-minimize` presses the panel's minimize button.
- `--ui-fixture-alert-answer allow` or `block` presses that button. No rule is
  saved. To see the error for an answer that fails, add
  `--ui-fixture-state alert-delivery-failure`.
- `--ui-fixture-alert-active` draws the panel as if it had the keyboard, which
  shows its default button. It doesn't take the keyboard.
- `--ui-fixture-apply-rule block` blocks the first connection through the real
  action path, `undo` also undoes it, and `chooser` stops at the scope chooser.
- `--ui-fixture-country <code>` starts the Map narrowed to one country, such as
  `JP`, as if its marker was clicked.
- `--ui-fixture-group <grouping>` groups the connections by `app`, `server`,
  `domain` or `country`, or lists them one by one with `none`.
- `--ui-fixture-filter <filters>` starts with filters on, separated by commas:
  `blocked`, `allowed`, `outgoing`, `new` (New Today) and `month` (last 30 days).
- `--ui-fixture-search <text>` starts with text in the search field.
- `--ui-fixture-all-columns` shows the Count, Rule and First Seen columns.
- `--ui-fixture-select-count <number>` selects that many rows from the top, on
  the Map or Review page.
- `--ui-fixture-decide ask` opens the confirmation for blocking the selected
  rows, and `apply` blocks them. On Review, `not-now` hides them. Use it with
  `--ui-fixture-select-count`.
- `--ui-fixture-expand` opens every app on the Review page.
- `--ui-fixture-past` starts the Map on the previous time range.
- `--ui-fixture-range` selects part of the timeline, as if it was dragged.
- `--ui-fixture-rule-editor` opens the rule editor on the Rules page.
- `--ui-fixture-rule <state>` shows one rule sheet or the rule inspector by
  itself. The rule editor's states are `new`, `filled`, `until`, `invalid`,
  `registry`, `conflict`, `conflict-server`, `conflict-part`, `duplicate`,
  `blocklist`, `exception`, `edit` and `edit-advanced`.
  The other sheets are `bulk`, `new-profile`, `profile`, `new-group`, `group`
  and `import-blocklist`. The inspector's states are `inspector`,
  `inspector-temporary`, `inspector-blocklist`, `inspector-servers`,
  `inspector-protected`, `inspector-helper`, `inspector-none` and
  `inspector-several`. Add `-ruleInspectorShowsDetails YES`
  to open Details.
- `--ui-fixture-status <state>` shows one status on Status, in the menu bar and
  on the Map instead of Preview. The states are `cannot-filter`, `unreadable`,
  `setup`, `installing`, `approval`, `denied`, `off`, `off-in-settings`,
  `problem`, `connecting`, `unreachable`, `allowing`, `at-risk`, `not-current`,
  `silent`, `waiting`, `watch`, `ask`, `block`, `paused` and `setup-question`,
  which also shows the last step of setup.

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
take a value first and the others last, for example:

```sh
open -n .build/DerivedData/Build/Products/Debug/Rift.app --args \
  -ApplePersistenceIgnoreState YES --ui-fixture-state burst --ui-fixture --ui-fixture-dark
```

Saved settings also work as options: `-liveMapSummaryShown YES` opens the
Map's inspector and `-reviewInspectorShown YES` opens the one on Review.

`-ApplePersistenceIgnoreState YES` stops macOS from restoring a previous
preview's window state.

The Release verifier rejects fixture flags and their canaries in distributable
products.
