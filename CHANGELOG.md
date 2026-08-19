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
