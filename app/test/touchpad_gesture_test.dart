import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remotion_app/core/connection.dart';
import 'package:remotion_app/core/store.dart';
import 'package:remotion_app/main.dart' as app;
import 'package:remotion_app/screens/touchpad_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// ConnectionController that records outgoing messages instead of sending them.
class RecordingConn extends ConnectionController {
  RecordingConn(super.store);
  final List<Map<String, dynamic>> sent = [];

  @override
  bool get connected => true;

  @override
  bool perm(String path) => true;

  @override
  void send(Map<String, dynamic> m) {
    sent.add(Map<String, dynamic>.from(m));
  }

  List<Map<String, dynamic>> get mouse => sent.where((m) => m['type'] == 'input.mouse').toList();
  List<Map<String, dynamic>> get keys => sent.where((m) => m['type'] == 'input.key').toList();
}

Future<RecordingConn> pumpTouchpad(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 2.8125;
  addTearDown(tester.view.reset);
  final rec = RecordingConn(app.store);
  app.conn = rec;
  await tester.pumpWidget(const MaterialApp(home: TouchpadScreen()));
  await tester.pump(const Duration(milliseconds: 50));
  return rec;
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    app.store = SettingsStore();
    await app.store.load();
  });

  testWidgets('single tap sends one left click after the configured tap delay', (tester) async {
    final rec = await pumpTouchpad(tester);
    final g = await tester.startGesture(const Offset(190, 300));
    await g.up();
    await tester.pump(const Duration(milliseconds: 60));
    expect(rec.mouse, isEmpty, reason: 'click waits briefly for a possible second tap');
    await tester.pump(const Duration(milliseconds: 100));
    expect(rec.mouse, isEmpty, reason: 'default delay is 175 ms, not a hardcoded 120 ms');
    await tester.pump(const Duration(milliseconds: 40));
    final clicks = rec.mouse.where((m) => m['action'] == 'click').toList();
    expect(clicks.length, 1);
    expect(clicks.first['count'], 1);
    expect(clicks.first['button'], 'left');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('tap delay follows touchpad.maxTapMs setting', (tester) async {
    final rec = await pumpTouchpad(tester);
    await app.store.put('touchpad.maxTapMs', 60);
    final g = await tester.startGesture(const Offset(190, 300));
    await g.up();
    await tester.pump(const Duration(milliseconds: 50));
    expect(rec.mouse, isEmpty, reason: 'click must wait for the configured timer');
    await tester.pump(const Duration(milliseconds: 20));
    expect(rec.mouse.where((m) => m['action'] == 'click').length, 1);
    await app.store.put('touchpad.maxTapMs', 175);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('second tap after the timer expired is an independent tap, not a gesture', (tester) async {
    final rec = await pumpTouchpad(tester);
    final g1 = await tester.startGesture(const Offset(190, 300));
    await g1.up();
    await tester.pump(const Duration(milliseconds: 220)); // timer expired, single click sent
    final firstClicks = rec.mouse.where((m) => m['action'] == 'click').toList();
    expect(firstClicks.length, 1);
    expect(firstClicks.first['count'], 1);

    // second quick touch after the window: must not become double tap + drag
    final g2 = await tester.startGesture(const Offset(190, 302));
    await g2.moveBy(const Offset(-14, 0));
    await tester.pump(const Duration(milliseconds: 20));
    await g2.moveBy(const Offset(-20, -6));
    await tester.pump(const Duration(milliseconds: 20));
    await g2.up();
    await tester.pump(const Duration(milliseconds: 220));

    expect(rec.mouse.where((m) => m['action'] == 'down' && m['button'] == 'left'), isEmpty,
        reason: 'no drag without a second tap inside the timer window: ${rec.mouse}');
    expect(rec.mouse.where((m) => m['action'] == 'click').length, 1,
        reason: 'a moved touch outside the window is pointer motion, not a click');

    // and a plain tap after the window is a new separate single click (not count: 2)
    final g3 = await tester.startGesture(const Offset(190, 300));
    await g3.up();
    await tester.pump(const Duration(milliseconds: 220));
    final clicks = rec.mouse.where((m) => m['action'] == 'click').toList();
    expect(clicks.length, 2);
    expect(clicks.every((m) => m['count'] == 1), isTrue, reason: 'separate single clicks: $clicks');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('two-finger tap inside the tap window still sends the single left click', (tester) async {
    final rec = await pumpTouchpad(tester);
    final g1 = await tester.startGesture(const Offset(190, 300));
    await g1.up();
    await tester.pump(const Duration(milliseconds: 40)); // window is still open
    final a = await tester.startGesture(const Offset(150, 400), pointer: 2);
    final b = await tester.startGesture(const Offset(230, 400), pointer: 3);
    await tester.pump(const Duration(milliseconds: 16));
    await a.up();
    await b.up();
    await tester.pump(const Duration(milliseconds: 250));
    final clicks = rec.mouse.where((m) => m['action'] == 'click').toList();
    final left = clicks.where((m) => m['button'] == 'left').toList();
    final right = clicks.where((m) => m['button'] == 'right').toList();
    expect(left.length, 1, reason: 'pending single click must not be suppressed: $clicks');
    expect(left.first['count'], 1);
    expect(right.length, 1, reason: 'two-finger tap is a right click: $clicks');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('double tap sends a double click', (tester) async {
    final rec = await pumpTouchpad(tester);
    final g1 = await tester.startGesture(const Offset(190, 300));
    await g1.up();
    final g2 = await tester.startGesture(const Offset(190, 302));
    await g2.up();
    await tester.pump(const Duration(milliseconds: 300));
    final clicks = rec.mouse.where((m) => m['action'] == 'click').toList();
    expect(clicks.length, 1);
    expect(clicks.first['count'], 2, reason: 'both clicks are delivered together as a double click');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('double tap + drag sends button down, moves and up without a click', (tester) async {
    final rec = await pumpTouchpad(tester);
    final g1 = await tester.startGesture(const Offset(190, 300));
    await g1.up();
    final g2 = await tester.startGesture(const Offset(191, 301));
    await g2.moveBy(const Offset(-12, 0));
    await g2.moveBy(const Offset(-24, -10));
    await tester.pump(const Duration(milliseconds: 20));
    await g2.moveBy(const Offset(-16, -8));
    await tester.pump(const Duration(milliseconds: 20));
    await g2.up();
    await tester.pump(const Duration(milliseconds: 200));

    final actions = rec.mouse.map((m) => '${m['action']}:${m['button'] ?? ''}').toList();
    expect(actions.contains('click:left'), isFalse, reason: 'pending single click must be cancelled: $actions');
    final downIdx = rec.mouse.indexWhere((m) => m['action'] == 'down' && m['button'] == 'left');
    final upIdx = rec.mouse.indexWhere((m) => m['action'] == 'up' && m['button'] == 'left');
    expect(downIdx, isNonNegative, reason: 'drag should press the left button: $actions');
    expect(upIdx, greaterThan(downIdx), reason: 'drag should release the left button: $actions');
    expect(rec.mouse.where((m) => m['action'] == 'move').isNotEmpty, isTrue, reason: 'drag should move the pointer');
    expect(rec.mouse.where((m) => m['action'] == 'scroll'), isEmpty);
    expect(rec.mouse.where((m) => m['action'] == 'zoom'), isEmpty);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('two fingers moving together scroll and never zoom', (tester) async {
    final rec = await pumpTouchpad(tester);
    final a = await tester.startGesture(const Offset(150, 380), pointer: 1);
    final b = await tester.startGesture(const Offset(250, 380), pointer: 2);
    await tester.pump(const Duration(milliseconds: 16));
    // move both fingers up together with slight realistic span jitter (±4 px)
    for (var i = 0; i < 8; i++) {
      await a.moveBy(Offset(i.isEven ? 1 : -1, -14));
      await b.moveBy(Offset(i.isEven ? -1.5 : 1.5, -14));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await a.up();
    await b.up();
    await tester.pump(const Duration(milliseconds: 50));
    expect(rec.mouse.where((m) => m['action'] == 'scroll').isNotEmpty, isTrue, reason: 'expected scroll messages');
    expect(rec.mouse.where((m) => m['action'] == 'zoom'), isEmpty, reason: 'jitter must not trigger zoom');
    expect(rec.mouse.where((m) => m['action'] == 'click'), isEmpty, reason: 'scroll is not a right click');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('two fingers moving apart zoom and do not scroll', (tester) async {
    final rec = await pumpTouchpad(tester);
    final a = await tester.startGesture(const Offset(170, 380), pointer: 1);
    final b = await tester.startGesture(const Offset(230, 380), pointer: 2);
    await tester.pump(const Duration(milliseconds: 16));
    for (var i = 0; i < 8; i++) {
      await a.moveBy(const Offset(-8, 0));
      await b.moveBy(const Offset(8, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await a.up();
    await b.up();
    await tester.pump(const Duration(milliseconds: 50));
    expect(rec.mouse.where((m) => m['action'] == 'zoom').isNotEmpty, isTrue, reason: 'expected zoom messages');
    expect(rec.mouse.where((m) => m['action'] == 'scroll'), isEmpty, reason: 'pinch must not scroll');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('two finger tap sends right click', (tester) async {
    final rec = await pumpTouchpad(tester);
    final a = await tester.startGesture(const Offset(170, 380), pointer: 1);
    final b = await tester.startGesture(const Offset(240, 380), pointer: 2);
    await tester.pump(const Duration(milliseconds: 16));
    await a.up();
    await b.up();
    await tester.pump(const Duration(milliseconds: 50));
    final clicks = rec.mouse.where((m) => m['action'] == 'click').toList();
    expect(clicks.length, 1);
    expect(clicks.first['button'], 'right');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('zoom can be disabled: pinch becomes scroll', (tester) async {
    final rec = await pumpTouchpad(tester);
    await app.store.put('touchpad.pinchZoom', false);
    final a = await tester.startGesture(const Offset(170, 380), pointer: 1);
    final b = await tester.startGesture(const Offset(230, 380), pointer: 2);
    await tester.pump(const Duration(milliseconds: 16));
    for (var i = 0; i < 8; i++) {
      await a.moveBy(const Offset(-2, -10));
      await b.moveBy(const Offset(2, -10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await a.up();
    await b.up();
    await tester.pump(const Duration(milliseconds: 50));
    expect(rec.mouse.where((m) => m['action'] == 'zoom'), isEmpty);
    expect(rec.mouse.where((m) => m['action'] == 'scroll').isNotEmpty, isTrue);
    await app.store.put('touchpad.pinchZoom', true);
    await tester.pump(const Duration(seconds: 1));
  });
}