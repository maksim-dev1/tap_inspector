## 0.2.0

Additive changes for audit-logging integrations — no breaking changes to
existing fields/behavior.

- `TapHit.identifier` — resolves `Semantics(identifier: ...)`, a stable,
  locale-independent id, `null` if unset.
- `TapHit.enabled` — the widget's enabled/disabled state
  (`SemanticsFlags.isEnabled`), `null` where the concept doesn't apply.
- PII redaction: `TapInspector.redactTextFieldValues` (`bool`, default
  `true`) strips `TapHit.value` for any hit resolved as `role == 'TextField'`
  before it reaches `onTap`/`onSwipe`, `debugPrint`, and the touch-log panel
  — all built from the same redacted `TapHit`, so there's no separate leak
  path. `TapInspector.redactValue` (`bool Function(TapHit)?`) overrides the
  default with custom per-hit logic. `TapHit.valueRedacted` distinguishes
  "empty" from "redacted".
- Docs: clarified `TapRecord.chain`/`SwipeRecord` currently resolve at most
  one hit (not a full ancestor chain, despite the field being list-typed for
  forward compatibility); documented that `identifier` must be set on a
  descendant of the interactive boundary, not a wrapper around it; documented
  that route/screen name isn't resolvable from inside `TapInspector` (it
  sits above the `Navigator`, not inside it) and needs a `NavigatorObserver`
  on the host app's side.

## 0.1.0

- Initial release.
- `TapInspector` widget: wraps `MaterialApp.builder`, resolves every tap and
  swipe against the live Semantics tree (release-safe, no `debugCreator`).
- `TapRecord` / `TapHit` for taps; `SwipeRecord` / `SwipeDirection` for
  drags and swipes past touch-slop, with real velocity via
  `VelocityTracker`.
- Built-in overlay: live drag trail, tap highlight box, floating touch log
  panel. Every event also goes to `debugPrint('[TapInspector] ...')`.
- `onTap` / `onSwipe` callbacks and `showOverlayUi: false` for headless use.
