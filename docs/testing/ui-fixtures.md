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

Use `--ui-fixture --ui-fixture-status-menu` to show every item of the menu bar
menu as text in a window. Add `--ui-fixture-open-menu <menu>` to also open the
real menu over that window: `menu` for the whole menu, or `mode`, `profile`,
`blocked` or `temporary` for a submenu. `blocked/blocked` and
`temporary/temporary` open the menu of the first entry in those submenus.

Other preview options:

- `--ui-fixture-page rules` or `--ui-fixture-page status` opens that page.
- `--ui-fixture-table` opens the Map page with the connection table expanded.
- `--ui-fixture-select` selects a connection, which opens the inspector.
- `--ui-fixture-alert` shows a connection alert for a sample request.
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
- `--ui-fixture-min-size` shrinks floating preview windows to the minimum size.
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
- `--ui-fixture-status <state>` shows one status on Status, in the menu bar and
  on the Map instead of Preview. The states are `cannot-filter`, `unreadable`,
  `setup`, `installing`, `approval`, `denied`, `off`, `off-in-settings`,
  `problem`, `connecting`, `unreachable`, `allowing`, `at-risk`, `not-current`,
  `silent`, `waiting`, `watch`, `ask`, `block`, `paused` and `setup-question`,
  which also shows the last step of setup.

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
