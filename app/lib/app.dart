import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/connection.dart';
import 'core/theme.dart';
import 'main.dart';
import 'screens/home_screen.dart';
import 'screens/lock_screen.dart';

final GlobalKey<NavigatorState> navKey = GlobalKey<NavigatorState>();
final GlobalKey<ScaffoldMessengerState> messengerKey = GlobalKey<ScaffoldMessengerState>();

class RemotionApp extends StatefulWidget {
  const RemotionApp({super.key});

  @override
  State<RemotionApp> createState() => _RemotionAppState();
}

class _RemotionAppState extends State<RemotionApp> with WidgetsBindingObserver {
  bool _locked = false;
  DateTime? _backgroundAt;
  int _seenNotifications = 0;
  bool _autoTried = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    store.addListener(_onStore);
    conn.addListener(_onConn);
    _locked = store.getBool('security.lockEnabled', false);
    _seenNotifications = conn.notifications.length;
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryAutoConnect());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    store.removeListener(_onStore);
    conn.removeListener(_onConn);
    super.dispose();
  }

  void _onStore() {
    if (mounted) setState(() {});
  }

  void _onConn() {
    if (!mounted) return;
    setState(() {});
    if (conn.notifications.length > _seenNotifications) {
      final count = conn.notifications.length - _seenNotifications;
      final fresh = conn.notifications.take(count).toList().reversed;
      _seenNotifications = conn.notifications.length;
      for (final n in fresh) {
        _presentNotification(n);
      }
    } else if (conn.notifications.length < _seenNotifications) {
      _seenNotifications = conn.notifications.length;
    }
  }

  void _presentNotification(AppNotification n) {
    if (n.category == 'error') {
      _banner(n.title, n.body, const Color(0xFFB3261E));
      return;
    }
    if (!store.getBool('notifications.enabled', true)) return;
    if (n.category == 'connection_lost' && !store.getBool('notifications.connectionLost', true)) return;
    if (n.category == 'connection' && !store.getBool('notifications.connection', true)) return;
    if (n.category == 'monitoring' && !store.getBool('notifications.thresholds', true)) return;
    if (n.category == 'power' && !store.getBool('notifications.schedule', true)) return;
    HapticFeedback.mediumImpact();
    _banner(n.title, n.body, Theme.of(context).colorScheme.primary);
  }

  void _banner(String title, String body, Color color) {
    final messenger = messengerKey.currentState;
    if (messenger == null) return;
    messenger.clearMaterialBanners();
    messenger.showMaterialBanner(MaterialBanner(
      backgroundColor: const Color(0xFF232D3B),
      leading: Icon(Icons.notifications_active_outlined, color: color),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w700, color: Colors.white)),
          Text(body, style: const TextStyle(color: Color(0xFFC8D4E3))),
        ],
      ),
      actions: [
        TextButton(onPressed: () => messenger.hideCurrentMaterialBanner(), child: const Text('OK')),
      ],
    ));
    Future.delayed(const Duration(seconds: 5), () {
      if (mounted) messengerKey.currentState?.hideCurrentMaterialBanner();
    });
  }

  Future<void> _tryAutoConnect() async {
    if (_autoTried) return;
    _autoTried = true;
    if (!store.getBool('connection.autoConnect', true)) return;
    final last = store.getStr('connection.lastPc', store.getStr('lastPc', ''));
    if (last.isEmpty || conn.connected || conn.status != ConnStatus.disconnected) return;
    final parts = last.split(':');
    if (parts.length != 2) return;
    final port = int.tryParse(parts[1]) ?? 47801;
    try {
      await conn.connect(h: parts[0], p: port, useToken: conn.token, reconnect: true);
    } catch (_) {
      // stays disconnected; the user can reconnect manually
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _backgroundAt = DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      final lockAfter = store.getInt('security.autoLockMinutes', 0);
      if (_backgroundAt != null &&
          lockAfter > 0 &&
          DateTime.now().difference(_backgroundAt!).inMinutes >= lockAfter) {
        if (store.getBool('security.lockEnabled', false)) setState(() => _locked = true);
      }
      _backgroundAt = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = store.getStr('appearance.theme', 'system');
    final accent = Color(store.getInt('appearance.accent', AppTheme.accentChoices.first.toARGB32()));
    final mode = switch (themeMode) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    return MaterialApp(
      title: 'REMOTION',
      debugShowCheckedModeBanner: false,
      navigatorKey: navKey,
      scaffoldMessengerKey: messengerKey,
      themeMode: mode,
      theme: AppTheme.build(Brightness.light, accent),
      darkTheme: AppTheme.build(Brightness.dark, accent),
      home: _locked
          ? LockScreen(onUnlocked: () => setState(() => _locked = false), autoPrompt: true)
          : const HomeScreen(),
    );
  }
}