import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remotion_app/app.dart';
import 'package:remotion_app/core/connection.dart';
import 'package:remotion_app/core/store.dart';
import 'package:remotion_app/core/theme.dart';
import 'package:remotion_app/main.dart' as app;
import 'package:remotion_app/screens/connect_screen.dart';
import 'package:remotion_app/screens/gamepad_editor_screen.dart';
import 'package:remotion_app/screens/lock_screen.dart';
import 'package:remotion_app/screens/media_screen.dart';
import 'package:remotion_app/screens/monitoring_screen.dart';
import 'package:remotion_app/screens/power_screen.dart';
import 'package:remotion_app/screens/screen_control_screen.dart';
import 'package:remotion_app/screens/settings_screen.dart';
import 'package:remotion_app/screens/touchpad_screen.dart';
import 'package:remotion_app/widgets/common.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> pumpScreen(WidgetTester tester, Widget child, String name) async {
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.build(Brightness.dark, AppTheme.accentChoices.first),
    home: child,
  ));
  await tester.pump(const Duration(milliseconds: 200));
  final ex = tester.takeException();
  if (ex != null) {
    // ignore: avoid_print
    print('EXCEPTION in $name: $ex');
  }
  expect(ex, isNull, reason: 'screen $name threw during build/layout/paint');
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    app.store = SettingsStore();
    await app.store.load();
    app.conn = ConnectionController(app.store);
  });

  testWidgets('RemotionApp home screen', (tester) async {
    await tester.pumpWidget(const RemotionApp());
    await tester.pump(const Duration(milliseconds: 300));
    final ex = tester.takeException();
    if (ex != null) print('EXCEPTION in RemotionApp: $ex');
    expect(find.text('REMOTION'), findsOneWidget);
    expect(ex, isNull);
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('connect action cards have equal height on a narrow screen', (tester) async {
    tester.view.physicalSize = const Size(900, 1800);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.build(Brightness.dark, AppTheme.accentChoices.first),
      home: const ConnectScreen(),
    ));
    await tester.pump();
    final qrCard = tester.getSize(find.ancestor(
      of: find.text('Сканировать QR-код'),
      matching: find.byType(AppCard),
    ));
    final discoverCard = tester.getSize(find.ancestor(
      of: find.text('Найти ПК в сети'),
      matching: find.byType(AppCard),
    ));
    expect(qrCard.height, discoverCard.height);
    expect(tester.takeException(), isNull);
  });

  testWidgets('all screens render without exceptions (disconnected state)', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.8125;
    addTearDown(tester.view.reset);
    await pumpScreen(tester, const ConnectScreen(), 'ConnectScreen');
    await pumpScreen(tester, const TouchpadScreen(), 'TouchpadScreen');
    await pumpScreen(tester, const MediaScreen(), 'MediaScreen');
    await pumpScreen(tester, const ScreenControlScreen(), 'ScreenControlScreen');
    await pumpScreen(tester, const MonitoringScreen(), 'MonitoringScreen');
    await pumpScreen(tester, const MonitoringDetailScreen(title: 'CPU', metrics: ['cpu_load'], color: Colors.blue), 'MonitoringDetailScreen');
    await pumpScreen(tester, const PowerScreen(), 'PowerScreen');
    await pumpScreen(tester, const SettingsScreen(), 'SettingsScreen');
    for (final g in ['connection', 'appearance', 'touchpad', 'gamepad', 'media', 'screen', 'monitoring', 'power', 'notifications', 'security', 'about']) {
      await pumpScreen(tester, SettingsGroupScreen(groupId: g, title: g), 'SettingsGroup:$g');
    }
    await pumpScreen(tester, const GesturesScreen(), 'GesturesScreen');
    await pumpScreen(tester, const GamepadProfilesScreen(), 'GamepadProfilesScreen');
    await pumpScreen(
        tester,
        const GamepadEditorScreen(profile: {
          'id': 'x',
          'name': 'Test',
          'controller': 'xbox',
          'items': [
            {'type': 'btn', 'id': 'a', 'label': 'A', 'x': 0.5, 'y': 0.5, 'size': 0.11, 'opacity': 0.9, 'key': 'a'}
          ],
        }),
        'GamepadEditorScreen');
    await pumpScreen(tester, LockScreen(onUnlocked: () {}), 'LockScreen');
  });
}