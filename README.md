# tap_inspector

Drop-in touch detector for Flutter. Wrap your app once and every tap and
swipe gets resolved to the widget under the finger — role, label, on-screen
text, direction, distance, velocity. Works in **release builds**, in any
existing app, with **no changes to the wrapped screens**.

```
Tap: Button "Открыть модалку"
Swipe up: 340px  920px/s  Card "Product #4" → ListTile "Product #7"
```

## Why not just use the debugger / widget inspector?

Flutter's own widget inspector needs a debug session attached. This package
needs nothing — it runs inside the app itself, in a release APK/IPA, no
debugger, no dev tools, no `debugCreator` tricks (which are compiled out of
release builds entirely). It's meant for:

- QA / manual testers who need to report "I tapped X and got Y" without a
  debug build
- crash/analytics tooling that wants a human-readable trail of the last few
  touches before something went wrong
- verifying hit-target sizes and tap-target accuracy on a real device
- learning/auditing an unfamiliar app's widget tree by poking at it

## How it works

Every other approach to "what widget is under this point" (`RenderObject`
walking, `Element` introspection via `debugCreator`) only works in debug/
profile builds — it's compiled out of release. `tap_inspector` instead hits
the **Semantics tree** (the accessibility tree Flutter maintains for screen
readers), which is real and complete in every build mode. It runs the same
top-down hit-test algorithm the framework uses internally for
`SemanticsOwner.performActionAt`, then reads the winning node's role, label,
tooltip and value.

Because almost every Material widget already publishes meaningful semantics
(a button's label comes from its child `Text`/`tooltip`/icon automatically),
most apps get useful output with **zero widget changes**. See
[Improving detection](#improving-detection-accuracy) below for the couple of
cases that need one extra line.

## Install

```yaml
dependencies:
  tap_inspector: ^0.2.0
```

Or, while developing alongside your app in the same workspace:

```yaml
dependencies:
  tap_inspector:
    path: ../tap_inspector
```

## Usage

Wrap your `MaterialApp` (or `CupertinoApp`/`WidgetsApp`) with `TapInspector`
via its `builder`. That's the entire integration — no other screen needs to
change:

```dart
import 'package:flutter/material.dart';
import 'package:tap_inspector/tap_inspector.dart';

void main() => runApp(const MyApp());

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: const HomeScreen(),
      builder: (context, child) => TapInspector(child: child!),
    );
  }
}
```

That's it. Run in release mode and tap around — every tap prints:

```
flutter: [TapInspector] Tap: Button "Открыть модалку"
```

and every drag/swipe past the platform's touch-slop prints:

```
flutter: [TapInspector] Swipe up: up  340px  920px/s  Node → Node
```

A small floating button (bottom-right) opens an in-app log of the last 100
touches, and dragging draws a live trail so you can see the exact path a
gesture took.

### Reacting to touches in code

Pass `onTap`/`onSwipe` to hook into events yourself — for analytics, bug
reports, a custom overlay, whatever:

```dart
TapInspector(
  onTap: (TapRecord r) {
    final hit = r.primary; // TapHit? — the widget under the finger
    myAnalytics.log('tap', {'widget': hit?.label, 'at': '${r.globalPosition}'});
  },
  onSwipe: (SwipeRecord r) {
    myAnalytics.log('swipe', {
      'direction': r.direction.name,
      'distance': r.distance,
      'speed': r.speed,
      'from': r.startHit?.label,
      'to': r.endHit?.label,
    });
  },
  child: child!,
)
```

### Turning off the built-in UI

If you only want the callbacks (e.g. piping to your own crash-reporting
overlay) and not the trail/log/highlight box:

```dart
TapInspector(showOverlayUi: false, onTap: myHandler, child: child!)
```

### Redacting sensitive values (audit / analytics use)

`TapHit.value` is the *actual content* of things like `TextField`s — a
comment, a phone number, whatever the user typed. If you're piping
`onTap`/`onSwipe` into analytics, crash reports, or an audit trail, you
almost certainly don't want that leaving the device.

By default, `TapInspector` already strips `value` for any hit resolved as
`role == 'TextField'`, on *every* output path — `onTap`/`onSwipe`, the
`debugPrint` line, and the built-in touch-log panel alike, since they're all
built from the same redacted `TapHit`. `TapHit.valueRedacted` is set so you
can still tell "field was empty" apart from "field had content we didn't
expose":

```dart
TapInspector(child: child!) // redactTextFieldValues: true is the default
```

Turn it off if you genuinely want raw values (not recommended once this
feeds anything off-device):

```dart
TapInspector(redactTextFieldValues: false, child: child!)
```

Or take full control with a predicate — called once per resolved hit, so you
can key off `TapHit.identifier`, `role`, or anything else:

```dart
TapInspector(
  redactValue: (hit) => hit.role == 'TextField' || hit.identifier == 'card.pin_input',
  child: child!,
)
```

## API

### `TapHit`

One resolved semantics node: what was actually under the finger.

| field | meaning |
|---|---|
| `role` | `Button`, `TextField`, `Link`, `Header`, `Slider`, `Checkbox/Radio`, `Image`, a `SemanticsRole` name (`tab`, `dialog`, ...), or `Node` for anything else |
| `semanticLabel` | the node's accessibility label (buttons get this from their child `Text` automatically) |
| `tooltip` | the widget's `tooltip:` message, if any — reliable even for icon-only buttons with no visible text |
| `value` | e.g. current text in a text field — redacted by default, see [below](#redacting-sensitive-values-audit--analytics-use) |
| `valueRedacted` | `true` if `value` was stripped by redaction even though the widget actually had one |
| `hint` | accessibility hint, if set |
| `identifier` | stable, locale-independent id from `Semantics(identifier: ...)` — `null` if the widget doesn't set one. Use this (not `semanticLabel`) to tell apart repeated widgets with the same visible text, e.g. a "Начать" button on every card in a list |
| `enabled` | `true`/`false` for controls that have an enabled/disabled concept, `null` when the concept doesn't apply to that node at all |
| `globalRect` | the widget's screen bounds, in logical pixels |
| `label` | convenience getter: `'$role "$semanticLabel"'`, falling back through tooltip → value → bare role |

> **`identifier` placement matters.** It has to be set on the widget itself
> or a *descendant* of it, not a wrapper *around* it — semantics properties
> only merge upward into the nearest enclosing boundary, never downward.
> `ElevatedButton(child: Semantics(identifier: 'x', child: Text('Начать')))`
> works; `Semantics(identifier: 'x', child: ElevatedButton(...))` puts the id
> on a *different*, ancestor node than the button's own — and today
> (`chain` only ever holding one hit, see below) you'd get the identifier
> *or* the `Button` role, not necessarily both together on the same `TapHit`.
> If you need both reliably, put `identifier` on the same widget instance
> that already carries the role (e.g. via a custom `Semantics(button: true,
> identifier: ..., label: ..., child: ...)` boundary) rather than nesting.

### `TapRecord`

- `globalPosition` — where the tap landed
- `chain` — resolved hits (currently just the primary one; kept as a list for API stability)
- `primary` — shorthand for `chain.first`
- `time`

### `SwipeRecord`

- `startPosition` / `endPosition`
- `path` — sampled points along the gesture (for drawing your own trail)
- `direction` — `SwipeDirection.up/down/left/right`, by dominant axis
- `distance` — straight-line, logical px
- `velocity` / `speed` — from a real `VelocityTracker` (same mechanism Flutter uses for fling physics)
- `duration`
- `startHit` / `endHit` — what was under the finger at the start and end
- `label` — convenience one-liner combining all of the above

## Improving detection accuracy

Most widgets need nothing. The couple of cases that show up as a bare role
with no text:

- **Icon-only buttons with no `tooltip` and no text** — add one:
  ```dart
  IconButton(tooltip: 'Search', icon: const Icon(Icons.search), onPressed: ...)
  ```
  `tooltip` is picked up reliably (it's its own field in the semantics data,
  independent of whether the tooltip bubble is currently visible on screen).
  Alternatively, `Icon(icon, semanticLabel: 'Search')` works the same way.
- **Fully custom painted widgets with no semantics at all** — wrap in
  `Semantics(label: 'My widget', button: true, child: ...)`.

Both of these are also accessibility best practice, independent of this
package.

## Known limitations

- **Multi-view / overlays outside the wrapped `Navigator`.** Anything
  rendered through a separate root `Overlay` that isn't a descendant of the
  wrapped `child` (rare — most toast/snackbar packages, and all of Flutter's
  own dialogs/bottom sheets, mount inside the same `Navigator`) won't be
  seen. This is architectural, not a bug — `TapInspector` only hit-tests the
  semantics subtree of whatever it wraps.
- **`chain` currently holds at most one hit** — the single most specific
  node under the finger, not its ancestors. It's typed as a `List<TapHit>`
  (rather than a plain `TapHit?`) for forward compatibility, in case a
  future version walks ancestors too (useful e.g. so a card's own
  `identifier` is reachable even when the tap landed on a button inside it).
  Use `TapRecord.primary`/`SwipeRecord.startHit`/`endHit`, not `chain.first`
  directly.
- **No current-route info on `TapRecord`/`SwipeRecord`.** `TapInspector`
  wraps `MaterialApp.builder`'s `child`, which *is* the `Navigator` — so
  `TapInspector` sits **above** it, not inside it. `ModalRoute.of(context)`
  called from `TapInspector` itself will always return `null`; there's no
  `ModalRoute` ancestor to find from that position. Getting the active route
  name into every event requires a `NavigatorObserver` registered on your
  app's own `MaterialApp(navigatorObservers: [...])` — there's no way around
  that without debug-only Element introspection, which would break release
  builds. If this matters to you, track/register your own observer and
  attach the route name in your `onTap`/`onSwipe` handler.
- **Unlabeled custom widgets.** If a widget has no text, no tooltip, no
  `identifier`, and no explicit `Semantics(label: ...)`, it resolves to a
  bare role like `Node` or `Button` with nothing to distinguish it from
  siblings.
- **Performance.** `ensureSemantics()` keeps the semantics tree alive for as
  long as `TapInspector` is mounted, which has a small, generally negligible
  cost. Fine for QA/internal builds; consider gating it behind a build flag
  if you ship it to end users.

## License

See [LICENSE](LICENSE).
