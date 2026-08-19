import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tap_inspector/tap_inspector.dart';

Widget _app({VoidCallback? onPressed, ValueChanged<TapRecord>? onTap, ValueChanged<SwipeRecord>? onSwipe}) {
  return MaterialApp(
    builder: (context, child) => TapInspector(onTap: onTap, onSwipe: onSwipe, child: child!),
    home: Scaffold(
      body: Center(
        child: ElevatedButton(
          key: const ValueKey('btn'),
          onPressed: onPressed ?? () {},
          child: const Text('Press me'),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('onTap fires with the tapped widget resolved', (tester) async {
    TapRecord? captured;
    await tester.pumpWidget(_app(onTap: (r) => captured = r));

    await tester.tap(find.byKey(const ValueKey('btn')));
    await tester.pump();

    expect(captured, isNotNull);
    expect(captured!.primary?.role, 'Button');
    expect(captured!.primary?.semanticLabel, 'Press me');
  });

  testWidgets('onSwipe fires for a drag past touch-slop, with direction and speed', (tester) async {
    SwipeRecord? captured;
    await tester.pumpWidget(_app(onSwipe: (r) => captured = r));

    final gesture = await tester.startGesture(const Offset(200, 400));
    await gesture.moveBy(const Offset(0, -200));
    await gesture.up();
    await tester.pump();

    expect(captured, isNotNull);
    expect(captured!.direction, SwipeDirection.up);
    expect(captured!.distance, greaterThan(kTouchSlop));
  });

  testWidgets('a small movement under touch-slop is reported as a tap, not a swipe', (tester) async {
    TapRecord? tap;
    SwipeRecord? swipe;
    await tester.pumpWidget(_app(onTap: (r) => tap = r, onSwipe: (r) => swipe = r));

    final gesture = await tester.startGesture(const Offset(200, 400));
    await gesture.moveBy(const Offset(2, 2));
    await gesture.up();
    await tester.pump();

    expect(tap, isNotNull);
    expect(swipe, isNull);
  });

  testWidgets('resolves Semantics(identifier: ...) on TapHit.identifier', (tester) async {
    TapRecord? captured;
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => TapInspector(onTap: (r) => captured = r, child: child!),
      home: Scaffold(
        body: Center(
          // identifier must be set on a *descendant* of the button, not a
          // wrapper around it — semantics properties merge upward into the
          // nearest enclosing boundary (the button), never downward.
          child: ElevatedButton(
            onPressed: () {},
            child: Semantics(identifier: 'mission.start_button', child: const Text('Начать')),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('Начать'));
    await tester.pump();

    expect(captured!.primary?.identifier, 'mission.start_button');
  });

  testWidgets('TapHit.identifier is null when the widget sets none', (tester) async {
    TapRecord? captured;
    await tester.pumpWidget(_app(onTap: (r) => captured = r));
    await tester.tap(find.byKey(const ValueKey('btn')));
    await tester.pump();
    expect(captured!.primary?.identifier, isNull);
  });

  testWidgets('TapHit.enabled reflects a disabled control', (tester) async {
    TapRecord? captured;
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => TapInspector(onTap: (r) => captured = r, child: child!),
      home: Scaffold(
        body: Center(
          child: ElevatedButton(onPressed: null, child: const Text('Disabled')),
        ),
      ),
    ));

    await tester.tap(find.text('Disabled'), warnIfMissed: false);
    await tester.pump();

    expect(captured!.primary?.enabled, false);
  });

  testWidgets('TapHit.enabled is true for an active control', (tester) async {
    TapRecord? captured;
    await tester.pumpWidget(_app(onTap: (r) => captured = r));
    await tester.tap(find.byKey(const ValueKey('btn')));
    await tester.pump();
    expect(captured!.primary?.enabled, true);
  });

  testWidgets('redacts a TextField value by default', (tester) async {
    TapRecord? captured;
    final controller = TextEditingController(text: '+1 555 0100');
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => TapInspector(onTap: (r) => captured = r, child: child!),
      home: Scaffold(body: Center(child: TextField(controller: controller))),
    ));

    await tester.tap(find.byType(TextField));
    await tester.pump();

    expect(captured!.primary?.role, 'TextField');
    expect(captured!.primary?.value, isEmpty);
    expect(captured!.primary?.valueRedacted, true);
  });

  testWidgets('redactTextFieldValues: false keeps the value', (tester) async {
    TapRecord? captured;
    final controller = TextEditingController(text: '+1 555 0100');
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) =>
          TapInspector(onTap: (r) => captured = r, redactTextFieldValues: false, child: child!),
      home: Scaffold(body: Center(child: TextField(controller: controller))),
    ));

    await tester.tap(find.byType(TextField));
    await tester.pump();

    expect(captured!.primary?.value, '+1 555 0100');
    expect(captured!.primary?.valueRedacted, false);
  });

  testWidgets('redactValue callback overrides the default predicate', (tester) async {
    TapRecord? captured;
    final controller = TextEditingController(text: 'not secret');
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => TapInspector(
        onTap: (r) => captured = r,
        redactValue: (hit) => false, // explicitly allow everything through
        child: child!,
      ),
      home: Scaffold(body: Center(child: TextField(controller: controller))),
    ));

    await tester.tap(find.byType(TextField));
    await tester.pump();

    expect(captured!.primary?.value, 'not secret');
    expect(captured!.primary?.valueRedacted, false);
  });

  testWidgets('showOverlayUi: false renders no touch-log floating button', (tester) async {
    await tester.pumpWidget(_app());
    expect(find.byIcon(Icons.touch_app), findsOneWidget);

    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => TapInspector(showOverlayUi: false, child: child!),
      home: const Scaffold(body: SizedBox()),
    ));
    expect(find.byIcon(Icons.touch_app), findsNothing);
  });
}
