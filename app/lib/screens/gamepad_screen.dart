import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/l10n.dart';
import '../main.dart';
import '../widgets/common.dart';

class GamepadProfileDef {
  final String id;
  final String name;
  final String controller; // xbox | ps
  final String layout; // standard | compact | custom
  final Map<String, dynamic>? custom;
  const GamepadProfileDef({required this.id, required this.name, required this.controller, required this.layout, this.custom});
}

class GamepadScreen extends StatefulWidget {
  const GamepadScreen({super.key});

  @override
  State<GamepadScreen> createState() => _GamepadScreenState();
}

class _GamepadScreenState extends State<GamepadScreen> {
  final Set<String> _pressed = {};
  double _lx = 0, _ly = 0, _rx = 0, _ry = 0, _lt = 0, _rt = 0;
  bool _dirty = false;
  Timer? _sender;
  Timer? _hintTimer;
  late GamepadProfileDef _profile;
  int _slot = 1;
  bool _showSwitchHint = false;
  StreamSubscription? _gyroSub;
  double _gyroX = 0, _gyroY = 0;

  List<GamepadProfileDef> get _profiles {
    final types = (conn.limit('gamepad.types', const {'xbox': true, 'ps': true}) as Map);
    final list = <GamepadProfileDef>[
      if (types['xbox'] != false)
        const GamepadProfileDef(id: 'xbox', name: 'Xbox', controller: 'xbox', layout: 'standard'),
      if (types['ps'] != false)
        const GamepadProfileDef(id: 'ps', name: 'PlayStation', controller: 'ps', layout: 'standard'),
      if (types['xbox'] != false)
        const GamepadProfileDef(id: 'compact', name: 'Компактный', controller: 'xbox', layout: 'compact'),
      ..._customDefs(),
    ];
    return list;
  }

  List<GamepadProfileDef> _customDefs() {
    final raw = store.synced('gamepad.custom_profiles', null) ?? store.get('gamepad.customProfiles', []);
    final defs = <GamepadProfileDef>[];
    if (raw is List) {
      for (final p in raw.whereType<Map>()) {
        final m = Map<String, dynamic>.from(p);
        defs.add(GamepadProfileDef(
          id: 'custom:${m['id']}',
          name: (m['name'] ?? 'Пользовательский').toString(),
          controller: (m['controller'] ?? 'xbox') == 'ps' ? 'ps' : 'xbox',
          layout: 'custom',
          custom: m,
        ));
      }
    }
    return defs;
  }

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    if (store.getBool('gamepad.blockGestures', true)) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
    if (store.getBool('gamepad.keepAwake', true)) WakelockPlus.enable();

    final list = _profiles;
    final defId = store.getStr('gamepad.lastProfile', store.getStr('gamepad.defaultProfile', 'xbox'));
    _profile = list.firstWhere((p) => p.id == defId, orElse: () => list.first);
    final slots = (conn.limit('gamepad.slots', 1) as num).toInt().clamp(1, 4);
    _slot = store.getInt('gamepad.slot', 1).clamp(1, slots);
    _switch(_profile, silent: true);
    final rate = (conn.limit('gamepad.rate_hz', 125) as num).toInt().clamp(30, 250);
    _sender = Timer.periodic(Duration(milliseconds: (1000 / rate).round()), (_) => _tick());
    _initGyro();
  }

  void _initGyro() {
    _gyroSub?.cancel();
    if (!store.getBool('gamepad.gyro', false)) return;
    _gyroSub = accelerometerEventStream().listen((e) {
      _gyroX = (-e.x / 9.81 * 100).clamp(-100.0, 100.0);
      _gyroY = (e.y / 9.81 * 100).clamp(-100.0, 100.0);
    });
  }

  @override
  void dispose() {
    _sender?.cancel();
    _hintTimer?.cancel();
    _gyroSub?.cancel();
    conn.send({'type': 'gamepad', 'action': 'release', 'slot': _slot});
    WakelockPlus.disable();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp, DeviceOrientation.portraitDown]);
    super.dispose();
  }

  void _switch(GamepadProfileDef p, {bool silent = false}) {
    final old = _profile.controller;
    _profile = p;
    _pressed.clear();
    _lx = _ly = _rx = _ry = _lt = _rt = 0;
    _dirty = true;
    store.put('gamepad.lastProfile', p.id);
    conn.send({'type': 'gamepad', 'action': 'switch', 'slot': _slot, 'profile': p.controller});
    if (!silent && old != p.controller) {
      setState(() => _showSwitchHint = true);
      _hintTimer?.cancel();
      _hintTimer = Timer(const Duration(seconds: 5), () {
        if (mounted) setState(() => _showSwitchHint = false);
      });
    }
  }

  void _tick() {
    if (!_dirty || !conn.connected) return;
    _dirty = false;
    final gyro = store.getBool('gamepad.gyro', false) && _profile.controller == 'ps';
    conn.send({
      'type': 'gamepad',
      'action': 'state',
      'slot': _slot,
      'profile': _profile.controller,
      's': {
        'b': _pressed.where((b) => !b.startsWith('key:')).toList(),
        'a': {
          'lx': _lx.round(),
          'ly': _ly.round(),
          'rx': (gyro ? _gyroX : _rx).round(),
          'ry': (gyro ? _gyroY : _ry).round(),
          'lt': _lt.round(),
          'rt': _rt.round(),
        },
      },
    });
  }

  void _setBtn(String id, bool down, {String? customKey}) {
    if (down) {
      if (customKey != null && customKey.isNotEmpty) {
        final parts = customKey.split('+').map((e) => e.trim().toLowerCase()).where((e) => e.isNotEmpty).toList();
        conn.send({'type': 'input.key', 'action': 'combo', 'keys': parts});
        HapticFeedback.selectionClick();
        return;
      }
      if (_pressed.add(id)) {
        _dirty = true;
        if (store.getBool('gamepad.haptic', true)) HapticFeedback.selectionClick();
      }
    } else {
      if (_pressed.remove(id)) _dirty = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    final locked = conn.connected && !conn.perm('gamepad');
    final scheme = Theme.of(context).colorScheme;
    final driverOk = conn.limit('gamepad.driver_installed', true) == true;
    return Scaffold(
      backgroundColor: const Color(0xFF0B0F15),
      body: SafeArea(
        child: locked
            ? EmptyState(icon: Icons.lock_outline, title: tr('Запрещено на ПК'), subtitle: tr('Запрещено в настройках на ПК'))
            : Stack(
                children: [
                  Positioned.fill(child: _buildLayout(scheme)),
                  _topBar(scheme),
                  if (!driverOk)
                    Positioned(
                      top: 54,
                      left: 0,
                      right: 0,
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                          decoration: BoxDecoration(color: const Color(0xFFEAB308).withValues(alpha: 0.18), borderRadius: BorderRadius.circular(10)),
                          child: const Text('Драйвер ViGEmBus не установлен на ПК — кнопки не попадут в игры',
                              style: TextStyle(color: Color(0xFFEAB308), fontSize: 12)),
                        ),
                      ),
                    ),
                  if (_showSwitchHint)
                    Positioned(
                      bottom: 14,
                      left: 0,
                      right: 0,
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          decoration: BoxDecoration(color: const Color(0xFF1F2833), borderRadius: BorderRadius.circular(12)),
                          child: const Text(
                            'Если игра не заметила смену геймпада — перезапустите её или заново выберите геймпад в настройках игры',
                            style: TextStyle(fontSize: 12),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
      ),
    );
  }

  Widget _topBar(ColorScheme scheme) {
    final profiles = _profiles;
    final slots = (conn.limit('gamepad.slots', 1) as num).toInt().clamp(1, 4);
    return Positioned(
      top: 4,
      left: 4,
      right: 4,
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.arrow_back_rounded, color: Colors.white70),
          ),
          Expanded(
            child: SizedBox(
              height: 38,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: profiles.length,
                separatorBuilder: (_, __) => const SizedBox(width: 6),
                itemBuilder: (_, i) {
                  final p = profiles[i];
                  final active = p.id == _profile.id;
                  return GestureDetector(
                    onTap: () => setState(() => _switch(p)),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: active ? scheme.primary : const Color(0xFF1B2430),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: active ? scheme.primary : Colors.white12),
                      ),
                      child: Row(
                        children: [
                          Icon(p.controller == 'ps' ? Icons.sports_esports : Icons.games_outlined,
                              size: 16, color: active ? Colors.white : Colors.white60),
                          const SizedBox(width: 6),
                          Text(p.name, style: TextStyle(color: active ? Colors.white : Colors.white70, fontWeight: FontWeight.w600, fontSize: 13)),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          if (slots > 1) ...[
            const SizedBox(width: 8),
            ...List.generate(slots, (i) {
              final n = i + 1;
              final active = _slot == n;
              return Padding(
                padding: const EdgeInsets.only(left: 4),
                child: GestureDetector(
                  onTap: () {
                    conn.send({'type': 'gamepad', 'action': 'release', 'slot': _slot});
                    setState(() {
                      _slot = n;
                      _pressed.clear();
                    });
                    store.put('gamepad.slot', n);
                    conn.send({'type': 'gamepad', 'action': 'switch', 'slot': _slot, 'profile': _profile.controller});
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                    decoration: BoxDecoration(
                      color: active ? Colors.white.withValues(alpha: 0.22) : Colors.white.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text('Игрок $n', style: TextStyle(fontSize: 11, color: active ? Colors.white : Colors.white54, fontWeight: FontWeight.w600)),
                  ),
                ),
              );
            }),
          ],
          const SizedBox(width: 4),
        ],
      ),
    );
  }

  Widget _buildLayout(ColorScheme scheme) {
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      final h = c.maxHeight;
      final s = math.min(w, h);
      final gp = _profile;
      if (gp.layout == 'custom') return _customLayout(w, h, s, gp.custom ?? {});
      final compact = gp.layout == 'compact';
      final ps = gp.controller == 'ps';
      final labels = ps ? ['✕', '○', '□', '△'] : ['A', 'B', 'X', 'Y'];
      final btnColor = ps ? const Color(0xFF2E7BD6) : const Color(0xFF22C59B);
      final accent = scheme.primary;
      final stickSize = s * (compact ? 0.30 : 0.33);
      final btnSize = s * (compact ? 0.135 : 0.105);
      final stickDead = store.getDouble('gamepad.stickDeadzone', 0.08).clamp(0.0, 0.4);
      final trigDead = store.getDouble('gamepad.triggerDeadzone', 0.05).clamp(0.0, 0.4);
      final stickSens = store.getDouble('gamepad.stickSensitivity', 1.0).clamp(0.4, 1.6);
      final analogTrig = store.getBool('gamepad.analogTriggers', true);

      final children = <Widget>[];

      final lStickPos = compact ? Offset(w * 0.28, h * 0.76) : Offset(w * 0.15, h * 0.66);
      final rStickPos = compact ? Offset(w * 0.72, h * 0.76) : Offset(w * 0.66, h * 0.76);
      children.add(_buildStick(lStickPos, stickSize, accent, 'L', stickDead, stickSens, (v) => _lx = v.dx, (v) => _ly = v, 'l3'));
      children.add(_buildStick(rStickPos, stickSize * (compact ? 1.0 : 0.9), accent, 'R', stickDead, stickSens, (v) => _rx = v.dx, (v) => _ry = v, 'r3'));

      final dpadSize = s * (compact ? 0.40 : 0.30);
      final dpadCenter = compact ? Offset(w * 0.19, h * 0.40) : Offset(w * 0.33, h * 0.74);
      children.add(Positioned(
        left: dpadCenter.dx - dpadSize / 2,
        top: dpadCenter.dy - dpadSize / 2,
        width: dpadSize,
        height: dpadSize,
        child: _DPad(
          size: dpadSize,
          color: accent,
          onChange: (dirs) {
            setState(() {
              for (final d in ['up', 'down', 'left', 'right']) {
                final id = 'dpad_$d';
                if (dirs.contains(d)) {
                  if (_pressed.add(id)) _dirty = true;
                } else {
                  if (_pressed.remove(id)) _dirty = true;
                }
              }
            });
          },
        ),
      ));

      final faceCenter = compact ? Offset(w * 0.80, h * 0.42) : Offset(w * 0.86, h * 0.62);
      final gap = btnSize * (compact ? 1.0 : 0.95);
      children.add(_faceButton(labels[3], faceCenter + Offset(0, -gap), btnSize, btnColor, 'y'));
      children.add(_faceButton(labels[0], faceCenter + Offset(0, gap), btnSize, btnColor, 'a'));
      children.add(_faceButton(labels[2], faceCenter + Offset(-gap, 0), btnSize, btnColor, 'x'));
      children.add(_faceButton(labels[1], faceCenter + Offset(gap, 0), btnSize, btnColor, 'b'));

      if (!compact) {
        final tw = w * 0.115;
        final th = h * 0.17;
        children.add(Positioned(
          left: w * 0.025,
          top: h * 0.17,
          width: tw,
          height: th,
          child: _Trigger(
            label: ps ? 'L2' : 'LT',
            color: accent,
            analog: analogTrig,
            deadZone: trigDead,
            onChange: (v) {
              _lt = v;
              _dirty = true;
            },
          ),
        ));
        children.add(Positioned(
          right: w * 0.025,
          top: h * 0.17,
          width: tw,
          height: th,
          child: _Trigger(
            label: ps ? 'R2' : 'RT',
            color: accent,
            analog: analogTrig,
            deadZone: trigDead,
            flip: true,
            onChange: (v) {
              _rt = v;
              _dirty = true;
            },
          ),
        ));
        children.add(_bumper(ps ? 'L1' : 'LB', 'lb', Offset(w * 0.025, h * 0.35), tw, h * 0.075, accent));
        children.add(_bumper(ps ? 'R1' : 'RB', 'rb', Offset(w - w * 0.025 - tw, h * 0.35), tw, h * 0.075, accent));
      }

      final svc = ps
          ? [['share', 'Share'], ['guide', 'PS'], ['start', 'Options']]
          : [['back', 'Back'], ['guide', 'Guide'], ['start', 'Start']];
      children.add(Positioned(
        left: 0,
        right: 0,
        bottom: h * 0.03,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: svc.map((e) {
            final id = e[0];
            final active = _pressed.contains(id);
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: _LabelButton(
                label: e[1],
                active: active,
                color: accent,
                onDown: () => setState(() => _setBtn(id, true)),
                onUp: () => setState(() => _setBtn(id, false)),
              ),
            );
          }).toList(),
        ),
      ));

      return Stack(children: children);
    });
  }

  Widget _buildStick(Offset center, double size, Color accent, String side, double dead, double sens,
      void Function(Offset) onX, void Function(double) onY, String btnId) {
    return Positioned(
      left: center.dx - size / 2,
      top: center.dy - size / 2,
      width: size,
      height: size,
      child: _Stick(
        size: size,
        color: accent,
        side: side,
        deadZone: dead,
        sensitivity: sens,
        onChange: (v) {
          setState(() {
            onX(v);
            onY(v.dy);
            _dirty = true;
          });
        },
        onPress: () {
          setState(() {
            _pressed.add(btnId);
            _dirty = true;
          });
          Future.delayed(const Duration(milliseconds: 130), () {
            if (mounted) setState(() => _pressed.remove(btnId));
            _dirty = true;
          });
        },
      ),
    );
  }

  Widget _faceButton(String label, Offset center, double size, Color color, String id) {
    final active = _pressed.contains(id);
    return Positioned(
      left: center.dx - size / 2,
      top: center.dy - size / 2,
      width: size,
      height: size,
      child: _RoundButton(
        label: label,
        active: active,
        color: color,
        onDown: () => setState(() => _setBtn(id, true)),
        onUp: () => setState(() => _setBtn(id, false)),
      ),
    );
  }

  Widget _bumper(String label, String id, Offset pos, double w, double h, Color accent) {
    final active = _pressed.contains(id);
    return Positioned(
      left: pos.dx,
      top: pos.dy,
      width: w,
      height: h,
      child: Listener(
        onPointerDown: (_) => setState(() => _setBtn(id, true)),
        onPointerUp: (_) => setState(() => _setBtn(id, false)),
        onPointerCancel: (_) => setState(() => _setBtn(id, false)),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 80),
          decoration: BoxDecoration(
            color: active ? accent : Colors.white.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white24),
          ),
          alignment: Alignment.center,
          child: Text(label, style: TextStyle(color: active ? Colors.white : Colors.white70, fontWeight: FontWeight.w700)),
        ),
      ),
    );
  }

  Widget _customLayout(double w, double h, double s, Map<String, dynamic> def) {
    final items = (def['items'] is List) ? def['items'] as List : const [];
    final accent = Theme.of(context).colorScheme.primary;
    return Stack(
      children: items.whereType<Map>().map((raw) {
        final it = Map<String, dynamic>.from(raw);
        final type = (it['type'] ?? 'btn').toString();
        final x = ((it['x'] is num) ? (it['x'] as num).toDouble() : 0.5) * w;
        final y = ((it['y'] is num) ? (it['y'] as num).toDouble() : 0.5) * h;
        final size = ((it['size'] is num) ? (it['size'] as num).toDouble() : 0.12) * s;
        final opacity = ((it['opacity'] is num) ? (it['opacity'] as num).toDouble() : 0.85).clamp(0.2, 1.0);
        final id = (it['id'] ?? '').toString();
        final label = (it['label'] ?? '').toString();
        final key = it['key']?.toString();
        Widget child;
        if (type == 'stick') {
          final side = id.endsWith('r') ? 'R' : 'L';
          child = _Stick(
            size: size,
            color: accent,
            side: side,
            deadZone: store.getDouble('gamepad.stickDeadzone', 0.08),
            sensitivity: store.getDouble('gamepad.stickSensitivity', 1.0),
            onChange: (v) {
              setState(() {
                if (side == 'L') {
                  _lx = v.dx;
                  _ly = v.dy;
                } else {
                  _rx = v.dx;
                  _ry = v.dy;
                }
                _dirty = true;
              });
            },
            onPress: () => _setBtn(side == 'L' ? 'l3' : 'r3', true),
          );
        } else if (type == 'dpad') {
          child = _DPad(
            size: size,
            color: accent,
            onChange: (dirs) {
              setState(() {
                for (final d in ['up', 'down', 'left', 'right']) {
                  dirs.contains(d) ? _pressed.add('dpad_$d') : _pressed.remove('dpad_$d');
                }
                _dirty = true;
              });
            },
          );
        } else if (type == 'trigger') {
          child = _Trigger(
            label: label,
            color: accent,
            analog: store.getBool('gamepad.analogTriggers', true),
            deadZone: store.getDouble('gamepad.triggerDeadzone', 0.05),
            onChange: (v) {
              setState(() {
                if (id.contains('l')) {
                  _lt = v;
                } else {
                  _rt = v;
                }
                _dirty = true;
              });
            },
          );
        } else {
          final active = _pressed.contains(id);
          child = _RoundButton(
            label: label.isEmpty ? '•' : label,
            active: active,
            color: accent,
            onDown: () => setState(() {
              if (key != null && key.isNotEmpty) {
                _setBtn('key:$id', true, customKey: key);
              } else {
                _setBtn(id, true);
              }
            }),
            onUp: () => setState(() => _setBtn(id, false)),
          );
        }
        return Positioned(
          left: x - size / 2,
          top: y - size / 2,
          width: type == 'trigger' ? size * 0.55 : size,
          height: type == 'trigger' ? size * 0.9 : size,
          child: Opacity(opacity: opacity, child: child),
        );
      }).toList(),
    );
  }
}

// ----------------------------------------------------------------- widgets

class _Stick extends StatefulWidget {
  final double size;
  final Color color;
  final String side;
  final double deadZone;
  final double sensitivity;
  final ValueChanged<Offset> onChange;
  final VoidCallback onPress;

  const _Stick({
    required this.size,
    required this.color,
    required this.side,
    required this.deadZone,
    required this.sensitivity,
    required this.onChange,
    required this.onPress,
  });

  @override
  State<_Stick> createState() => _StickState();
}

class _StickState extends State<_Stick> {
  Offset _knob = Offset.zero;
  Offset _startPos = Offset.zero;
  bool _moved = false;

  void _update(Offset local) {
    final center = Offset(widget.size / 2, widget.size / 2);
    final radius = widget.size * 0.30;
    var v = local - center;
    if (v.distance > radius) v = v / v.distance * radius;
    setState(() => _knob = v);
    var nx = v.dx / radius;
    var ny = v.dy / radius;
    final mag = math.sqrt(nx * nx + ny * ny);
    final dz = widget.deadZone;
    if (mag < dz) {
      widget.onChange(Offset.zero);
      return;
    }
    final scaled = ((mag - dz) / (1 - dz)).clamp(0.0, 1.0);
    final k = mag > 0 ? scaled / mag : 0.0;
    nx = (nx * k * widget.sensitivity).clamp(-1.0, 1.0);
    ny = (ny * k * widget.sensitivity).clamp(-1.0, 1.0);
    widget.onChange(Offset(nx * 100, ny * 100));
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.size * 0.30;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) {
        _moved = false;
        _startPos = e.localPosition;
        _update(e.localPosition);
      },
      onPointerMove: (e) {
        if ((e.localPosition - _startPos).distance > 5) _moved = true;
        _update(e.localPosition);
      },
      onPointerUp: (_) {
        if (!_moved) widget.onPress();
        setState(() => _knob = Offset.zero);
        widget.onChange(Offset.zero);
      },
      onPointerCancel: (_) {
        setState(() => _knob = Offset.zero);
        widget.onChange(Offset.zero);
      },
      child: CustomPaint(
        painter: _StickPainter(knob: _knob, color: widget.color, side: widget.side, radius: r),
        size: Size(widget.size, widget.size),
      ),
    );
  }
}

class _StickPainter extends CustomPainter {
  final Offset knob;
  final Color color;
  final String side;
  final double radius;
  _StickPainter({required this.knob, required this.color, required this.side, required this.radius});

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    canvas.drawCircle(c, radius + size.width * 0.06, Paint()..color = Colors.white.withValues(alpha: 0.045));
    canvas.drawCircle(c, radius, Paint()..color = Colors.white.withValues(alpha: 0.07));
    canvas.drawCircle(
        c,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = Colors.white.withValues(alpha: 0.18));
    final knobPos = c + knob;
    canvas.drawCircle(knobPos + const Offset(0, 3), radius * 0.52, Paint()..color = Colors.black.withValues(alpha: 0.35));
    canvas.drawCircle(knobPos, radius * 0.52, Paint()..color = color.withValues(alpha: 0.85));
    canvas.drawCircle(knobPos, radius * 0.30, Paint()..color = Colors.white.withValues(alpha: 0.22));
    final tp = TextPainter(
      text: TextSpan(
          text: side,
          style: TextStyle(
              color: Colors.white.withValues(alpha: 0.7), fontWeight: FontWeight.w800, fontSize: size.width * 0.10)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, knobPos - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant _StickPainter old) => old.knob != knob || old.color != color;
}

class _DPad extends StatefulWidget {
  final double size;
  final Color color;
  final ValueChanged<Set<String>> onChange;
  const _DPad({required this.size, required this.color, required this.onChange});

  @override
  State<_DPad> createState() => _DPadState();
}

class _DPadState extends State<_DPad> {
  Set<String> _dirs = {};

  void _update(Offset local) {
    final c = Offset(widget.size / 2, widget.size / 2);
    final v = local - c;
    final r = v.distance;
    final dead = widget.size * 0.10;
    final next = <String>{};
    if (r > dead) {
      final ax = v.dx.abs(), ay = v.dy.abs();
      if (ax > ay * 0.45) next.add(v.dx < 0 ? 'left' : 'right');
      if (ay > ax * 0.45) next.add(v.dy < 0 ? 'up' : 'down');
    }
    if (next.length != _dirs.length || !next.containsAll(_dirs)) {
      setState(() => _dirs = next);
      widget.onChange(next);
      HapticFeedback.selectionClick();
    }
  }

  void _end() {
    if (_dirs.isNotEmpty) {
      setState(() => _dirs = {});
      widget.onChange({});
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) => _update(e.localPosition),
      onPointerMove: (e) => _update(e.localPosition),
      onPointerUp: (_) => _end(),
      onPointerCancel: (_) => _end(),
      child: CustomPaint(
        painter: _DPadPainter(dirs: _dirs, color: widget.color),
        size: Size(widget.size, widget.size),
      ),
    );
  }
}

class _DPadPainter extends CustomPainter {
  final Set<String> dirs;
  final Color color;
  _DPadPainter({required this.dirs, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final arm = w * 0.30;
    final full = arm * 2;
    final c = Offset(w / 2, w / 2);
    final radius = Radius.circular(w * 0.07);
    final base = Paint()..color = Colors.white.withValues(alpha: 0.10);

    // Single plus shape: two bars, no overlapping squares.
    canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromCenter(center: c, width: arm, height: full), radius), base);
    canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromCenter(center: c, width: full, height: arm), radius), base);

    void highlight(String dir) {
      if (!dirs.contains(dir)) return;
      Offset off = Offset.zero;
      double bw = arm, bh = full * 0.5;
      switch (dir) {
        case 'up':
          off = Offset(0, -full * 0.25);
          bh = full * 0.5;
          break;
        case 'down':
          off = Offset(0, full * 0.25);
          bh = full * 0.5;
          break;
        case 'left':
          off = Offset(-full * 0.25, 0);
          bw = full * 0.5;
          bh = arm;
          break;
        case 'right':
          off = Offset(full * 0.25, 0);
          bw = full * 0.5;
          bh = arm;
          break;
      }
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: c + off, width: bw, height: bh), radius),
          Paint()..color = color);
    }

    for (final d in ['up', 'down', 'left', 'right']) {
      highlight(d);
    }

    void arrow(Offset offset, String dir, IconData icon) {
      final active = dirs.contains(dir);
      final tp = TextPainter(
        text: TextSpan(
          text: String.fromCharCode(icon.codePoint),
          style: TextStyle(
            fontFamily: icon.fontFamily,
            fontSize: w * 0.13,
            color: active ? Colors.white : Colors.white70,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, c + offset - Offset(tp.width / 2, tp.height / 2));
    }

    arrow(Offset(0, -full * 0.36), 'up', Icons.keyboard_arrow_up_rounded);
    arrow(Offset(0, full * 0.36), 'down', Icons.keyboard_arrow_down_rounded);
    arrow(Offset(-full * 0.36, 0), 'left', Icons.keyboard_arrow_left_rounded);
    arrow(Offset(full * 0.36, 0), 'right', Icons.keyboard_arrow_right_rounded);
  }

  @override
  bool shouldRepaint(covariant _DPadPainter old) => true;
}

class _RoundButton extends StatelessWidget {
  final String label;
  final bool active;
  final Color color;
  final VoidCallback onDown;
  final VoidCallback onUp;

  const _RoundButton({required this.label, required this.active, required this.color, required this.onDown, required this.onUp});

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (_) => onDown(),
      onPointerUp: (_) => onUp(),
      onPointerCancel: (_) => onUp(),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 70),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: active
                ? [color, color.withValues(alpha: 0.7)]
                : [Colors.white.withValues(alpha: 0.16), Colors.white.withValues(alpha: 0.06)],
          ),
          border: Border.all(color: active ? Colors.white.withValues(alpha: 0.7) : Colors.white.withValues(alpha: 0.2), width: 1.5),
          boxShadow: active ? [BoxShadow(color: color.withValues(alpha: 0.6), blurRadius: 16)] : null,
        ),
        alignment: Alignment.center,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Text(
              label,
              style: TextStyle(
                color: Colors.white.withValues(alpha: active ? 1 : 0.85),
                fontWeight: FontWeight.w800,
                fontSize: 17,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LabelButton extends StatelessWidget {
  final String label;
  final bool active;
  final Color color;
  final VoidCallback onDown;
  final VoidCallback onUp;
  const _LabelButton({required this.label, required this.active, required this.color, required this.onDown, required this.onUp});

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (_) => onDown(),
      onPointerUp: (_) => onUp(),
      onPointerCancel: (_) => onUp(),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 70),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: active ? color : Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white24),
        ),
        child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: active ? Colors.white : Colors.white70)),
      ),
    );
  }
}

class _Trigger extends StatefulWidget {
  final String label;
  final Color color;
  final bool analog;
  final double deadZone;
  final bool flip;
  final ValueChanged<double> onChange;

  const _Trigger({
    required this.label,
    required this.color,
    required this.analog,
    required this.deadZone,
    required this.onChange,
    this.flip = false,
  });

  @override
  State<_Trigger> createState() => _TriggerState();
}

class _TriggerState extends State<_Trigger> {
  double _value = 0;

  void _update(Offset local, Size size) {
    double f;
    if (widget.flip) {
      f = local.dy / size.height;
    } else {
      f = 1 - local.dy / size.height;
    }
    f = f.clamp(0.0, 1.0);
    double v;
    if (widget.analog) {
      final dz = widget.deadZone;
      v = f <= dz ? 0 : ((f - dz) / (1 - dz)).clamp(0.0, 1.0) * 100;
    } else {
      v = f > 0.2 ? 100 : 0;
    }
    setState(() => _value = v);
    widget.onChange(v);
  }

  void _end() {
    setState(() => _value = 0);
    widget.onChange(0);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final size = Size(c.maxWidth, c.maxHeight);
      return Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) => _update(e.localPosition, size),
        onPointerMove: (e) => _update(e.localPosition, size),
        onPointerUp: (_) => _end(),
        onPointerCancel: (_) => _end(),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white24),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              FractionallySizedBox(
                alignment: widget.flip ? Alignment.topCenter : Alignment.bottomCenter,
                heightFactor: (_value / 100).clamp(0.0, 1.0),
                child: Container(color: widget.color.withValues(alpha: 0.55)),
              ),
              Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Text(
                      _value > 0 ? '${widget.label} ${_value.round()}%' : widget.label,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    });
  }
}