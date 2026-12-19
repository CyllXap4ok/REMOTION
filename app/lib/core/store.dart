import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Local phone settings + synchronized server-side copies.
class SettingsStore extends ChangeNotifier {
  static const _key = 'remotion_settings_v1';

  SharedPreferences? _sp;
  Map<String, dynamic> _data = {};
  Map<String, dynamic> _synced = {};

  Future<void> load() async {
    _sp = await SharedPreferences.getInstance();
    final raw = _sp!.getString(_key);
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) _data = Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    _synced =
        Map<String, dynamic>.from((_data['synced'] is Map) ? _data['synced'] as Map : {});
  }

  Map<String, dynamic> get all => _data;

  dynamic _dig(Map<String, dynamic> m, String path) {
    dynamic cur = m;
    for (final p in path.split('.')) {
      if (cur is Map && cur.containsKey(p)) {
        cur = cur[p];
      } else {
        return null;
      }
    }
    return cur;
  }

  void _put(Map<String, dynamic> m, String path, dynamic value) {
    final parts = path.split('.');
    Map<String, dynamic> cur = m;
    for (var i = 0; i < parts.length - 1; i++) {
      final next = cur[parts[i]];
      if (next is Map<String, dynamic>) {
        cur = next;
      } else if (next is Map) {
        cur[parts[i]] = Map<String, dynamic>.from(next);
        cur = cur[parts[i]] as Map<String, dynamic>;
      } else {
        cur[parts[i]] = <String, dynamic>{};
        cur = cur[parts[i]] as Map<String, dynamic>;
      }
    }
    cur[parts.last] = value;
  }

  dynamic get(String key, [dynamic def]) {
    final v = _dig(_data, key);
    return v ?? def;
  }

  bool getBool(String key, bool def) => get(key, def) == true;
  String getStr(String key, String def) => (get(key, def) ?? def).toString();

  double getDouble(String key, double def) {
    final v = get(key, def);
    return v is num ? v.toDouble() : def;
  }

  int getInt(String key, int def) {
    final v = get(key, def);
    return v is num ? v.toInt() : def;
  }

  List<String> getList(String key, List<String> def) {
    final v = get(key, def);
    return v is List ? v.map((e) => e.toString()).toList() : def;
  }

  Future<void> put(String key, dynamic value) async {
    _put(_data, key, value);
    notifyListeners();
    await _persist();
  }

  Future<void> remove(String key) async {
    final parts = key.split('.');
    dynamic cur = _data;
    for (var i = 0; i < parts.length - 1; i++) {
      if (cur is Map) cur = cur[parts[i]];
    }
    if (cur is Map) cur.remove(parts.last);
    notifyListeners();
    await _persist();
  }

  void setSynced(Map<String, dynamic> s) {
    _synced = Map<String, dynamic>.from(s);
    _data['synced'] = _synced;
    notifyListeners();
    _persist();
  }

  dynamic synced(String path, [dynamic def]) => _dig(_synced, path) ?? def;

  num syncedNum(String path, num def) {
    final v = _dig(_synced, path);
    return v is num ? v : def;
  }

  List<String> syncedList(String path, List<String> def) {
    final v = _dig(_synced, path);
    return v is List ? v.map((e) => e.toString()).toList() : def;
  }

  Future<void> resetAll() async {
    final deviceId = _data['device.id'];
    _data = {};
    if (deviceId != null) _data['device.id'] = deviceId;
    _synced = {};
    notifyListeners();
    await _persist();
  }

  Future<void> _persist() async {
    try {
      await _sp?.setString(_key, jsonEncode(_data));
    } catch (_) {}
  }
}