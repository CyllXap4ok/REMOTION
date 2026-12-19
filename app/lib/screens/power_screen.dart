import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/l10n.dart';
import '../core/utils.dart';
import '../main.dart';
import '../widgets/common.dart';
import '../core/connection.dart';

class PowerScreen extends StatefulWidget {
  const PowerScreen({super.key});

  @override
  State<PowerScreen> createState() => _PowerScreenState();
}

class _PowerScreenState extends State<PowerScreen> {
  Timer? _ticker;
  bool _busy = false;
  String? _statusText;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  int _remaining(Map sched) {
    var rem = (sched['remaining'] is num) ? (sched['remaining'] as num).toInt() : 0;
    final ts = (conn.power['ts'] is num) ? (conn.power['ts'] as num).toInt() : 0;
    if (ts > 0) rem -= ((DateTime.now().millisecondsSinceEpoch - ts) / 1000).round();
    return rem < 0 ? 0 : rem;
  }

  Future<bool> _confirmDialog(String title, String text, {String okLabel = 'Подтвердить'}) async {
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(text, style: const TextStyle(height: 1.4)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Отмена'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(okLabel)),
        ],
      ),
    );
    return res == true;
  }

  Future<void> _runAction(String action) async {
    if (_busy) return;
    final label = powerActionPast(action);
    final needConfirm = action == 'shutdown' || action == 'restart' || store.getBool('power.confirm.$action', true);
    if (needConfirm) {
      final ok = await _confirmDialog('$label?', action == 'shutdown'
          ? 'ПК выключится. Несохранённые данные могут быть потеряны.'
          : (action == 'restart'
              ? 'ПК перезагрузится. Программы будут закрыты.'
              : (action == 'lock' ? 'Сеанс Windows будет заблокирован.' : 'ПК перейдёт в режим «$label». Соединение прервётся.')));
      if (!ok) return;
    }
    setState(() {
      _busy = true;
      _statusText = 'Команда отправлена…';
    });
    HapticFeedback.mediumImpact();
    final res = await conn.request({'type': 'power.cmd', 'cmd': action}, timeout: const Duration(seconds: 35));
    if (!mounted) return;
    setState(() {
      _busy = false;
      _statusText = res['ok'] == true ? (action == 'shutdown' || action == 'restart' ? 'ПК завершает работу' : 'Команда выполнена') : null;
    });
    if (res['ok'] != true) {
      showToast(context, (res['error'] ?? 'Ошибка').toString(), error: true);
    } else {
      if (action == 'shutdown' || action == 'restart') {
        conn.expectOffline = true;
      }
      showToast(context, _statusText ?? 'Команда отправлена');
    }
  }

  Future<void> _cancelSchedule() async {
    final sched = conn.power['schedule'];
    final actionLabel = sched is Map ? powerActionPast((sched['action'] ?? '').toString()).toLowerCase() : 'действие';
    if (store.getBool('power.confirmCancel', false)) {
      final ok = await _confirmDialog('Отменить ${actionLabel}?', 'Обратный отсчёт будет остановлен, ПК продолжит работу.');
      if (!ok) return;
    }
    final res = await conn.request({'type': 'power.cmd', 'cmd': 'cancel'});
    if (!mounted) return;
    if (res['ok'] == true) {
      showToast(context, (res['error'] ?? 'Запланированное действие отменено').toString());
    } else {
      showToast(context, (res['error'] ?? 'Не удалось отменить').toString(), error: true);
    }
  }

  Future<void> _openScheduleSheet(String action) async {
    final existing = conn.power['schedule'];
    final res = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ScheduleSheet(action: action, replaceExisting: existing is Map),
    );
    if (res != null && mounted) {
      showToast(context, res);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('Питание'))),
      body: ListenableBuilder(
        listenable: Listenable.merge([conn, store]),
        builder: (context, _) {
          final scheme = Theme.of(context).colorScheme;
          if (conn.connected && !conn.perm('power.enabled')) {
            return EmptyState(
              icon: Icons.lock_outline,
              title: tr('Запрещено на ПК'),
              subtitle: '${tr('Запрещено в настройках на ПК')}. Управление питанием отключено в профиле сервера.',
            );
          }
          final p = conn.power;
          final sched = p['schedule'];
          final status = p['status']?.toString() ?? '';
          final actions = (p['actions'] is Map) ? Map<String, dynamic>.from(p['actions'] as Map) : <String, dynamic>{};
          final schedAllowed = (p['schedule_allowed'] is Map) ? Map<String, dynamic>.from(p['schedule_allowed'] as Map) : <String, dynamic>{};
          final minDelay = (p['min_delay_min'] is num) ? (p['min_delay_min'] as num).toInt() : 1;
          final maxHorizon = (p['max_horizon_h'] is num) ? (p['max_horizon_h'] as num).toInt() : 24;
          final wol = (p['wol'] is Map) ? Map<String, dynamic>.from(p['wol'] as Map) : <String, dynamic>{};
          final sleeping = status == 'sleeping' || conn.status == ConnStatus.waitingPc;
          final shutting = status == 'shutting_down' || conn.expectOffline;

          String statusLabel;
          Color statusColor;
          if (conn.status == ConnStatus.waitingPc) {
            statusLabel = tr('ПК в спящем режиме');
            statusColor = const Color(0xFF4C8DFF);
          } else if (!conn.connected) {
            statusLabel = tr('Нет связи');
            statusColor = const Color(0xFF8A94A6);
          } else if (shutting) {
            statusLabel = tr('ПК завершает работу');
            statusColor = const Color(0xFFEAB308);
          } else if (sleeping) {
            statusLabel = tr('ПК в спящем режиме');
            statusColor = const Color(0xFF4C8DFF);
          } else {
            statusLabel = tr('Подключено');
            statusColor = const Color(0xFF22C59B);
          }

          return ListView(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 28 + MediaQuery.paddingOf(context).bottom),
            children: [
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const IconBadge(icon: Icons.computer_rounded, color: Color(0xFF4C8DFF), size: 42),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(conn.pcName.isNotEmpty ? conn.pcName : 'ПК',
                                  style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                              Text('Время работы: ${fmtUptime((p['uptime'] is num) ? p['uptime'] as num : 0)}',
                                  style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(color: statusColor.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(10)),
                          child: Text(statusLabel, style: TextStyle(color: statusColor, fontSize: 12, fontWeight: FontWeight.w700)),
                        ),
                      ],
                    ),
                    if (_statusText != null) ...[
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          if (_busy) const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                          if (_busy) const SizedBox(width: 8),
                          if (!_busy) const Icon(Icons.info_outline, size: 16),
                          if (!_busy) const SizedBox(width: 8),
                          Text(_statusText!, style: const TextStyle(fontWeight: FontWeight.w600)),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              if (sched is Map && store.getBool('power.showScheduleCard', true)) ...[
                const SizedBox(height: 12),
                _scheduleCard(context, Map<String, dynamic>.from(sched)),
              ],
              if (sleeping && !shutting && wol['enabled'] == true && conn.perm('power.wol')) ...[
                const SizedBox(height: 12),
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.bedtime_outlined, color: Color(0xFF4C8DFF)),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text('ПК находится в спящем режиме. Если пробуждение по сети настроено, его можно разбудить.',
                                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13, height: 1.4)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: _busy
                              ? null
                              : () async {
                                  final res = await conn.request({'type': 'power.cmd', 'cmd': 'wol'});
                                  if (mounted) {
                                    showToast(context, res['ok'] == true ? 'Пакет пробуждения отправлен' : (res['error'] ?? 'Ошибка').toString(),
                                        error: res['ok'] != true);
                                  }
                                },
                          icon: const Icon(Icons.wifi_tethering_rounded),
                          label: Text(tr('Пробудить ПК')),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              SectionHeader('Немедленные действия'),
              GridView.count(
                crossAxisCount: 3,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 0.82,
                children: [
                  _actionTile(context, 'sleep', Icons.bedtime_outlined, const Color(0xFF4C8DFF), actions['sleep'] == true, 'Запрещено в настройках на ПК', () => _runAction('sleep')),
                  _actionTile(context, 'hibernate', Icons.download_for_offline_outlined, const Color(0xFF8B5CF6), actions['hibernate'] == true, 'Запрещено в настройках на ПК', () => _runAction('hibernate')),
                  _actionTile(context, 'restart', Icons.restart_alt_rounded, const Color(0xFFEAB308), actions['restart'] == true, 'Запрещено в настройках на ПК', () => _runAction('restart')),
                  _actionTile(context, 'shutdown', Icons.power_settings_new_rounded, const Color(0xFFF04A6A), actions['shutdown'] == true, 'Запрещено в настройках на ПК', () => _runAction('shutdown')),
                  _actionTile(context, 'lock', Icons.lock_outline_rounded, const Color(0xFF22C59B), actions['lock'] == true, 'Запрещено в настройках на ПК', () => _runAction('lock')),
                  _actionTile(context, 'cancel', Icons.cancel_outlined, const Color(0xFF93A4BA), (p['allow_cancel'] == true) && sched is Map || shutting, 'Нет активного задания', _cancelSchedule),
                ],
              ),
              SectionHeader('Запланированные действия'),
              if (p['warning'] == true)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      Icon(Icons.info_outline, size: 15, color: scheme.onSurfaceVariant),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text('На ПК заранее появится предупреждение с обратным отсчётом (${p['warning_seconds'] ?? 60} с).',
                            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                      ),
                    ],
                  ),
                ),
              _scheduleButton(context, 'restart', tr('Запланировать перезагрузку'), Icons.restart_alt_rounded, schedAllowed['restart'] == true, schedAllowed['enabled'] == true, minDelay, maxHorizon),
              _scheduleButton(context, 'shutdown', tr('Запланировать выключение'), Icons.power_settings_new_rounded, schedAllowed['shutdown'] == true, schedAllowed['enabled'] == true, minDelay, maxHorizon),
              _scheduleButton(context, 'sleep', tr('Запланировать сон'), Icons.bedtime_outlined, schedAllowed['sleep'] == true, schedAllowed['enabled'] == true, minDelay, maxHorizon),
              _scheduleButton(context, 'hibernate', tr('Запланировать гибернацию'), Icons.download_for_offline_outlined, schedAllowed['hibernate'] == true, schedAllowed['enabled'] == true, minDelay, maxHorizon),
              const SizedBox(height: 8),
              Text('Минимальная задержка: $minDelay мин • горизонт планирования: $maxHorizon ч. Задание хранится на сервере и выполняется, даже если приложение закрыто.',
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant, height: 1.4)),
            ],
          );
        },
      ),
    );
  }

  Widget _scheduleCard(BuildContext context, Map<String, dynamic> s) {
    final scheme = Theme.of(context).colorScheme;
    final accent = const Color(0xFFEAB308);
    final at = (s['at'] is num) ? (s['at'] as num).toInt() : 0;
    final dt = DateTime.fromMillisecondsSinceEpoch(at);
    final rem = _remaining(s);
    final action = (s['action'] ?? '').toString();
    final today = DateTime.now();
    final isToday = dt.year == today.year && dt.month == today.month && dt.day == today.day;
    final dayLabel = isToday ? tr('Сегодня') : tr('Завтра');
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: accent.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.timer_outlined, color: accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text('${powerActionPast(action)}: $dayLabel, ${fmtClock(dt)}',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('До выполнения осталось', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                    const SizedBox(height: 2),
                    Text(fmtCountdown(rem),
                        style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, color: accent, fontFeatures: const [FontFeature.tabularFigures()])),
                  ],
                ),
              ),
              FilledButton.tonalIcon(
                onPressed: (conn.power['allow_cancel'] == true) ? _cancelSchedule : null,
                icon: const Icon(Icons.close_rounded),
                label: Text(tr('Отменить')),
                style: FilledButton.styleFrom(
                  backgroundColor: accent.withValues(alpha: 0.22),
                  foregroundColor: accent,
                  minimumSize: const Size(0, 44),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _actionTile(BuildContext context, String id, IconData icon, Color color, bool allowed, String disabledHint, VoidCallback onTap) {
    final scheme = Theme.of(context).colorScheme;
    return Opacity(
      opacity: allowed ? 1 : 0.45,
      child: Material(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: (_busy || !allowed || !conn.connected) ? null : onTap,
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(color: color.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(14)),
                  child: Icon(allowed ? icon : Icons.lock_outline, color: color, size: 20),
                ),
                const SizedBox(height: 6),
                Text(
                  id == 'cancel' ? 'Отмена задания' : powerActionPast(id),
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
                if (!allowed)
                  Text(disabledHint, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 9, color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _scheduleButton(BuildContext context, String action, String label, IconData icon, bool allowedAction, bool allowedSchedule, int minDelay, int maxHorizon) {
    final allowed = allowedAction && allowedSchedule && conn.connected;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Opacity(
        opacity: allowed ? 1 : 0.5,
        child: AppCard(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          onTap: allowed ? () => _openScheduleSheet(action) : null,
          child: Row(
            children: [
              IconBadge(icon: icon, color: scheme.primary, size: 38),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
                    if (!allowed)
                      Text(allowedSchedule ? tr('Запрещено в настройках на ПК') : 'Планирование запрещено в настройках на ПК',
                          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

class _ScheduleSheet extends StatefulWidget {
  final String action;
  final bool replaceExisting;
  const _ScheduleSheet({required this.action, required this.replaceExisting});

  @override
  State<_ScheduleSheet> createState() => _ScheduleSheetState();
}

class _ScheduleSheetState extends State<_ScheduleSheet> {
  bool _modeIn = true;
  int _presetMinutes = 30;
  final _customCtrl = TextEditingController(text: '45');
  bool _custom = false;
  TimeOfDay _time = TimeOfDay.now();
  Timer? _tick;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final later = now.add(const Duration(minutes: 30));
    _time = TimeOfDay(hour: later.hour, minute: later.minute);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _customCtrl.dispose();
    super.dispose();
  }

  DateTime get _target {
    final now = DateTime.now();
    if (_modeIn) {
      final mins = _custom ? (int.tryParse(_customCtrl.text.trim()) ?? 0) : _presetMinutes;
      return now.add(Duration(minutes: mins));
    }
    var t = DateTime(now.year, now.month, now.day, _time.hour, _time.minute);
    if (!t.isAfter(now)) t = t.add(const Duration(days: 1));
    return t;
  }

  String get _verb {
    switch (widget.action) {
      case 'shutdown':
        return 'ПК будет выключен';
      case 'restart':
        return 'ПК будет перезагружен';
      case 'sleep':
        return 'ПК перейдёт в спящий режим';
      case 'hibernate':
        return 'ПК перейдёт в режим гибернации';
      default:
        return 'ПК: ${widget.action}';
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final minDelay = (conn.power['min_delay_min'] is num) ? (conn.power['min_delay_min'] as num).toInt() : 1;
    final maxHorizon = (conn.power['max_horizon_h'] is num) ? (conn.power['max_horizon_h'] as num).toInt() : 24;
    final now = DateTime.now();
    final target = _target;
    final diff = target.difference(now);
    final valid = diff.inSeconds >= minDelay * 60 - 1 && diff.inSeconds <= maxHorizon * 3600;
    String? validationError;
    if (!valid) {
      validationError = diff.inSeconds < minDelay * 60
          ? 'Минимальная задержка — $minDelay мин'
          : 'Максимальный горизонт планирования — $maxHorizon ч';
    }
    final isToday = target.year == now.year && target.month == now.month && target.day == now.day;
    final dayLabel = isToday ? tr('Сегодня') : tr('Завтра');
    final durH = diff.inHours;
    final durM = diff.inMinutes % 60;
    final durText = durH > 0 ? '$durH ч $durM мин' : '$durM мин';

    final presets = <(String, int)>[
      ('5 мин', 5), ('10 мин', 10), ('15 мин', 15), ('30 мин', 30),
      ('1 ч', 60), ('2 ч', 120), ('4 ч', 240),
    ];

    return Padding(
      padding: EdgeInsets.fromLTRB(
          18, 0, 18, 18 + MediaQuery.of(context).viewInsets.bottom + MediaQuery.of(context).padding.bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Запланировать: ${widget.action == 'shutdown' ? 'выключение' : (widget.action == 'restart' ? 'перезагрузка' : (widget.action == 'sleep' ? 'сон' : 'гибернация'))}',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: true, label: Text(tr('Через')), icon: const Icon(Icons.hourglass_bottom_rounded)),
                ButtonSegment(value: false, label: Text('В «время»'), icon: const Icon(Icons.schedule_rounded)),
              ],
              selected: {_modeIn},
              onSelectionChanged: (s) => setState(() => _modeIn = s.first),
            ),
            const SizedBox(height: 14),
            if (_modeIn) ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ...presets.map((p) => ChoiceChip(
                        label: Text(p.$1),
                        selected: !_custom && _presetMinutes == p.$2,
                        onSelected: (_) => setState(() {
                          _custom = false;
                          _presetMinutes = p.$2;
                        }),
                      )),
                  ChoiceChip(
                    label: const Text('Своё'),
                    selected: _custom,
                    onSelected: (_) => setState(() => _custom = true),
                  ),
                ],
              ),
              if (_custom) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: _customCtrl,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(labelText: 'Минут до действия', suffixText: 'мин'),
                  onChanged: (_) => setState(() {}),
                ),
              ],
            ] else ...[
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        final t = await showTimePicker(context: context, initialTime: _time);
                        if (t != null) setState(() => _time = t);
                      },
                      icon: const Icon(Icons.access_time_rounded),
                      label: Text('${fmtClock(DateTime(2000, 1, 1, _time.hour, _time.minute))}'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(14)),
                    child: Text(dayLabel, style: const TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
              if (!valid && diff.inSeconds < minDelay * 60)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('Указанное время уже прошло — действие будет запланировано на завтра ($dayLabel).',
                      style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                ),
            ],
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(16)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('$_verb в ${fmtClock(target)}, через $durText', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                  if (widget.replaceExisting) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        const Icon(Icons.warning_amber_rounded, size: 16, color: Color(0xFFEAB308)),
                        const SizedBox(width: 6),
                        const Expanded(
                          child: Text('Текущее запланированное действие будет заменено новым.',
                              style: TextStyle(color: Color(0xFFEAB308), fontSize: 12)),
                        ),
                      ],
                    ),
                  ],
                  if (validationError != null) ...[
                    const SizedBox(height: 6),
                    Text(validationError, style: const TextStyle(color: Color(0xFFFF6B6B), fontSize: 12)),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _sending ? null : () => Navigator.pop(context),
                    child: Text(tr('Отмена')),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: FilledButton.icon(
                    onPressed: (!valid || _sending)
                        ? null
                        : () async {
                            setState(() => _sending = true);
                            final res = await conn.request({
                              'type': 'power.cmd',
                              'cmd': 'schedule',
                              'action': widget.action,
                              'at': target.millisecondsSinceEpoch,
                            });
                            if (!context.mounted) return;
                            if (res['ok'] == true) {
                              HapticFeedback.mediumImpact();
                              Navigator.pop(context, 'Действие запланировано на ${fmtClock(target)}');
                            } else {
                              setState(() => _sending = false);
                              showToast(context, (res['error'] ?? 'Не удалось запланировать').toString(), error: true);
                            }
                          },
                    icon: _sending
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.event_available_rounded),
                    label: Text(tr('Запланировать')),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}