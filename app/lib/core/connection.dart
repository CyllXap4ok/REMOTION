import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'store.dart';

enum ConnStatus { disconnected, connecting, connected, reconnecting, waitingPc }

class AppNotification {
  final String category;
  final String title;
  final String body;
  final DateTime ts;
  AppNotification(this.category, this.title, this.body, this.ts);
}

/// WebSocket (TLS) connection to the REMOTION server.
class ConnectionController extends ChangeNotifier {
  final SettingsStore store;
  ConnectionController(this.store);

  ConnStatus status = ConnStatus.disconnected;
  String? lastError;
  String host = '';
  int port = 47801;
  String pcName = '';
  String? token;
  Map<String, dynamic> welcome = {};
  Map<String, dynamic> synced = {};
  Map<String, dynamic> monitoring = {};
  Map<String, dynamic> media = {};
  Map<String, dynamic> screen = {};
  Map<String, dynamic> power = {};
  final Map<String, List<List<double>>> history = {};
  final Map<String, List<List<double>>> serverHistory = {};
  final List<AppNotification> notifications = [];
  final List<String> logs = [];
  bool expectOffline = false;

  WebSocket? _ws;
  StreamSubscription? _sub;
  Timer? _hb;
  Timer? _reconnectTimer;
  int _reqId = 1;
  final Map<int, Completer<Map<String, dynamic>>> _pending = {};
  Completer<void>? _authCompleter;
  bool _manual = false;
  bool _wantReconnect = false;
  int _attempt = 0;
  bool _authInFlight = false;

  bool get connected => status == ConnStatus.connected;
  Map<String, dynamic> get limits => (welcome['limits'] as Map?)?.cast<String, dynamic>() ?? {};
  Map<String, dynamic> get permissions =>
      (welcome['permissions'] as Map?)?.cast<String, dynamic>() ?? {};
  Map<String, dynamic> get serverSettings =>
      (welcome['server_settings'] as Map?)?.cast<String, dynamic>() ?? {};
  Map<String, dynamic> get profile =>
      (welcome['profile'] as Map?)?.cast<String, dynamic>() ?? {};
  Map<String, dynamic> get serverInfo =>
      (welcome['server'] as Map?)?.cast<String, dynamic>() ?? {};
  bool get readonly => welcome['readonly'] == true;

  bool perm(String path) {
    dynamic cur = permissions;
    for (final p in path.split('.')) {
      if (cur is Map && cur.containsKey(p)) {
        cur = cur[p];
      } else {
        return false;
      }
    }
    return cur == true;
  }

  dynamic limit(String path, [dynamic def]) {
    dynamic cur = limits;
    for (final p in path.split('.')) {
      if (cur is Map && cur.containsKey(p)) {
        cur = cur[p];
      } else {
        return def;
      }
    }
    return cur ?? def;
  }

  // ------------------------------------------------------------- identity
  String get deviceId {
    var id = store.getStr('device.id', '');
    if (id.isEmpty) {
      final rnd = Random.secure();
      id = List.generate(16, (_) => rnd.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
      store.put('device.id', id);
    }
    return id;
  }

  String get deviceName {
    final custom = store.getStr('device.name', '');
    if (custom.isNotEmpty) return custom;
    return Platform.isIOS ? 'iPhone REMOTION' : 'Android REMOTION';
  }

  String get deviceModel {
    try {
      return Platform.localHostname;
    } catch (_) {
      return Platform.operatingSystem;
    }
  }

  List<Map<String, dynamic>> get savedPcs {
    final v = store.get('pcs', []);
    if (v is List) {
      return v.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    return [];
  }

  void _rememberPc(String name, String h, int p) {
    final list = savedPcs;
    list.removeWhere((e) => e['host'] == h && e['port'] == p);
    list.insert(0, {'name': name, 'host': h, 'port': p, 'last': DateTime.now().millisecondsSinceEpoch});
    store.put('pcs', list.take(10).toList());
    store.put('connection.lastPc', '$h:$p');
    store.put('lastPc', '$h:$p');
  }

  Future<void> forgetPc(String h, int p) async {
    final list = savedPcs..removeWhere((e) => e['host'] == h && e['port'] == p);
    await store.put('pcs', list);
    if (store.getStr('lastPc', '') == '$h:$p') await store.put('lastPc', '');
    notifyListeners();
  }

  Future<void> renamePc(String h, int p, String newName) async {
    final list = savedPcs;
    for (final e in list) {
      if (e['host'] == h && e['port'] == p) e['name'] = newName;
    }
    await store.put('pcs', list);
    notifyListeners();
  }

  // ------------------------------------------------------------- connect
  Future<void> connect({
    required String h,
    int p = 47801,
    String? code,
    String? useToken,
    bool reconnect = false,
  }) async {
    await _closeSocket();
    _manual = false;
    _wantReconnect = true;
    _reconnectTimer?.cancel();
    host = h;
    port = p;
    if (!reconnect) {
      status = ConnStatus.connecting;
      lastError = null;
    }
    notifyListeners();
    try {
      final ctx = HttpClient()..connectionTimeout = const Duration(seconds: 5);
      ctx.badCertificateCallback = (cert, host, port) => true;
      final ws = await WebSocket.connect('wss://$h:$p', customClient: ctx)
          .timeout(const Duration(seconds: 7));
      _ws = ws;
      final completer = Completer<void>();
      _authCompleter = completer;
      _sub = ws.listen((data) => _onData(ws, data), onDone: () => _onDone(ws), onError: (_) => _onDone(ws), cancelOnError: false);
      final tok = useToken ?? token;
      _log('Подключение к $h:$p');
      _sendRaw({
        'type': 'hello',
        'protocol': 1,
        'device': {
          'id': deviceId,
          'name': deviceName,
          'model': deviceModel,
          'platform': Platform.isIOS ? 'ios' : 'android',
        },
        if (code != null && code.isNotEmpty) 'code': code,
        if (tok != null && tok.isNotEmpty) 'token': tok,
      });
      await completer.future.timeout(const Duration(seconds: 12));
    } on TimeoutException {
      lastError = 'Сервер не ответил вовремя';
      if (status != ConnStatus.connected) status = ConnStatus.disconnected;
      notifyListeners();
      rethrow;
    } catch (e) {
      if (status != ConnStatus.connected) {
        status = ConnStatus.disconnected;
        lastError ??= 'Не удалось подключиться к $h:$p';
      }
      notifyListeners();
      rethrow;
    }
  }

  Future<void> reconnectNow() async {
    if (host.isEmpty) return;
    _reconnectTimer?.cancel();
    status = ConnStatus.reconnecting;
    notifyListeners();
    try {
      await connect(h: host, p: port, useToken: token, reconnect: true);
    } catch (_) {
      _scheduleReconnect();
    }
  }

  Future<void> disconnect() async {
    _manual = true;
    _wantReconnect = false;
    _reconnectTimer?.cancel();
    expectOffline = false;
    await _closeSocket();
    status = ConnStatus.disconnected;
    welcome = {};
    notifyListeners();
    _log('Отключено вручную');
  }

  Future<void> _closeSocket() async {
    _hb?.cancel();
    _authInFlight = false;
    final c = _authCompleter;
    _authCompleter = null;
    if (c != null && !c.isCompleted) c.completeError('closed');
    await _sub?.cancel();
    _sub = null;
    try {
      await _ws?.close();
    } catch (_) {}
    _ws = null;
    for (final p in _pending.values) {
      if (!p.isCompleted) p.complete({'ok': false, 'error': 'Нет связи с ПК'});
    }
    _pending.clear();
  }

  void _onDone(WebSocket ws) {
    if (!identical(ws, _ws)) return;
    _ws = null;
    _hb?.cancel();
    final wasConnected = status == ConnStatus.connected;
    final c = _authCompleter;
    _authCompleter = null;
    if (c != null && !c.isCompleted) c.completeError('Соединение закрыто');
    if (_manual || !_wantReconnect) {
      status = ConnStatus.disconnected;
      notifyListeners();
      return;
    }
    if (status == ConnStatus.connecting && !wasConnected) {
      status = ConnStatus.disconnected;
      notifyListeners();
      return;
    }
    _log('Соединение потеряно');
    status = expectOffline ? ConnStatus.waitingPc : ConnStatus.reconnecting;
    _notify('connection_lost', 'Связь с ПК потеряна', expectOffline ? 'ПК завершает работу и скоро станет доступен' : 'Попытка переподключения…');
    notifyListeners();
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (_manual || !_wantReconnect) return;
    _reconnectTimer?.cancel();
    _attempt++;
    final delay = Duration(milliseconds: min(5000, 800 + _attempt * 400));
    _reconnectTimer = Timer(delay, () async {
      if (_manual || !_wantReconnect) return;
      if (_ws != null) return;
      try {
        await connect(h: host, p: port, useToken: token, reconnect: true);
      } catch (_) {
        _scheduleReconnect();
      }
    });
  }

  void _startHeartbeat() {
    _hb?.cancel();
    _hb = Timer.periodic(const Duration(seconds: 10), (_) {
      _sendRaw({'type': 'ping', 'ts': DateTime.now().millisecondsSinceEpoch});
    });
  }

  // ------------------------------------------------------------ messages
  void _sendRaw(Map<String, dynamic> m) {
    try {
      _ws?.add(jsonEncode(m));
    } catch (_) {}
  }

  void send(Map<String, dynamic> m) => _sendRaw(m);

  Future<Map<String, dynamic>> request(Map<String, dynamic> m, {Duration timeout = const Duration(seconds: 8)}) {
    final id = _reqId++;
    final payload = Map<String, dynamic>.from(m)..['id'] = id;
    final completer = Completer<Map<String, dynamic>>();
    _pending[id] = completer;
    if (_ws == null) {
      _pending.remove(id);
      return Future.value({'ok': false, 'error': 'Нет связи с ПК'});
    }
    _sendRaw(payload);
    return completer.future.timeout(timeout, onTimeout: () {
      _pending.remove(id);
      return {'ok': false, 'error': 'ПК не ответил вовремя'};
    });
  }

  void _completeAck(Map<String, dynamic> msg) {
    final id = msg['id'];
    if (id is int && _pending.containsKey(id)) {
      final c = _pending.remove(id)!;
      if (!c.isCompleted) c.complete(msg);
    } else if (msg['ok'] == false && msg['error'] != null) {
      _notify('error', 'Ошибка', msg['error'].toString());
    }
  }

  void _onData(WebSocket ws, dynamic raw) {
    if (!identical(ws, _ws)) return;
    Map<String, dynamic> msg;
    try {
      msg = Map<String, dynamic>.from(jsonDecode(raw as String) as Map);
    } catch (_) {
      return;
    }
    switch (msg['type']) {
      case 'welcome':
        welcome = msg;
        token = msg['token'] as String? ?? token;
        if (token != null && token!.isNotEmpty) {
          store.put('token', token);
        }
        pcName = (msg['server']?['name'] ?? host).toString();
        synced = Map<String, dynamic>.from((msg['synced'] as Map?) ?? {});
        store.setSynced(synced);
        status = ConnStatus.connected;
        expectOffline = false;
        _attempt = 0;
        lastError = null;
        _startHeartbeat();
        _rememberPc(pcName, host, port);
        _log('Подключено к $pcName ($host:$port)');
        _notify('connection', 'Подключено', '$pcName • ${msg['server']?['os'] ?? ''}');
        _sendRaw({'type': 'subscribe', 'channels': ['monitoring', 'media', 'screen', 'power']});
        final ac = _authCompleter;
        _authCompleter = null;
        if (ac != null && !ac.isCompleted) ac.complete();
        notifyListeners();
        break;
      case 'auth_error':
        final reason = (msg['reason'] ?? 'Ошибка подключения').toString();
        lastError = reason;
        _log('Ошибка авторизации: $reason');
        if (status == ConnStatus.connected) {
          // access revoked / server restarted with reset
          _wantReconnect = false;
          _manual = true;
          status = ConnStatus.disconnected;
          welcome = {};
          try {
            _ws?.close();
          } catch (_) {}
          notifyListeners();
        } else {
          final ac = _authCompleter;
          _authCompleter = null;
          if (ac != null && !ac.isCompleted) ac.completeError(reason);
        }
        break;
      case 'ack':
        _completeAck(msg);
        break;
      case 'state.monitoring':
        final d = msg['data'];
        if (d is Map) {
          monitoring = Map<String, dynamic>.from(d);
          _appendHistory(monitoring);
          notifyListeners();
        }
        break;
      case 'state.media':
        final d = msg['data'];
        if (d is Map) {
          media = Map<String, dynamic>.from(d);
          notifyListeners();
        }
        break;
      case 'state.screen':
        final d = msg['data'];
        if (d is Map) {
          screen = Map<String, dynamic>.from(d);
          notifyListeners();
        }
        break;
      case 'state.power':
        final d = msg['data'];
        if (d is Map) {
          power = Map<String, dynamic>.from(d);
          notifyListeners();
        }
        break;
      case 'monitoring.history':
        final metrics = msg['metrics'];
        if (metrics is Map) {
          metrics.forEach((k, v) {
            if (v is List) {
              serverHistory[k.toString()] = v
                  .whereType<List>()
                  .map((p) => p.length >= 2 ? [double.tryParse(p[0].toString()) ?? 0, double.tryParse(p[1].toString()) ?? 0] : null)
                  .whereType<List<double>>()
                  .toList();
            }
          });
          notifyListeners();
        }
        break;
      case 'settings':
        welcome = {...msg};
        if (msg['synced'] is Map) {
          synced = Map<String, dynamic>.from(msg['synced'] as Map);
          store.setSynced(synced);
        }
        _log('Настройки сервера обновлены (профиль: ${msg['profile']?['name'] ?? ''})');
        notifyListeners();
        break;
      case 'synced':
        if (msg['synced'] is Map) {
          synced = Map<String, dynamic>.from(msg['synced'] as Map);
          store.setSynced(synced);
          notifyListeners();
        }
        break;
      case 'notify':
        _notify((msg['category'] ?? 'info').toString(), (msg['title'] ?? '').toString(), (msg['body'] ?? '').toString());
        break;
      case 'event':
        if (msg['name'] == 'devices_changed') notifyListeners();
        break;
      case 'pong':
        break;
    }
  }

  void _appendHistory(Map<String, dynamic> m) {
    final flat = m['flat'];
    final ts = (m['ts'] is num) ? (m['ts'] as num).toDouble() / 1000.0 : DateTime.now().millisecondsSinceEpoch / 1000.0;
    if (flat is Map) {
      flat.forEach((k, v) {
        if (v is num) {
          final list = history.putIfAbsent(k.toString(), () => []);
          if (list.isNotEmpty && list.last[0] == ts) {
            list.last[1] = v.toDouble();
          } else {
            list.add([ts, v.toDouble()]);
          }
          while (list.length > 3700) {
            list.removeAt(0);
          }
        }
      });
    }
  }

  List<List<double>> series(String metric, {int seconds = 60}) {
    final list = history[metric];
    if (list == null || list.isEmpty) return const [];
    final cutoff = DateTime.now().millisecondsSinceEpoch / 1000.0 - seconds;
    final lastTs = list.last[0];
    final cut = min(cutoff, lastTs - seconds);
    return list.where((p) => p[0] >= cut).toList();
  }

  void _notify(String category, String title, String body) {
    notifications.insert(0, AppNotification(category, title, body, DateTime.now()));
    if (notifications.length > 100) notifications.removeLast();
    notifyListeners();
  }

  void _log(String s) {
    final t = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    logs.insert(0, '${two(t.hour)}:${two(t.minute)}:${two(t.second)}  $s');
    if (logs.length > 300) logs.removeLast();
  }

  Future<void> syncSet(Map<String, dynamic> patch) async {
    // optimistic local update, server copy follows
    send({'type': 'sync.set', 'data': patch});
  }

  Future<List<Map<String, dynamic>>> discover({int port = 47800, Duration wait = const Duration(seconds: 3)}) async {
    final results = <String, Map<String, dynamic>>{};
    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;
      socket.listen((event) {
        if (event == RawSocketEvent.read) {
          final dg = socket!.receive();
          if (dg == null) return;
          try {
            final m = jsonDecode(utf8.decode(dg.data));
            if (m is Map && m['remotion'] == 'server') {
              final hostIp = dg.address.address;
              final key = '$hostIp:${m['port']}';
              results[key] = {
                'name': m['name'] ?? hostIp,
                'host': hostIp,
                'port': m['port'] ?? 47801,
                'version': m['version'] ?? '',
                'protocol': m['protocol'] ?? 1,
              };
            }
          } catch (_) {}
        }
      });
      final probe = utf8.encode('REMOTION_DISCOVER');
      final targets = <InternetAddress>[
        InternetAddress('255.255.255.255'),
        for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4, includeLoopback: false))
          for (final a in i.addresses)
            if (a.rawAddress.length == 4) _broadcastOf(a),
      ];
      for (var k = 0; k < 3; k++) {
        for (final t in targets) {
          try {
            socket.send(probe, t, port);
          } catch (_) {}
        }
        await Future.delayed(const Duration(milliseconds: 500));
      }
      await Future.delayed(wait);
    } catch (_) {
    } finally {
      socket?.close();
    }
    return results.values.toList();
  }

  static InternetAddress _broadcastOf(InternetAddress a) {
    // Use /24 broadcast as a good default for home networks.
    final b = a.rawAddress;
    return InternetAddress('${b[0]}.${b[1]}.${b[2]}.255');
  }
}