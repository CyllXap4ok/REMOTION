import 'dart:convert';
import 'dart:typed_data';

import 'l10n.dart';

/// Decodes album-art data URIs and caches the resulting bytes so that the same
/// [Uint8List] instance (and therefore the same Flutter image-cache key) is
/// reused across rebuilds. Without this, every rebuild creates a new
/// MemoryImage and the decode never completes while media state updates.
final Map<String, Uint8List> _artCache = {};

Uint8List? artworkBytes(dynamic artwork) {
  if (artwork is! String || !artwork.contains(',')) return null;
  final cached = _artCache[artwork];
  if (cached != null) return cached;
  try {
    final bytes = base64Decode(artwork.substring(artwork.indexOf(',') + 1));
    if (_artCache.length > 8) _artCache.clear();
    _artCache[artwork] = bytes;
    return bytes;
  } catch (_) {
    return null;
  }
}

String pad2(int v) => v.toString().padLeft(2, '0');

String fmtDuration(num seconds) {
  final s = seconds.round().clamp(0, 360000);
  if (s >= 3600) {
    return '${s ~/ 3600}:${pad2((s % 3600) ~/ 60)}:${pad2(s % 60)}';
  }
  return '${pad2(s ~/ 60)}:${pad2(s % 60)}';
}

String fmtUptime(num seconds) {
  final s = seconds.round();
  final d = s ~/ 86400;
  final h = (s % 86400) ~/ 3600;
  final m = (s % 3600) ~/ 60;
  if (d > 0) return '$d д $h ч $m мин';
  if (h > 0) return '$h ч $m мин';
  return '$m мин';
}

String fmtCountdown(int seconds) {
  if (seconds < 0) seconds = 0;
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final s = seconds % 60;
  if (h > 0) return '${h} ч ${pad2(m)} мин ${pad2(s)} с';
  if (m > 0) return '${m} мин ${pad2(s)} с';
  return '$s с';
}

String fmtClock(DateTime t) => '${pad2(t.hour)}:${pad2(t.minute)}';

String fmtGb(num v) => '${v.toStringAsFixed(v >= 100 ? 0 : 1)} ГБ';

String fmtSpeed(num kb) {
  if (kb >= 1024) return '${(kb / 1024).toStringAsFixed(1)} МБ/с';
  return '${kb.toStringAsFixed(kb >= 100 ? 0 : 1)} КБ/с';
}

String fmtNum(num v, [int digits = 1]) {
  if (v == v.roundToDouble()) return v.toInt().toString();
  return v.toStringAsFixed(digits);
}

String shortName(String s, [int max = 18]) => s.length <= max ? s : '${s.substring(0, max - 1)}…';

String powerActionPast(String action) {
  switch (action) {
    case 'shutdown':
      return tr('Выключение');
    case 'restart':
      return tr('Перезагрузка');
    case 'sleep':
      return tr('Сон');
    case 'hibernate':
      return tr('Гибернация');
    case 'lock':
      return tr('Блокировка');
    default:
      return action;
  }
}