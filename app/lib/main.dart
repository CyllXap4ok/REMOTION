import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'core/connection.dart';
import 'core/l10n.dart';
import 'core/store.dart';

late SettingsStore store;
late ConnectionController conn;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);
  store = SettingsStore();
  await store.load();
  conn = ConnectionController(store);
  conn.token = store.getStr('token', '');
  _applyLanguage();
  store.addListener(_applyLanguage);
  runApp(const RemotionApp());
}

void _applyLanguage() {
  final lang = store.getStr('appearance.lang', 'system');
  String resolved = 'ru';
  if (lang == 'en' || lang == 'ru') {
    resolved = lang;
  } else {
    final locale = WidgetsBinding.instance.platformDispatcher.locale;
    resolved = locale.languageCode == 'ru' ? 'ru' : 'en';
  }
  L.lang = resolved;
}