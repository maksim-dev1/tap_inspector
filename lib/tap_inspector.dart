import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// One node hit by a touch, resolved via the accessibility (Semantics) tree —
/// deliberately NOT via `RenderObject.debugCreator`/Element introspection,
/// which is compiled out of release builds. The semantics tree is real and
/// live in release too (it's what screen readers and UI-automation tools
/// use), so this is the release-safe way to answer "what did the user touch".
class TapHit {
  final String role; // e.g. "Button", "TextField", "Link", tab/dialog/... from SemanticsRole
  final String semanticLabel;
  final String tooltip; // Tooltip's message is its own SemanticsData field, not the label
  final String value;
  final String hint;
  final Rect? globalRect; // logical pixels

  /// A stable, locale-independent identifier — from `Semantics(identifier: ...)`
  /// — for widgets that set one. Unlike [semanticLabel]/[tooltip], this isn't
  /// meant to be shown to end users, so it doesn't change with locale and
  /// doesn't collide when the same visible text ("Начать") appears on every
  /// card in a list. `null` if the widget doesn't set one.
  final String? identifier;

  /// The widget's enabled/disabled state, from `SemanticsFlags.isEnabled`.
  /// `null` when the concept doesn't apply to this node at all (most nodes —
  /// enabled/disabled is really only meaningful for controls).
  final bool? enabled;

  /// True when [value] was stripped by [TapInspector]'s redaction (see
  /// `redactTextFieldValues`/`redactValue`) even though the underlying
  /// widget actually had one. Lets a consumer distinguish "this field is
  /// empty" from "this field had content we intentionally didn't expose".
  final bool valueRedacted;

  TapHit({
    required this.role,
    required this.semanticLabel,
    required this.tooltip,
    required this.value,
    required this.hint,
    required this.globalRect,
    this.identifier,
    this.enabled,
    this.valueRedacted = false,
  });

  String get label {
    if (semanticLabel.isNotEmpty) return '$role "$semanticLabel"';
    if (tooltip.isNotEmpty) return '$role "$tooltip"';
    if (value.isNotEmpty) return '$role ($value)';
    if (valueRedacted) return '$role (<redacted>)';
    return role;
  }
}

/// Full record of one tap: raw pointer position + resolved semantics hit(s).
class TapRecord {
  final Offset globalPosition;

  /// Currently always 0 or 1 elements — the single most specific node under
  /// the finger. Kept as a list (rather than a plain `TapHit?`) for forward
  /// API compatibility: a future version may walk the node's semantics
  /// ancestors here too (e.g. so a card's own `identifier` is available even
  /// when the tap landed on a plain button inside it), most-specific first.
  /// Use [primary] instead of `chain.first` — it's null-safe.
  final List<TapHit> chain;
  final DateTime time;

  TapRecord({required this.globalPosition, required this.chain, required this.time});

  TapHit? get primary => chain.isEmpty ? null : chain.first;
}

/// A finger movement across the screen — anything that moved further than
/// the platform's touch-slop between pointer down and pointer up.
class SwipeRecord {
  final Offset startPosition;
  final Offset endPosition;
  final List<Offset> path; // sampled points, for drawing the trail
  final Duration duration;
  final Offset velocity; // logical px/s, from a real VelocityTracker
  final double distance; // logical px, straight-line start->end
  final SwipeDirection direction;
  final TapHit? startHit;
  final TapHit? endHit;
  final DateTime time;

  SwipeRecord({
    required this.startPosition,
    required this.endPosition,
    required this.path,
    required this.duration,
    required this.velocity,
    required this.distance,
    required this.direction,
    required this.startHit,
    required this.endHit,
    required this.time,
  });

  double get speed => velocity.distance; // px/s, magnitude

  String get label {
    final from = startHit?.label ?? '(empty)';
    final to = endHit?.label ?? '(empty)';
    final dirLabel = direction.name;
    return '$dirLabel  ${distance.toStringAsFixed(0)}px  ${speed.toStringAsFixed(0)}px/s'
        '  $from → $to';
  }
}

enum SwipeDirection { up, down, left, right }

/// Wrap any existing widget tree with this to get touch detection —
/// individual taps and finger movements (swipes/drags/pans) — that also
/// works in release builds. Requires no changes to widgets that already
/// carry meaningful semantics — which almost every Material widget does out
/// of the box (buttons get their label from their child Text/tooltip/icon
/// automatically). Widgets with no text/icon/tooltip and no explicit
/// `Semantics(label: ...)` will show up unlabeled — add a label or tooltip
/// there if you need it identified too.
class TapInspector extends StatefulWidget {
  final Widget child;
  final void Function(TapRecord record)? onTap;
  final void Function(SwipeRecord record)? onSwipe;
  final bool showOverlayUi;

  /// When true (the default), the last tapped widget gets a red box drawn
  /// around it. Set to false to keep the touch-log panel/trail (if
  /// [showOverlayUi] is on) without the highlight box.
  final bool showTapHighlight;

  /// When true (the default), any [TapHit] resolved as `role == 'TextField'`
  /// has its [TapHit.value] stripped before it reaches [onTap]/[onSwipe],
  /// `debugPrint`, and the built-in touch-log panel alike — a text field's
  /// `value` is whatever the user actually typed (comment, phone number,
  /// anything), and it's easy to end up piping that into analytics/audit
  /// storage by accident otherwise. [TapHit.valueRedacted] is set to `true`
  /// on the resulting hit so a consumer can still tell "empty" apart from
  /// "redacted". Ignored when [redactValue] is provided.
  final bool redactTextFieldValues;

  /// Overrides [redactTextFieldValues] with custom, per-hit redaction logic
  /// — return `true` to strip that hit's [TapHit.value]. Called once per
  /// resolved hit (the tap's target, and a swipe's start/end targets), so
  /// you can key off [TapHit.identifier], [TapHit.role], or anything else
  /// on the hit.
  final bool Function(TapHit hit)? redactValue;

  const TapInspector({
    super.key,
    required this.child,
    this.onTap,
    this.onSwipe,
    this.showOverlayUi = true,
    this.showTapHighlight = true,
    this.redactTextFieldValues = true,
    this.redactValue,
  });

  @override
  State<TapInspector> createState() => _TapInspectorState();
}

class _PointerTrack {
  final Offset downPosition;
  final Duration downTimeStamp;
  final TapHit? downHit;
  final VelocityTracker velocityTracker;
  final List<Offset> path;
  Offset lastPosition;

  _PointerTrack({
    required this.downPosition,
    required this.downTimeStamp,
    required this.downHit,
    required this.velocityTracker,
    required this.path,
  }) : lastPosition = downPosition;
}

class _TapInspectorState extends State<TapInspector> {
  final GlobalKey _rootKey = GlobalKey();
  final List<Object> _log = []; // TapRecord | SwipeRecord, newest first
  Object? _last; // TapRecord | SwipeRecord
  bool _panelOpen = false;

  final Map<int, _PointerTrack> _tracks = {};
  List<Offset> _livePath = const []; // in-progress drag, for the live trail
  Timer? _trailFadeTimer;

  // Forces the semantics tree to be built even with no accessibility
  // service attached — without this, SemanticsOwner.rootSemanticsNode stays
  // null and nothing can be resolved, in debug or release alike.
  SemanticsHandle? _semanticsHandle;

  @override
  void initState() {
    super.initState();
    _semanticsHandle = SemanticsBinding.instance.ensureSemantics();
  }

  @override
  void dispose() {
    _semanticsHandle?.dispose();
    _trailFadeTimer?.cancel();
    super.dispose();
  }

  void _onPointerDown(PointerDownEvent event) {
    final hit = _resolveAt(event.position);
    final tracker = VelocityTracker.withKind(event.kind);
    tracker.addPosition(event.timeStamp, event.position);
    _tracks[event.pointer] = _PointerTrack(
      downPosition: event.position,
      downTimeStamp: event.timeStamp,
      downHit: hit,
      velocityTracker: tracker,
      path: [event.position],
    );
  }

  void _onPointerMove(PointerMoveEvent event) {
    final track = _tracks[event.pointer];
    if (track == null) return;
    track.velocityTracker.addPosition(event.timeStamp, event.position);
    // Only keep a point every couple of logical pixels so long drags/scrolls
    // don't build an unbounded list.
    if ((event.position - track.lastPosition).distance >= 3) {
      track.path.add(event.position);
      track.lastPosition = event.position;
    }
    if (widget.showOverlayUi) {
      // A fresh List instance, not the same mutated reference — CustomPaint's
      // shouldRepaint compares by identity/equality, and a mutated-in-place
      // List would otherwise look unchanged and never trigger a repaint.
      setState(() => _livePath = List<Offset>.of(track.path));
    }
  }

  void _onPointerUp(PointerUpEvent event) {
    final track = _tracks.remove(event.pointer);
    if (track == null) return;

    final distance = (event.position - track.downPosition).distance;
    if (distance < kTouchSlop) {
      _emitTap(track.downHit, track.downPosition);
    } else {
      final endHit = _resolveAt(event.position);
      final velocity = track.velocityTracker.getVelocity().pixelsPerSecond;
      final delta = event.position - track.downPosition;
      final direction = delta.dx.abs() > delta.dy.abs()
          ? (delta.dx > 0 ? SwipeDirection.right : SwipeDirection.left)
          : (delta.dy > 0 ? SwipeDirection.down : SwipeDirection.up);
      _emitSwipe(SwipeRecord(
        startPosition: track.downPosition,
        endPosition: event.position,
        path: track.path,
        duration: event.timeStamp - track.downTimeStamp,
        velocity: velocity,
        distance: distance,
        direction: direction,
        startHit: track.downHit,
        endHit: endHit,
        time: DateTime.now(),
      ));
    }
    _clearLiveTrail(keepFor: const Duration(milliseconds: 600));
  }

  void _onPointerCancel(PointerCancelEvent event) {
    _tracks.remove(event.pointer);
    _clearLiveTrail(keepFor: Duration.zero);
  }

  void _clearLiveTrail({required Duration keepFor}) {
    _trailFadeTimer?.cancel();
    if (keepFor == Duration.zero) {
      if (widget.showOverlayUi) setState(() => _livePath = const []);
      return;
    }
    _trailFadeTimer = Timer(keepFor, () {
      if (mounted && widget.showOverlayUi) setState(() => _livePath = const []);
    });
  }

  void _emitTap(TapHit? hit, Offset position) {
    final record = TapRecord(
      globalPosition: position,
      chain: hit == null ? const [] : [hit],
      time: DateTime.now(),
    );
    debugPrint('[TapInspector] ${_titleFor(record)}');
    widget.onTap?.call(record);
    if (widget.showOverlayUi) {
      setState(() {
        _last = record;
        _log.insert(0, record);
        if (_log.length > 100) _log.removeLast();
      });
    }
  }

  void _emitSwipe(SwipeRecord record) {
    debugPrint('[TapInspector] ${_titleFor(record)}');
    widget.onSwipe?.call(record);
    if (widget.showOverlayUi) {
      setState(() {
        _last = record;
        _log.insert(0, record);
        if (_log.length > 100) _log.removeLast();
      });
    }
  }

  /// Resolves the topmost semantics node under [globalPosition] (logical
  /// pixels), most-specific first.
  TapHit? _resolveAt(Offset globalPosition) {
    final rootBox = _rootKey.currentContext?.findRenderObject() as RenderBox?;
    if (rootBox == null || !rootBox.attached) return null;

    final owner = View.pipelineOwnerOf(context).semanticsOwner;
    final rootNode = owner?.rootSemanticsNode;
    if (rootNode == null) return null;

    // Semantics geometry is reported in physical pixels.
    final devicePixelRatio = View.of(context).devicePixelRatio;
    final physicalPosition = globalPosition * devicePixelRatio;

    final hit = _hitTestSemantics(rootNode, physicalPosition, Matrix4.identity());
    if (hit == null) return null;
    return _describe(hit.node, hit.transform, devicePixelRatio);
  }

  /// Same top-down hit-test algorithm the framework itself uses internally
  /// for `SemanticsOwner.performActionAt` (see `_getSemanticsActionHandlerForPosition`
  /// in the SDK) — reimplemented here because that method is private and
  /// only performs an action, it doesn't return node identity.
  _SemanticsHit? _hitTestSemantics(SemanticsNode node, Offset position, Matrix4 parentToScreen) {
    var localPosition = position;
    var nodeToScreen = parentToScreen;
    final transform = node.transform;
    if (transform != null) {
      final inverse = Matrix4.identity();
      if (inverse.copyInverse(transform) == 0.0) return null; // non-invertible, skip
      localPosition = MatrixUtils.transformPoint(inverse, localPosition);
      nodeToScreen = parentToScreen.multiplied(transform);
    }
    if (!node.rect.contains(localPosition)) return null;

    final children = <SemanticsNode>[];
    node.visitChildren((child) {
      children.add(child);
      return true;
    });
    // Reverse: later children paint on top, so check them first.
    for (final child in children.reversed) {
      final hit = _hitTestSemantics(child, localPosition, nodeToScreen);
      if (hit != null) return hit;
    }
    return _SemanticsHit(node, nodeToScreen);
  }

  TapHit _describe(SemanticsNode node, Matrix4? nodeToScreen, double devicePixelRatio) {
    final data = node.getSemanticsData();
    Rect? rect;
    if (nodeToScreen != null) {
      final physicalRect = MatrixUtils.transformRect(nodeToScreen, node.rect);
      rect = Rect.fromLTRB(
        physicalRect.left / devicePixelRatio,
        physicalRect.top / devicePixelRatio,
        physicalRect.right / devicePixelRatio,
        physicalRect.bottom / devicePixelRatio,
      );
    }
    final hit = TapHit(
      role: _roleFor(data),
      semanticLabel: data.label,
      tooltip: data.tooltip,
      value: data.value,
      hint: data.hint,
      globalRect: rect,
      identifier: data.identifier.isEmpty ? null : data.identifier,
      enabled: _boolFor(data.flagsCollection.isEnabled),
    );
    return _redact(hit);
  }

  bool? _boolFor(ui.Tristate state) {
    switch (state) {
      case ui.Tristate.none:
        return null;
      case ui.Tristate.isTrue:
        return true;
      case ui.Tristate.isFalse:
        return false;
    }
  }

  /// Strips [TapHit.value] where redaction applies. Runs at the single
  /// source every [TapHit] is built from, so it covers [onTap]/[onSwipe],
  /// `debugPrint`, and the touch-log panel uniformly — there's no separate
  /// path any of them could use to see the un-redacted value.
  TapHit _redact(TapHit hit) {
    if (hit.value.isEmpty) return hit;
    final shouldRedact = widget.redactValue != null
        ? widget.redactValue!(hit)
        : (widget.redactTextFieldValues && hit.role == 'TextField');
    if (!shouldRedact) return hit;
    return TapHit(
      role: hit.role,
      semanticLabel: hit.semanticLabel,
      tooltip: hit.tooltip,
      value: '',
      hint: hit.hint,
      globalRect: hit.globalRect,
      identifier: hit.identifier,
      enabled: hit.enabled,
      valueRedacted: true,
    );
  }

  String _roleFor(SemanticsData data) {
    if (data.role != ui.SemanticsRole.none) return data.role.name;
    final f = data.flagsCollection;
    if (f.isTextField) return 'TextField';
    if (f.isButton) return 'Button';
    if (f.isLink) return 'Link';
    if (f.isSlider) return 'Slider';
    if (f.isHeader) return 'Header';
    if (f.isImage) return 'Image';
    if (f.isChecked != ui.CheckedState.none || f.isInMutuallyExclusiveGroup) return 'Checkbox/Radio';
    if (data.hasAction(SemanticsAction.tap)) return 'Tappable';
    return 'Node';
  }

  @override
  Widget build(BuildContext context) {
    final content = Listener(
      key: _rootKey,
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onPointerDown,
      onPointerMove: _onPointerMove,
      onPointerUp: _onPointerUp,
      onPointerCancel: _onPointerCancel,
      child: widget.child,
    );

    if (!widget.showOverlayUi) return content;

    // A swipe's highlight is the trail itself, not a box — only taps get one.
    final lastRect = widget.showTapHighlight && _last is TapRecord
        ? (_last as TapRecord).primary?.globalRect
        : null;

    return Stack(
      children: [
        content,
        // Live trail while a finger is dragging, or the just-finished one
        // fading out.
        if (_livePath.length > 1)
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(painter: _TrailPainter(_livePath)),
            ),
          ),
        if (lastRect != null)
          Positioned.fromRect(
            rect: lastRect.inflate(2),
            child: IgnorePointer(
              child: Container(
                decoration: BoxDecoration(border: Border.all(color: Colors.redAccent, width: 2)),
              ),
            ),
          ),
        Positioned(
          right: 12,
          bottom: 12 + MediaQuery.of(context).padding.bottom,
          child: FloatingActionButton.small(
            heroTag: 'tap_inspector_toggle',
            onPressed: () => setState(() => _panelOpen = !_panelOpen),
            backgroundColor: Colors.black87,
            child: Icon(_panelOpen ? Icons.close : Icons.touch_app, color: Colors.white),
          ),
        ),
        if (_panelOpen)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 260,
            child: _TouchLogPanel(log: _log, onClear: () => setState(_log.clear)),
          ),
      ],
    );
  }
}

class _SemanticsHit {
  final SemanticsNode node;
  final Matrix4 transform; // node-local -> physical screen
  _SemanticsHit(this.node, this.transform);
}

class _TrailPainter extends CustomPainter {
  final List<Offset> path;
  _TrailPainter(this.path);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.orangeAccent
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final uiPath = Path()..moveTo(path.first.dx, path.first.dy);
    for (final p in path.skip(1)) {
      uiPath.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(uiPath, paint);
    canvas.drawCircle(path.first, 5, Paint()..color = Colors.orangeAccent.withValues(alpha: 0.6));
    canvas.drawCircle(path.last, 6, Paint()..color = Colors.orangeAccent);
  }

  @override
  bool shouldRepaint(_TrailPainter oldDelegate) => oldDelegate.path != path;
}

String _titleFor(Object record) {
  if (record is TapRecord) {
    return record.primary != null ? 'Tap: ${record.primary!.label}' : 'Tap: (nothing resolved)';
  }
  if (record is SwipeRecord) {
    return 'Swipe ${record.direction.name}: ${record.label}';
  }
  return record.toString();
}

class _TouchLogPanel extends StatelessWidget {
  final List<Object> log;
  final VoidCallback onClear;
  const _TouchLogPanel({required this.log, required this.onClear});

  @override
  Widget build(BuildContext context) {
    return Material(
      elevation: 8,
      color: Colors.white,
      child: Column(
        children: [
          Container(
            color: Colors.grey.shade200,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: [
                const Expanded(child: Text('Touch log', style: TextStyle(fontWeight: FontWeight.bold))),
                TextButton(onPressed: onClear, child: const Text('Clear')),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: log.length,
              itemBuilder: (context, i) {
                final r = log[i];
                final t = r is SwipeRecord ? r.time : (r as TapRecord).time;
                final time = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';
                return ListTile(
                  dense: true,
                  leading: Icon(
                    r is SwipeRecord ? _directionIcon(r.direction) : Icons.touch_app,
                    size: 18,
                  ),
                  title: Text(_titleFor(r), maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(time, style: const TextStyle(fontSize: 11)),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  IconData _directionIcon(SwipeDirection d) {
    switch (d) {
      case SwipeDirection.up:
        return Icons.arrow_upward;
      case SwipeDirection.down:
        return Icons.arrow_downward;
      case SwipeDirection.left:
        return Icons.arrow_back;
      case SwipeDirection.right:
        return Icons.arrow_forward;
    }
  }
}
