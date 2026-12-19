import 'dart:async';

import 'package:flutter/material.dart';

import '../core/l10n.dart';
import '../core/utils.dart';
import '../main.dart';
import '../widgets/common.dart';

class ScreenControlScreen extends StatefulWidget {
  const ScreenControlScreen({super.key});

  @override
  State<ScreenControlScreen> createState() => _ScreenControlScreenState();
}

class _ScreenControlScreenState extends State<ScreenControlScreen> {
  String _monitor = 'all';
  bool _dragging = false;
  double _dragValue = 0;
  DateTime _lastSent = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _sendTimer;
  double? _pendingValue;
  bool _draggingWarmth = false;
  double _warmthValue = 4500;
  Timer? _warmthTimer;

  @override
  void initState() {
    super.initState();
    _monitor = store.getStr('screen.defaultMonitor', 'all');
  }

  @override
  void dispose() {
    _sendTimer?.cancel();
    _warmthTimer?.cancel();
    super.dispose();
  }

  List<Map<String, dynamic>> _monitors() {
    final m = conn.screen['monitors'];
    if (m is List) return m.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    return [];
  }

  Future<void> _send(Map<String, dynamic> cmd) async {
    final res = await conn.request({'type': 'screen.cmd', ...cmd});
    if (res['ok'] != true && mounted) {
      showToast(context, (res['error'] ?? 'Не удалось применить настройку').toString(), error: true);
      conn.request({'type': 'screen.cmd', 'cmd': 'refresh'});
    }
  }

  void _brightnessInput(double v, {required bool finalSend}) {
    setState(() {
      _dragging = !finalSend;
      _dragValue = v;
    });
    if (finalSend) {
      _sendTimer?.cancel();
      _pendingValue = null;
      _send({'cmd': 'brightness', 'monitor': _monitor, 'value': v, 'final': true});
      return;
    }
    if (DateTime.now().difference(_lastSent).inMilliseconds >= 100) {
      _lastSent = DateTime.now();
      _pendingValue = null;
      conn.request({'type': 'screen.cmd', 'cmd': 'brightness', 'monitor': _monitor, 'value': v, 'final': false});
    } else {
      _pendingValue = v;
    }
    _sendTimer?.cancel();
    _sendTimer = Timer(const Duration(milliseconds: 100), () {
      if (_pendingValue != null) {
        final val = _pendingValue!;
        _pendingValue = null;
        _lastSent = DateTime.now();
        conn.request({'type': 'screen.cmd', 'cmd': 'brightness', 'monitor': _monitor, 'value': val, 'final': false});
      }
    });
  }

  void _warmthInput(double v, {required bool finalSend}) {
    setState(() {
      _draggingWarmth = !finalSend;
      _warmthValue = v;
    });
    if (finalSend) {
      _warmthTimer?.cancel();
      _send({'cmd': 'night_warmth', 'value': v.round()});
    } else {
      _warmthTimer?.cancel();
      _warmthTimer = Timer(const Duration(milliseconds: 120), () {
        conn.request({'type': 'screen.cmd', 'cmd': 'night_warmth', 'value': v.round()});
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('Экран'))),
      body: ListenableBuilder(
        listenable: Listenable.merge([conn, store]),
        builder: (context, _) {
          final scheme = Theme.of(context).colorScheme;
          if (conn.connected && !conn.perm('screen.enabled')) {
            return EmptyState(icon: Icons.lock_outline, title: tr('Запрещено на ПК'), subtitle: tr('Запрещено в настройках на ПК'));
          }
          final monitors = _monitors();
          if (!conn.connected && monitors.isEmpty) {
            return EmptyState(icon: Icons.desktop_access_disabled_outlined, title: tr('Нет связи'), subtitle: 'Подключитесь к ПК, чтобы управлять экранами');
          }
          if (monitors.isEmpty) {
            return EmptyState(icon: Icons.monitor_outlined, title: tr('Нет данных'), subtitle: 'Сервер не нашёл мониторов или элементы экрана отключены в настройках на ПК');
          }
          if (_monitor != 'all' && !monitors.any((m) => m['id'] == _monitor)) _monitor = 'all';
          final sel = _monitor == 'all' ? null : monitors.firstWhere((m) => m['id'] == _monitor);
          final brightMonitors = _monitor == 'all' ? monitors : [sel!];
          final avg = brightMonitors.where((m) => m['supports_brightness'] == true && m['brightness'] is num)
              .map((m) => (m['brightness'] as num).toDouble())
              .fold<double>(0, (a, b) => a + b);
          final cnt = brightMonitors.where((m) => m['supports_brightness'] == true && m['brightness'] is num).length;
          final serverVal = cnt > 0 ? avg / cnt : 0.0;
          final minB = (conn.limit('screen.min_brightness', 10) as num).toDouble().clamp(0.0, 100.0);
          final step = store.getInt('screen.brightnessStep', 5);
          final value = (_dragging ? _dragValue : serverVal).clamp(minB, 100.0);
          final canBrightness = conn.perm('screen.brightness');

          final nl = (conn.screen['night_light'] is Map) ? Map<String, dynamic>.from(conn.screen['night_light'] as Map) : <String, dynamic>{};
          final warmth = _draggingWarmth ? _warmthValue : ((nl['warmth'] is num) ? (nl['warmth'] as num).toDouble() : 4500.0);
          final filters = (conn.screen['filters'] is List) ? (conn.screen['filters'] as List).whereType<Map>().toList() : const [];
          final profiles = (conn.screen['profiles'] is List) ? (conn.screen['profiles'] as List).whereType<Map>().toList() : const [];
          final colorMode = (conn.screen['color_mode'] is Map) ? Map<String, dynamic>.from(conn.screen['color_mode'] as Map) : <String, dynamic>{};
          final showAdvanced = store.getBool('screen.showAdvanced', true);

          return ListView(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 28 + MediaQuery.paddingOf(context).bottom),
            children: [
              SizedBox(
                height: 40,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(tr('Все экраны')),
                        selected: _monitor == 'all',
                        onSelected: (_) => setState(() => _monitor = 'all'),
                      ),
                    ),
                    ...monitors.map((m) => Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text((m['name'] ?? '').toString()),
                            selected: _monitor == m['id'],
                            onSelected: (_) => setState(() => _monitor = m['id'].toString()),
                          ),
                        )),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.brightness_6_rounded, size: 20),
                        const SizedBox(width: 8),
                        Text(tr('Яркость'), style: Theme.of(context).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
                        const Spacer(),
                        Text('${value.round()}%',
                            style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800, color: scheme.primary)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        IconButton.filledTonal(
                          onPressed: canBrightness ? () => _brightnessInput((value - step).clamp(minB, 100.0), finalSend: true) : null,
                          icon: const Icon(Icons.remove_rounded),
                        ),
                        Expanded(
                          child: Slider(
                            value: value.clamp(minB, 100.0),
                            min: minB,
                            max: 100,
                            onChanged: canBrightness ? (v) => _brightnessInput(v, finalSend: false) : null,
                            onChangeEnd: canBrightness ? (v) => _brightnessInput(v, finalSend: true) : null,
                          ),
                        ),
                        IconButton.filledTonal(
                          onPressed: canBrightness ? () => _brightnessInput((value + step).clamp(minB, 100.0), finalSend: true) : null,
                          icon: const Icon(Icons.add_rounded),
                        ),
                      ],
                    ),
                    if (!canBrightness)
                      Text(tr('Запрещено в настройках на ПК'), style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
                    ...brightMonitors.map((m) {
                      final ok = m['supports_brightness'] == true;
                      final b = (m['brightness'] is num) ? (m['brightness'] as num).round() : 0;
                      return Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(child: Text(shortName((m['name'] ?? '').toString(), 26),
                                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13))),
                                Text(ok ? '$b%' : 'не поддерживается',
                                    style: TextStyle(fontSize: 12, color: ok ? scheme.onSurfaceVariant : const Color(0xFFEAB308))),
                              ],
                            ),
                            const SizedBox(height: 4),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: ok ? (b / 100).clamp(0.0, 1.0) : 0,
                                minHeight: 5,
                                backgroundColor: scheme.surfaceContainerHighest,
                                color: scheme.primary,
                              ),
                            ),
                            if (ok)
                              Padding(
                                padding: const EdgeInsets.only(top: 3),
                                child: Text(
                                  m['method'] == 'ddc' ? 'DDC/CI' : (m['method'] == 'wmi' ? 'WMI (встроенный экран)' : 'Нет аппаратной регулировки'),
                                  style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                                ),
                              ),
                          ],
                        ),
                      );
                    }),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const ServerBadge(),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text('Минимальная яркость на ПК: ${minB.round()}%',
                              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (showAdvanced && sel != null) ...[
                const SizedBox(height: 12),
                _hdrCard(context, sel),
              ],
              if (showAdvanced) ...[
                const SizedBox(height: 12),
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.nightlight_round, size: 20, color: scheme.primary),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Ночной режим', style: Theme.of(context).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
                                Text('Уменьшает долю синего в изображении', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                              ],
                            ),
                          ),
                          Switch(
                            value: nl['enabled'] == true,
                            onChanged: conn.perm('screen.night_light')
                                ? (v) async {
                                    final res = await conn.request({'type': 'screen.cmd', 'cmd': 'night_light', 'value': v});
                                    if (res['ok'] != true && mounted) showToast(context, (res['error'] ?? 'Ошибка').toString(), error: true);
                                  }
                                : null,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Text('Тёплость', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
                          const Spacer(),
                          Text('${warmth.round()} K', style: const TextStyle(fontWeight: FontWeight.w700)),
                        ],
                      ),
                      Slider(
                        value: warmth.clamp(2700.0, 6500.0),
                        min: 2700,
                        max: 6500,
                        divisions: 38,
                        onChanged: conn.perm('screen.night_light') ? (v) => _warmthInput(v, finalSend: false) : null,
                        onChangeEnd: conn.perm('screen.night_light') ? (v) => _warmthInput(v, finalSend: true) : null,
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text('Расписание', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
                      ),
                      const SizedBox(height: 6),
                      DropdownButtonFormField<String>(
                        initialValue: ['off', 'sunset', 'custom'].contains(nl['schedule_mode']) ? nl['schedule_mode'] as String : 'off',
                        isExpanded: true,
                        decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8)),
                        items: const [
                          DropdownMenuItem(value: 'off', child: Text('Выключено', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 'sunset', child: Text('С заката до рассвета', overflow: TextOverflow.ellipsis)),
                          DropdownMenuItem(value: 'custom', child: Text('Своё время', overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: conn.perm('screen.night_light')
                            ? (v) => _send({'cmd': 'night_schedule', 'mode': v})
                            : null,
                      ),
                      if (nl['schedule_mode'] == 'custom') ...[
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(child: _timeButton(context, 'Начало', (nl['schedule_start'] ?? '22:00').toString(), (t) => _send({'cmd': 'night_schedule', 'mode': 'custom', 'start': t, 'end': nl['schedule_end'] ?? '07:00'}))),
                            const SizedBox(width: 10),
                            Expanded(child: _timeButton(context, 'Окончание', (nl['schedule_end'] ?? '07:00').toString(), (t) => _send({'cmd': 'night_schedule', 'mode': 'custom', 'start': nl['schedule_start'] ?? '22:00', 'end': t}))),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Цвет', style: Theme.of(context).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 10),
                      _dropdownRow(context, 'Цветовой фильтр', conn.perm('screen.color_filters'), (conn.screen['filter'] ?? 'none').toString(),
                          filters.map((f) => MapEntry(f['id'].toString(), f['name'].toString())).toList(), (v) => _send({'cmd': 'color_filter', 'value': v})),
                      const SizedBox(height: 10),
                      _dropdownRow(context, 'Цветовой профиль (ICC)', conn.perm('screen.color_profile'), (conn.screen['profile'] ?? 'default').toString(),
                          profiles.map((f) => MapEntry(f['id'].toString(), f['name'].toString())).toList(), (v) => _send({'cmd': 'color_profile', 'value': v})),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('Цветовой режим монитора', style: TextStyle(fontSize: 13)),
                                if (colorMode['supported'] != true)
                                  Text((colorMode['reason'] ?? 'Недоступно').toString(), style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                              ],
                            ),
                          ),
                          DropdownButton<String>(
                            value: 'auto',
                            underline: const SizedBox(),
                            items: const [
                              DropdownMenuItem(value: 'auto', child: Text('Авто')),
                              DropdownMenuItem(value: 'srgb', child: Text('sRGB')),
                              DropdownMenuItem(value: 'native', child: Text('Родной')),
                            ],
                            onChanged: colorMode['supported'] == true ? (v) => _send({'cmd': 'color_mode', 'value': v}) : null,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _hdrCard(BuildContext context, Map<String, dynamic> mon) {
    final scheme = Theme.of(context).colorScheme;
    final hdr = (mon['hdr'] is Map) ? Map<String, dynamic>.from(mon['hdr'] as Map) : <String, dynamic>{};
    final supported = hdr['supported'] == true;
    final enabled = hdr['enabled'] == true;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.hdr_on_rounded, size: 22, color: supported ? scheme.primary : scheme.onSurfaceVariant),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('HDR', style: Theme.of(context).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
                    Text(
                      supported ? 'Расширенный динамический диапазон' : (hdr['reason'] ?? 'Монитор не поддерживает HDR').toString(),
                      style: TextStyle(fontSize: 12, color: supported ? scheme.onSurfaceVariant : const Color(0xFFEAB308)),
                    ),
                  ],
                ),
              ),
              Switch(
                value: enabled,
                onChanged: (supported && conn.perm('screen.hdr')) ? (v) => _send({'cmd': 'hdr', 'monitor': mon['id'], 'value': v}) : null,
              ),
            ],
          ),
          if (!supported)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('HDR недоступен: ' + (hdr['reason'] ?? 'монитор не поддерживает HDR').toString(),
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
            ),
        ],
      ),
    );
  }

  Widget _dropdownRow(BuildContext context, String label, bool enabled, String value, List<MapEntry<String, String>> items, void Function(String) onChanged) {
    final vals = items.map((e) => e.key).toList();
    return Row(
      children: [
        Expanded(child: Text(label, style: const TextStyle(fontSize: 13))),
        DropdownButton<String>(
          value: vals.contains(value) ? value : (vals.isNotEmpty ? vals.first : null),
          underline: const SizedBox(),
          items: items.map((e) => DropdownMenuItem(value: e.key, child: Text(e.value, style: const TextStyle(fontSize: 13)))).toList(),
          onChanged: enabled ? (v) { if (v != null) onChanged(v); } : null,
        ),
      ],
    );
  }

  Widget _timeButton(BuildContext context, String label, String value, void Function(String) onPicked) {
    return OutlinedButton(
      onPressed: () async {
        final parts = value.split(':');
        final initial = TimeOfDay(hour: int.tryParse(parts[0]) ?? 22, minute: int.tryParse(parts.length > 1 ? parts[1] : '0') ?? 0);
        final t = await showTimePicker(context: context, initialTime: initial);
        if (t != null) onPicked('${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}');
      },
      child: Column(
        children: [
          Text(label, style: const TextStyle(fontSize: 11)),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
        ],
      ),
    );
  }
}