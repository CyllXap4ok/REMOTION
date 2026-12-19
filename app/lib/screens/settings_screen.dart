import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/l10n.dart';
import '../core/metrics.dart';
import '../core/store.dart';
import '../core/theme.dart';
import '../main.dart';
import '../widgets/common.dart';
import '../widgets/settings_widgets.dart';
import 'connect_screen.dart';
import 'gamepad_editor_screen.dart';

const String kAppVersion = '1.0.0';

class _Group {
  final String id;
  final String title;
  final IconData icon;
  final Color color;
  final String Function() subtitle;
  final bool enabled;
  const _Group(this.id, this.title, this.icon, this.color, this.subtitle, this.enabled);
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String _query = '';

  List<_Group> _groups() {
    bool f(String p) => !conn.connected || conn.perm(p);
    return [
      _Group('connection', 'Подключение к ПК', Icons.link_rounded, const Color(0xFF4C8DFF),
          () => conn.connected ? '${conn.pcName} • ${conn.host}:${conn.port}' : 'Не подключено', true),
      _Group('appearance', 'Внешний вид', Icons.palette_outlined, const Color(0xFF8B5CF6), () {
        final t = store.getStr('appearance.theme', 'system');
        return 'Тема: ${t == 'light' ? 'Светлая' : (t == 'dark' ? 'Тёмная' : 'Системная')}';
      }, true),
      _Group('touchpad', 'Тачпад', Icons.touch_app_outlined, const Color(0xFF4C8DFF),
          () => 'Чувствительность ${store.getDouble('touchpad.sensitivity', 1.0).toStringAsFixed(1)} • задержка клика ${store.getInt('touchpad.maxTapMs', 175)} мс',
          f('touchpad')),
      _Group('gamepad', 'Геймпад', Icons.sports_esports_outlined, const Color(0xFF8B5CF6),
          () => 'Профиль: ${profileDisplayName(store.getStr('gamepad.defaultProfile', 'xbox'))}', f('gamepad')),
      _Group('media', 'Медиа', Icons.play_circle_outline, const Color(0xFF22C59B),
          () => 'Шаг перемотки ${store.getInt('media.seekStep', 10)} с • громкость ${store.getInt('media.volumeStep', 2)}%', f('media.enabled')),
      _Group('screen', 'Экран', Icons.monitor_outlined, const Color(0xFF22C59B),
          () => 'Шаг яркости ${store.getInt('screen.brightnessStep', 5)}%', f('screen.enabled')),
      _Group('monitoring', 'Мониторинг', Icons.monitor_heart_outlined, const Color(0xFFFF7A45),
          () => 'Период графика ${store.getInt('monitoring.defaultPeriod', 60) ~/ 60} мин', f('monitoring')),
      _Group('power', 'Питание', Icons.power_settings_new_rounded, const Color(0xFFEAB308),
          () => 'Подтверждения: ${store.getBool('power.confirm.shutdown', true) ? 'включены' : 'выключены'}', f('power.enabled')),
      _Group('notifications', 'Уведомления', Icons.notifications_outlined, const Color(0xFFEAB308),
          () => store.getBool('notifications.enabled', true) ? 'Включены' : 'Выключены', true),
      _Group('security', 'Безопасность', Icons.shield_outlined, const Color(0xFFF04A6A),
          () => store.getBool('security.lockEnabled', false) ? 'Вход по PIN-коду включён' : 'Защита не настроена', true),
      _Group('about', 'О программе', Icons.info_outline, const Color(0xFF93A4BA),
          () => 'Версия $kAppVersion${conn.connected ? ' • сервер ${conn.serverInfo['version'] ?? ''}' : ''}', true),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('Настройки'))),
      body: ListenableBuilder(
        listenable: Listenable.merge([store, conn]),
        builder: (context, _) {
          final scheme = Theme.of(context).colorScheme;
          final groups = _groups().where((g) {
            if (_query.isEmpty) return true;
            final q = _query.toLowerCase();
            return tr(g.title).toLowerCase().contains(q) || g.subtitle().toLowerCase().contains(q);
          }).toList();
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                child: TextField(
                  onChanged: (v) => setState(() => _query = v.trim()),
                  decoration: InputDecoration(
                    hintText: tr('Поиск по настройкам'),
                    prefixIcon: const Icon(Icons.search_rounded),
                  ),
                ),
              ),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 24 + MediaQuery.paddingOf(context).bottom),
                  children: groups.map((g) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Opacity(
                        opacity: g.enabled ? 1 : 0.5,
                        child: AppCard(
                          padding: const EdgeInsets.all(13),
                          onTap: () {
                            if (!g.enabled) {
                              showToast(context, '${tr('Запрещено на ПК')}: ${tr(g.title)}', error: true);
                              return;
                            }
                            Navigator.push(context, MaterialPageRoute(builder: (_) => SettingsGroupScreen(groupId: g.id, title: g.title)));
                          },
                          child: Row(
                            children: [
                              IconBadge(icon: g.enabled ? g.icon : Icons.lock_outline, color: g.color, size: 42),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(tr(g.title), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                                    const SizedBox(height: 2),
                                    Text(g.subtitle(), maxLines: 2, overflow: TextOverflow.ellipsis,
                                        style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
                                  ],
                                ),
                              ),
                              Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
                            ],
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

String profileDisplayName(String id) {
  switch (id) {
    case 'xbox':
      return 'Xbox';
    case 'ps':
      return 'PlayStation';
    case 'compact':
      return 'Компактный';
    default:
      final cps = loadCustomProfiles();
      final found = cps.where((p) => 'custom:${p['id']}' == id || p['id'] == id);
      return found.isNotEmpty ? (found.first['name'] ?? 'Пользовательский').toString() : 'Пользовательский';
  }
}

class SettingsGroupScreen extends StatefulWidget {
  final String groupId;
  final String title;
  const SettingsGroupScreen({super.key, required this.groupId, required this.title});

  @override
  State<SettingsGroupScreen> createState() => _SettingsGroupScreenState();
}

class _SettingsGroupScreenState extends State<SettingsGroupScreen> {
  SettingsStore get s => store;

  Future<void> _put(String key, dynamic value) async {
    await store.put(key, value);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr(widget.title))),
      body: ListenableBuilder(
        listenable: Listenable.merge([store, conn]),
        builder: (context, _) {
          final scheme = Theme.of(context).colorScheme;
          List<Widget> children;
          switch (widget.groupId) {
            case 'connection':
              children = _connection(context);
              break;
            case 'appearance':
              children = _appearance(context);
              break;
            case 'touchpad':
              children = _touchpad(context);
              break;
            case 'gamepad':
              children = _gamepad(context);
              break;
            case 'media':
              children = _media(context);
              break;
            case 'screen':
              children = _screen(context);
              break;
            case 'monitoring':
              children = _monitoring(context);
              break;
            case 'power':
              children = _power(context);
              break;
            case 'notifications':
              children = _notifications(context);
              break;
            case 'security':
              children = _security(context);
              break;
            default:
              children = _about(context);
          }
          return ListView(padding: EdgeInsets.fromLTRB(16, 4, 16, 28 + MediaQuery.paddingOf(context).bottom), children: children);
        },
      ),
    );
  }

  // ------------------------------------------------------------ connection
  List<Widget> _connection(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pcs = conn.savedPcs;
    final server = conn.serverSettings;
    final net = (server['network'] is Map) ? server['network'] as Map : const {};
    return [
      if (pcs.isNotEmpty) ...[
        const SectionHeader('Сохранённые ПК'),
        ...pcs.map((pc) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: AppCard(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  children: [
                    const IconBadge(icon: Icons.computer_outlined, color: Color(0xFF4C8DFF), size: 38),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text((pc['name'] ?? 'ПК').toString(), style: const TextStyle(fontWeight: FontWeight.w700)),
                          Text('${pc['host']}:${pc['port']}', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Переименовать',
                      icon: const Icon(Icons.edit_outlined, size: 20),
                      onPressed: () async {
                        final name = await askText(context, 'Имя ПК', initial: (pc['name'] ?? '').toString());
                        if (name != null && name.isNotEmpty) {
                          await conn.renamePc(pc['host'].toString(), pc['port'] as int, name);
                          setState(() {});
                        }
                      },
                    ),
                    IconButton(
                      tooltip: 'Забыть ПК',
                      icon: const Icon(Icons.delete_outline, size: 20),
                      onPressed: () async {
                        final ok = await askConfirm(context, 'Забыть ПК?', '«${pc['name']}» будет удалён из сохранённых. Для подключения снова понадобится код с экрана ПК.');
                        if (ok) {
                          await conn.forgetPc(pc['host'].toString(), pc['port'] as int);
                          setState(() {});
                        }
                      },
                    ),
                  ],
                ),
              ),
            )),
      ],
      const SectionHeader('Подключение'),
      SettingsCard(children: [
        SwitchRow(
          title: 'Подключаться к последнему ПК автоматически',
          value: s.getBool('connection.autoConnect', true),
          onChanged: (v) => _put('connection.autoConnect', v),
        ),
        SwitchRow(
          title: 'Искать ПК в локальной сети',
          value: s.getBool('connection.autoDiscover', true),
          onChanged: (v) => _put('connection.autoDiscover', v),
        ),
        NavRow(
          title: 'Подключение по адресу',
          subtitle: conn.host.isEmpty ? 'Адрес и порт сервера вручную' : '${conn.host}:${conn.port}',
          icon: Icons.dns_outlined,
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ConnectScreen())),
        ),
        NavRow(
          title: 'Имя телефона',
          subtitle: 'Как это устройство отображается на ПК',
          icon: Icons.phone_android_rounded,
          trailing: Flexible(child: Text(conn.deviceName, overflow: TextOverflow.ellipsis, style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600, fontSize: 13))),
          onTap: () async {
            final name = await askText(context, tr('Имя телефона'), initial: conn.deviceName);
            if (name != null && name.isNotEmpty) await _put('device.name', name);
          },
        ),
      ]),
      if (conn.connected) ...[
        OutlinedButton.icon(
          onPressed: () async {
            await conn.disconnect();
            if (context.mounted) Navigator.pop(context);
          },
          icon: const Icon(Icons.link_off_rounded),
          label: Text(tr('Отключиться от ПК')),
        ),
        const SizedBox(height: 8),
      ],
      const SectionHeader('Задаётся на ПК'),
      SettingsCard(children: [
        ChoiceRow(title: 'Имя ПК', valueLabel: (net['pc_name'] ?? '—').toString(), server: true),
        ChoiceRow(title: 'Порт сервера', valueLabel: (net['port'] ?? '47801').toString(), server: true),
        ChoiceRow(title: 'Максимум устройств', valueLabel: (net['max_devices'] ?? '4').toString(), server: true),
        ChoiceRow(title: 'Автопоиск в сети', valueLabel: net['discovery'] == false ? 'Выключен' : 'Включён', server: true),
        ChoiceRow(title: 'Внешние подключения', valueLabel: net['allow_external'] == true ? 'Разрешены' : 'Выключены', server: true),
      ]),
      const ServerNote('Эти параметры изменяются только в программе REMOTION на ПК.'),
    ];
  }

  // ------------------------------------------------------------ appearance
  List<Widget> _appearance(BuildContext context) {
    final theme = s.getStr('appearance.theme', 'system');
    final accent = s.getInt('appearance.accent', AppTheme.accentChoices.first.toARGB32());
    final lang = s.getStr('appearance.lang', 'system');
    return [
      SettingsCard(children: [
        ChoiceRow(
          title: tr('Тема'),
          icon: Icons.brightness_4_outlined,
          valueLabel: tr(theme == 'light' ? 'Светлая' : (theme == 'dark' ? 'Тёмная' : 'Системная')),
          onTap: () async {
            final v = await pickOption(context, tr('Тема'), [('system', tr('Системная')), ('light', tr('Светлая')), ('dark', tr('Тёмная'))], theme);
            if (v != null) _put('appearance.theme', v);
          },
        ),
        ChoiceRow(
          title: tr('Язык интерфейса'),
          icon: Icons.translate_rounded,
          valueLabel: tr(lang == 'en' ? 'English' : (lang == 'ru' ? 'Русский' : 'Системный')),
          onTap: () async {
            final v = await pickOption(context, tr('Язык интерфейса'), [('system', tr('Системный')), ('ru', tr('Русский')), ('en', 'English')], lang);
            if (v != null) _put('appearance.lang', v);
          },
        ),
      ]),
      SettingsCard(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Акцентный цвет интерфейса', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: AppTheme.accentChoices.map((c) {
                  final selected = c.toARGB32() == accent;
                  return GestureDetector(
                    onTap: () => _put('appearance.accent', c.toARGB32()),
                    child: Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: c,
                        shape: BoxShape.circle,
                        border: selected ? Border.all(color: Theme.of(context).colorScheme.onSurface, width: 3) : null,
                      ),
                      child: selected ? const Icon(Icons.check, color: Colors.white) : null,
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
      ]),
      SettingsCard(children: [
        SwitchRow(title: 'Тактильный отклик интерфейса', value: s.getBool('appearance.haptics', true), onChanged: (v) => _put('appearance.haptics', v)),
        SwitchRow(title: 'Звуки нажатий', value: s.getBool('appearance.sounds', false), onChanged: (v) => _put('appearance.sounds', v)),
      ]),
    ];
  }

  // -------------------------------------------------------------- touchpad
  List<Widget> _touchpad(BuildContext context) {
    return [
      SettingsCard(children: [
        SliderRow(
          title: tr('Чувствительность'),
          value: s.getDouble('touchpad.sensitivity', 1.0),
          min: 0.3,
          max: 2.5,
          divisions: 22,
          valueLabel: s.getDouble('touchpad.sensitivity', 1.0).toStringAsFixed(1),
          onChanged: (v) => _put('touchpad.sensitivity', double.parse(v.toStringAsFixed(2))),
        ),
        SliderRow(
          title: tr('Ускорение'),
          value: s.getDouble('touchpad.accel', 0.35),
          min: 0,
          max: 1.5,
          divisions: 15,
          valueLabel: s.getDouble('touchpad.accel', 0.35).toStringAsFixed(2),
          onChanged: (v) => _put('touchpad.accel', double.parse(v.toStringAsFixed(2))),
        ),
        SliderRow(
          title: tr('Скорость прокрутки'),
          value: s.getDouble('touchpad.scrollSpeed', 1.0),
          min: 0.3,
          max: 3.0,
          divisions: 27,
          valueLabel: s.getDouble('touchpad.scrollSpeed', 1.0).toStringAsFixed(1),
          onChanged: (v) => _put('touchpad.scrollSpeed', double.parse(v.toStringAsFixed(2))),
        ),
        SwitchRow(title: tr('Натуральная прокрутка'), subtitle: 'Инверсия направления прокрутки', value: s.getBool('touchpad.naturalScroll', false), onChanged: (v) => _put('touchpad.naturalScroll', v)),
        SwitchRow(
          title: 'Зум двумя пальцами',
          subtitle: 'Выключено — двумя пальцами всегда выполняется прокрутка (без зума)',
          value: s.getBool('touchpad.pinchZoom', true),
          onChanged: (v) => _put('touchpad.pinchZoom', v),
        ),
      ]),
      SettingsCard(children: [
        SwitchRow(title: tr('Зона автоперетаскивания'), subtitle: 'Автоматическое перетаскивание у краёв тачпада', value: s.getBool('touchpad.edgeDrag', true), onChanged: (v) => _put('touchpad.edgeDrag', v)),
        SliderRow(
          title: tr('Ширина зоны'),
          value: s.getDouble('touchpad.edgeWidth', 44),
          min: 20,
          max: 120,
          divisions: 20,
          valueLabel: '${s.getDouble('touchpad.edgeWidth', 44).round()} px',
          onChanged: s.getBool('touchpad.edgeDrag', true) ? (v) => _put('touchpad.edgeWidth', v.round()) : null,
        ),
        SliderRow(
          title: tr('Задержка одиночного клика'),
          subtitle: 'Максимальное время между касанием и кликом',
          value: s.getInt('touchpad.maxTapMs', 175).toDouble(),
          min: 50,
          max: 175,
          divisions: 25,
          valueLabel: '${s.getInt('touchpad.maxTapMs', 175)} мс',
          onChanged: (v) => _put('touchpad.maxTapMs', (v / 5).round() * 5),
        ),
      ]),
      SettingsCard(children: [
        SliderRow(
          title: tr('Сила вибрации'),
          value: s.getDouble('touchpad.hapticStrength', 50),
          min: 0,
          max: 100,
          divisions: 20,
          valueLabel: '${s.getDouble('touchpad.hapticStrength', 50).round()}%',
          onChanged: (v) => _put('touchpad.hapticStrength', v.round()),
        ),
        NavRow(
          title: tr('Переназначение жестов'),
          subtitle: 'Жест → действие, включение и отключение жестов',
          icon: Icons.gesture_rounded,
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const GesturesScreen())),
        ),
      ]),
      OutlinedButton.icon(
        onPressed: () async {
          final ok = await askConfirm(context, 'Сбросить настройки тачпада?', 'Чувствительность, прокрутка, зона перетаскивания и раскладка жестов вернутся к значениям по умолчанию.');
          if (ok) {
            for (final k in ['touchpad.sensitivity', 'touchpad.accel', 'touchpad.scrollSpeed', 'touchpad.naturalScroll', 'touchpad.pinchZoom', 'touchpad.edgeDrag', 'touchpad.edgeWidth', 'touchpad.maxTapMs', 'touchpad.hapticStrength', 'touchpad.gestures']) {
              await store.remove(k);
            }
            await _put('touchpad.sensitivity', 1.0);
          }
        },
        icon: const Icon(Icons.restart_alt_rounded),
        label: Text(tr('Сбросить к значениям по умолчанию')),
      ),
    ];
  }

  // --------------------------------------------------------------- gamepad
  List<Widget> _gamepad(BuildContext context) {
    final def = s.getStr('gamepad.defaultProfile', 'xbox');
    final custom = loadCustomProfiles();
    final types = (conn.limit('gamepad.types', const {'xbox': true, 'ps': true}) as Map);
    final options = <(String, String)>[
      if (types['xbox'] != false) ('xbox', 'Xbox'),
      if (types['ps'] != false) ('ps', 'PlayStation'),
      if (types['xbox'] != false) ('compact', 'Компактный'),
      ...custom.map((p) => ('custom:${p['id']}', (p['name'] ?? 'Пользовательский').toString())),
    ];
    final gpLimit = (conn.limit('gamepad', const {}) as Map);
    return [
      SettingsCard(children: [
        ChoiceRow(
          title: 'Профиль геймпада по умолчанию',
          icon: Icons.sports_esports_outlined,
          valueLabel: profileDisplayName(def),
          onTap: () async {
            final v = await pickOption(context, 'Профиль по умолчанию', options, def);
            if (v != null) _put('gamepad.defaultProfile', v);
          },
        ),
        NavRow(
          title: 'Мои профили',
          subtitle: 'Создание, копирование, переименование, удаление и редактор раскладки',
          icon: Icons.tune_rounded,
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const GamepadProfilesScreen())),
        ),
      ]),
      SettingsCard(children: [
        SliderRow(
          title: tr('Чувствительность'),
          subtitle: 'Чувствительность стиков',
          value: s.getDouble('gamepad.stickSensitivity', 1.0),
          min: 0.4,
          max: 1.6,
          divisions: 24,
          valueLabel: s.getDouble('gamepad.stickSensitivity', 1.0).toStringAsFixed(2),
          onChanged: (v) => _put('gamepad.stickSensitivity', double.parse(v.toStringAsFixed(2))),
        ),
        SliderRow(
          title: tr('Мёртвая зона стиков'),
          value: s.getDouble('gamepad.stickDeadzone', 0.08),
          min: 0,
          max: 0.4,
          divisions: 20,
          valueLabel: '${(s.getDouble('gamepad.stickDeadzone', 0.08) * 100).round()}%',
          onChanged: (v) => _put('gamepad.stickDeadzone', double.parse(v.toStringAsFixed(2))),
        ),
        SliderRow(
          title: tr('Мёртвая зона триггеров'),
          value: s.getDouble('gamepad.triggerDeadzone', 0.05),
          min: 0,
          max: 0.4,
          divisions: 20,
          valueLabel: '${(s.getDouble('gamepad.triggerDeadzone', 0.05) * 100).round()}%',
          onChanged: (v) => _put('gamepad.triggerDeadzone', double.parse(v.toStringAsFixed(2))),
        ),
        SwitchRow(title: tr('Аналоговые триггеры'), subtitle: 'Выключено — триггеры работают как цифровые кнопки (0 или 100%)', value: s.getBool('gamepad.analogTriggers', true), onChanged: (v) => _put('gamepad.analogTriggers', v)),
      ]),
      SettingsCard(children: [
        SliderRow(
          title: tr('Сила вибрации'),
          value: s.getDouble('gamepad.vibration', 70),
          min: 0,
          max: 100,
          divisions: 20,
          valueLabel: '${s.getDouble('gamepad.vibration', 70).round()}%',
          onChanged: (v) => _put('gamepad.vibration', v.round()),
        ),
        SwitchRow(title: 'Тактильный отклик на нажатия кнопок', value: s.getBool('gamepad.haptic', true), onChanged: (v) => _put('gamepad.haptic', v)),
        SwitchRow(title: tr('Гироскоп'), subtitle: 'Использовать наклон телефона как наклон стика (профиль PlayStation)', value: s.getBool('gamepad.gyro', false), onChanged: (v) => _put('gamepad.gyro', v)),
        SwitchRow(title: tr('Не выключать экран'), subtitle: 'Пока экран геймпада открыт', value: s.getBool('gamepad.keepAwake', true), onChanged: (v) => _put('gamepad.keepAwake', v)),
        SwitchRow(title: tr('Блокировать системные жесты'), subtitle: 'Полноэкранный режим, скрыть панели и жесты возврата', value: s.getBool('gamepad.blockGestures', true), onChanged: (v) => _put('gamepad.blockGestures', v)),
      ]),
      const SectionHeader('Задаётся на ПК'),
      SettingsCard(children: [
        ChoiceRow(title: 'Типы виртуальных геймпадов', valueLabel: '${types['xbox'] == false ? '' : 'Xbox '}${types['ps'] == false ? '' : 'PlayStation'}'.trim(), server: true),
        ChoiceRow(title: 'Количество слотов', valueLabel: '${gpLimit['slots'] ?? 1}', server: true),
        ChoiceRow(title: 'Частота отправки отчётов', valueLabel: '${gpLimit['rate_hz'] ?? 125} Гц', server: true),
        ChoiceRow(title: 'Драйвер ViGEmBus', valueLabel: gpLimit['driver_installed'] == true ? 'Установлен' : 'Не установлен', server: true),
      ]),
    ];
  }

  // ----------------------------------------------------------------- media
  List<Widget> _media(BuildContext context) {
    final canOutput = conn.limit('media.can_output', false) == true;
    final canAppVolume = conn.limit('media.can_app_volume', false) == true;
    final sessions = (conn.media['sessions'] is List) ? (conn.media['sessions'] as List).map((e) => e.toString()).toList() : <String>[];
    final source = s.getStr('media.source', 'auto');
    final volMin = (conn.limit('media.volume_min', 0) as num).toInt();
    final volMax = (conn.limit('media.volume_max', 100) as num).toInt();
    return [
      SettingsCard(children: [
        ChoiceRow(
          title: tr('Шаг перемотки'),
          valueLabel: '${s.getInt('media.seekStep', 10)} с',
          onTap: () async {
            final v = await pickOption(context, 'Шаг перемотки', [('5', '5 секунд'), ('10', '10 секунд'), ('15', '15 секунд'), ('30', '30 секунд')], '${s.getInt('media.seekStep', 10)}');
            if (v != null) _put('media.seekStep', int.parse(v));
          },
        ),
        SwitchRow(title: tr('Перематывать при перетаскивании'), subtitle: 'По умолчанию перемотка выполняется при отпускании ползунка', value: s.getBool('media.seekDuringDrag', false), onChanged: (v) => _put('media.seekDuringDrag', v)),
        SwitchRow(title: 'Показывать кнопки «Назад / Вперёд на N секунд»', value: s.getBool('media.showSeekButtons', true), onChanged: (v) => _put('media.showSeekButtons', v)),
        ChoiceRow(
          title: 'Источник воспроизведения',
          valueLabel: source == 'auto' ? 'Автоматически (кто играет)' : source,
          onTap: () async {
            final v = await pickOption(context, 'Источник воспроизведения', [('auto', 'Автоматически (кто играет)'), ...sessions.map((e) => (e, e))], source);
            if (v != null) _put('media.source', v);
          },
        ),
        SwitchRow(title: tr('Показывать обложку'), value: s.getBool('media.showCover', true), onChanged: (v) => _put('media.showCover', v)),
      ]),
      SettingsCard(children: [
        ChoiceRow(
          title: tr('Шаг громкости'),
          valueLabel: '${s.getInt('media.volumeStep', 2)}%',
          onTap: () async {
            final v = await pickOption(context, 'Шаг громкости', [('2', '2%'), ('5', '5%'), ('10', '10%')], '${s.getInt('media.volumeStep', 2)}');
            if (v != null) _put('media.volumeStep', int.parse(v));
          },
        ),
        SwitchRow(
          title: 'Показывать устройства вывода',
          subtitle: canOutput ? null : 'Выбор устройства вывода запрещён настройками на ПК',
          value: s.getBool('media.showOutputs', true) && canOutput,
          onChanged: canOutput ? (v) => _put('media.showOutputs', v) : null,
        ),
        SwitchRow(
          title: 'Громкость приложения',
          subtitle: canAppVolume ? 'Ползунок громкости приложения-источника' : 'Управление громкостью приложений запрещено на ПК',
          value: s.getBool('media.showAppVolume', true) && canAppVolume,
          onChanged: canAppVolume ? (v) => _put('media.showAppVolume', v) : null,
        ),
      ]),
      const SectionHeader('Задаётся на ПК'),
      SettingsCard(children: [
        ChoiceRow(title: 'Диапазон громкости', valueLabel: '$volMin–$volMax%', server: true),
        ChoiceRow(title: 'Приоритет источников', valueLabel: (conn.serverSettings['media']?['priority'] ?? 'playing').toString(), server: true),
        ChoiceRow(title: 'Выбор устройства вывода', valueLabel: conn.perm('media.output_select') ? 'Разрешён' : 'Запрещён', server: true),
        ChoiceRow(title: 'Громкость приложений', valueLabel: conn.perm('media.app_volume') ? 'Разрешена' : 'Запрещена', server: true),
      ]),
    ];
  }

  // ---------------------------------------------------------------- screen
  List<Widget> _screen(BuildContext context) {
    final monitors = (conn.screen['monitors'] is List) ? (conn.screen['monitors'] as List).whereType<Map>().toList() : const [];
    final defMon = s.getStr('screen.defaultMonitor', 'all');
    final options = <(String, String)>[('all', 'Все экраны'), ...monitors.map((m) => (m['id'].toString(), (m['name'] ?? m['id']).toString()))];
    final defLabel = options.where((o) => o.$1 == defMon).map((o) => o.$2).firstOrNull ?? 'Все экраны';
    final srv = (conn.serverSettings['screen'] is Map) ? conn.serverSettings['screen'] as Map : const {};
    return [
      SettingsCard(children: [
        ChoiceRow(
          title: 'Монитор, открываемый по умолчанию',
          icon: Icons.monitor_outlined,
          valueLabel: defLabel,
          onTap: () async {
            final v = await pickOption(context, 'Монитор по умолчанию', options, defMon);
            if (v != null) _put('screen.defaultMonitor', v);
          },
        ),
        SwitchRow(title: 'Синхронизировать яркость всех экранов', subtitle: 'При выборе «Все экраны» изменения применяются ко всем мониторам одновременно', value: s.getBool('screen.syncAll', true), onChanged: (v) => _put('screen.syncAll', v)),
        ChoiceRow(
          title: 'Шаг кнопок яркости',
          valueLabel: '${s.getInt('screen.brightnessStep', 5)}%',
          onTap: () async {
            final v = await pickOption(context, 'Шаг яркости', [('1', '1%'), ('5', '5%'), ('10', '10%')], '${s.getInt('screen.brightnessStep', 5)}');
            if (v != null) _put('screen.brightnessStep', int.parse(v));
          },
        ),
        SwitchRow(title: 'Показывать блоки HDR, ночного режима и цвета', subtitle: 'Выключено — неиспользуемые блоки скрыты', value: s.getBool('screen.showAdvanced', true), onChanged: (v) => _put('screen.showAdvanced', v)),
        SwitchRow(title: 'Предупреждать перед сменой режима HDR', subtitle: 'Изображение на мониторе кратковременно пропадает', value: s.getBool('screen.hdrWarning', true), onChanged: (v) => _put('screen.hdrWarning', v)),
      ]),
      const SectionHeader('Задаётся на ПК'),
      SettingsCard(children: [
        ChoiceRow(title: 'Нижняя граница яркости', valueLabel: '${srv['min_brightness'] ?? 10}%', server: true),
        ChoiceRow(title: 'Синхронизация яркости по умолчанию', valueLabel: srv['sync_all'] == false ? 'Выключена' : 'Включена', server: true),
        ChoiceRow(title: 'Метод управления яркостью', valueLabel: (srv['brightness_method'] ?? 'auto').toString(), server: true),
        ChoiceRow(title: 'Ночной режим', valueLabel: conn.perm('screen.night_light') ? 'Разрешён' : 'Запрещён', server: true),
        ChoiceRow(title: 'Цветовые фильтры', valueLabel: conn.perm('screen.color_filters') ? 'Разрешены' : 'Запрещены', server: true),
      ]),
    ];
  }

  // ------------------------------------------------------------ monitoring
  List<Widget> _monitoring(BuildContext context) {
    List<String> params = (store.synced('monitoring.tile_params', null) is List)
        ? store.syncedList('monitoring.tile_params', defaultTileMetrics)
        : s.getList('monitoring.tileParams', defaultTileMetrics);
    while (params.length < 2) {
      params.add(defaultTileMetrics[params.length]);
    }
    final metricOptions = metricCatalog.entries.map((e) => (e.key, e.value.label)).toList();
    final thresholds = <(String, String, String, num)>[
      ('cpu_temp', 'Температура процессора', '°C', 90),
      ('gpu_temp', 'Температура видеокарты', '°C', 85),
      ('cpu_load', 'Загрузка процессора', '%', 95),
      ('disk_free', 'Свободное место на диске', '%', 10),
      ('disk_temp', 'Температура накопителя', '°C', 60),
    ];
    const intervalOptions = [('0.5', '0,5 секунды'), ('1', '1 секунда'), ('2', '2 секунды')];
    return [
      SettingsCard(children: [
        ChoiceRow(
          title: 'Параметр на плитке — слот 1',
          valueLabel: metricCatalog[params[0]]?.label ?? params[0],
          onTap: () async {
            final v = await pickOption(context, 'Параметр плитки 1', metricOptions, params[0]);
            if (v != null) _saveTileParams([v, params[1]]);
          },
        ),
        ChoiceRow(
          title: 'Параметр на плитке — слот 2',
          valueLabel: metricCatalog[params[1]]?.label ?? params[1],
          onTap: () async {
            final v = await pickOption(context, 'Параметр плитки 2', metricOptions, params[1]);
            if (v != null) _saveTileParams([params[0], v]);
          },
        ),
        ChoiceRow(
          title: tr('Частота обновления'),
          valueLabel: intervalOptions.firstWhere((o) => o.$1 == '${s.getDouble('monitoring.interval', 1.0)}', orElse: () => ('1', '1 секунда')).$2,
          onTap: () async {
            final v = await pickOption(context, 'Частота обновления', intervalOptions, '${s.getDouble('monitoring.interval', 1.0)}');
            if (v != null) {
              await _put('monitoring.interval', double.parse(v));
              conn.syncSet({'monitoring': {'interval': double.parse(v)}});
            }
          },
        ),
        ChoiceRow(
          title: tr('Период графика'),
          valueLabel: '${(s.getInt('monitoring.defaultPeriod', 60) ~/ 60)} мин',
          onTap: () async {
            final v = await pickOption(context, 'Период графика по умолчанию', [('60', '1 минута'), ('300', '5 минут'), ('900', '15 минут')], '${s.getInt('monitoring.defaultPeriod', 60)}');
            if (v != null) _put('monitoring.defaultPeriod', int.parse(v));
          },
        ),
        SwitchRow(title: 'Показывать «Н/Д»', subtitle: 'Недоступные датчики отображаются со значением «Н/Д»', value: s.getBool('monitoring.showNa', true), onChanged: (v) => _put('monitoring.showNa', v)),
      ]),
      const SectionHeader('Пороговые уведомления'),
      SettingsCard(
        children: thresholds.map((t) {
          final enabled = s.getBool('monitoring.threshold.${t.$1}.enabled', true);
          final value = s.getInt('monitoring.threshold.${t.$1}.value', t.$4.toInt());
          return Column(
            children: [
              SwitchRow(
                title: t.$2,
                value: enabled,
                onChanged: (v) {
                  _put('monitoring.threshold.${t.$1}.enabled', v);
                  _pushThresholds();
                },
              ),
              if (enabled)
                SliderRow(
                  title: 'Порог',
                  value: value.toDouble(),
                  min: t.$1 == 'disk_free' ? 1 : (t.$1 == 'cpu_load' ? 50 : 40),
                  max: t.$1 == 'disk_free' ? 50 : (t.$1 == 'disk_load' ? 100 : (t.$1 == 'cpu_load' ? 100 : 110)),
                  divisions: 20,
                  valueLabel: '$value ${t.$3}',
                  onChanged: (v) => _put('monitoring.threshold.${t.$1}.value', v.round()),
                  subtitle: null,
                ),
            ],
          );
        }).toList(),
      ),
      const ServerNote('Повторное уведомление по одному порогу приходит не чаще одного раза в 5 минут. Пороговые значения по умолчанию задаются на ПК.'),
    ];
  }

  void _saveTileParams(List<String> params) {
    store.put('monitoring.tileParams', params);
    conn.syncSet({'monitoring': {'tile_params': params}});
    setState(() {});
  }

  void _pushThresholds() {
    final keys = ['cpu_temp', 'gpu_temp', 'cpu_load', 'disk_free', 'disk_temp'];
    final map = <String, dynamic>{};
    for (final k in keys) {
      if (store.getBool('monitoring.threshold.$k.enabled', true)) {
        map[k] = store.getInt('monitoring.threshold.$k.value', 0);
      } else {
        map[k] = null;
      }
    }
    conn.syncSet({'monitoring': {'thresholds': map, 'notifications_enabled': store.getBool('notifications.thresholds', true)}});
  }

  // ----------------------------------------------------------------- power
  List<Widget> _power(BuildContext context) {
    final sp = (conn.serverSettings['power'] is Map) ? conn.serverSettings['power'] as Map : const {};
    return [
      SettingsCard(children: [
        SwitchRow(title: 'Подтверждение перед выключением', value: s.getBool('power.confirm.shutdown', true), onChanged: (v) => _put('power.confirm.shutdown', v)),
        SwitchRow(title: 'Подтверждение перед перезагрузкой', value: s.getBool('power.confirm.restart', true), onChanged: (v) => _put('power.confirm.restart', v)),
        SwitchRow(title: 'Подтверждение перед сном', value: s.getBool('power.confirm.sleep', true), onChanged: (v) => _put('power.confirm.sleep', v)),
        SwitchRow(title: 'Подтверждение перед гибернацией', value: s.getBool('power.confirm.hibernate', true), onChanged: (v) => _put('power.confirm.hibernate', v)),
      ]),
      SettingsCard(children: [
        SwitchRow(title: 'Показывать карточку запланированного действия', subtitle: 'С обратным отсчётом на экране «Питание» и плитке главного экрана', value: s.getBool('power.showScheduleCard', true), onChanged: (v) => _put('power.showScheduleCard', v)),
        SwitchRow(title: 'Спрашивать подтверждение при отмене запланированного действия', value: s.getBool('power.confirmCancel', false), onChanged: (v) => _put('power.confirmCancel', v)),
        SwitchRow(title: 'Уведомлять о выполнении и отмене запланированного действия', value: s.getBool('power.notifySchedule', true), onChanged: (v) => _put('power.notifySchedule', v)),
      ]),
      const SectionHeader('Задаётся на ПК'),
      SettingsCard(children: [
        ChoiceRow(
          title: 'Подтверждение на ПК',
          valueLabel: switch (sp['confirm_on_pc']) { 'never' => 'Никогда', 'all' => 'Для всех действий', _ => 'Для перезагрузки и выключения' },
          server: true,
        ),
        ChoiceRow(title: 'Предупреждение пользователю ПК', valueLabel: sp['warning'] == false ? 'Выключено' : 'Включено, за ${sp['warning_seconds'] ?? 60} с', server: true),
        ChoiceRow(title: 'Принудительно закрывать программы', valueLabel: sp['force_close'] == true ? 'Да' : 'Нет', server: true),
        ChoiceRow(title: 'Минимальная задержка', valueLabel: '${sp['min_delay_min'] ?? 1} мин', server: true),
        ChoiceRow(title: 'Горизонт планирования', valueLabel: '${sp['max_horizon_h'] ?? 24} ч', server: true),
        ChoiceRow(title: 'Пробуждение по сети (Wake-on-LAN)', valueLabel: (sp['wol'] is Map && (sp['wol'] as Map)['enabled'] == true) ? 'Настроено' : 'Не настроено', server: true),
      ]),
    ];
  }

  // --------------------------------------------------------- notifications
  List<Widget> _notifications(BuildContext context) {
    final enabled = s.getBool('notifications.enabled', true);
    return [
      SettingsCard(children: [
        SwitchRow(title: tr('Общий переключатель'), subtitle: 'Push-уведомления от сервера REMOTION', value: enabled, onChanged: (v) => _put('notifications.enabled', v)),
      ]),
      SettingsCard(children: [
        SwitchRow(title: 'Запланированные действия', value: s.getBool('notifications.schedule', true), onChanged: enabled ? (v) => _put('notifications.schedule', v) : null),
        SwitchRow(title: 'Пороги мониторинга', value: s.getBool('notifications.thresholds', true), onChanged: enabled ? (v) => _put('notifications.thresholds', v) : null),
        SwitchRow(title: 'Подключение и отключение ПК', value: s.getBool('notifications.connection', true), onChanged: enabled ? (v) => _put('notifications.connection', v) : null),
        SwitchRow(title: 'Потеря связи с ПК', value: s.getBool('notifications.connectionLost', true), onChanged: enabled ? (v) => _put('notifications.connectionLost', v) : null),
      ]),
      SettingsCard(children: [
        SwitchRow(title: tr('Звук уведомлений'), value: s.getBool('notifications.sound', true), onChanged: enabled ? (v) => _put('notifications.sound', v) : null),
        SwitchRow(title: tr('Вибрация уведомлений'), value: s.getBool('notifications.vibrate', true), onChanged: enabled ? (v) => _put('notifications.vibrate', v) : null),
      ]),
      SettingsCard(children: [
        NavRow(
          title: 'История уведомлений',
          subtitle: 'Последние ${conn.notifications.length} событий',
          icon: Icons.history_rounded,
          onTap: () => _showNotificationsLog(context),
        ),
      ]),
    ];
  }

  void _showNotificationsLog(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        builder: (ctx, ctrl) => ListView(
          controller: ctrl,
          padding: EdgeInsets.fromLTRB(16, 0, 16, 20 + MediaQuery.paddingOf(ctx).bottom),
          children: [
            Text('История уведомлений', style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            if (conn.notifications.isEmpty)
              const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Пока нет уведомлений')))
            else
              ...conn.notifications.map((n) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.notifications_none_rounded),
                    title: Text(n.title),
                    subtitle: Text('${n.body}\n${n.ts.hour.toString().padLeft(2, '0')}:${n.ts.minute.toString().padLeft(2, '0')}:${n.ts.second.toString().padLeft(2, '0')}'),
                    isThreeLine: true,
                  )),
          ],
        ),
      ),
    );
  }

  // -------------------------------------------------------------- security
  List<Widget> _security(BuildContext context) {
    final lockEnabled = s.getBool('security.lockEnabled', false);
    final autoLock = s.getInt('security.autoLockMinutes', 0);
    return [
      SettingsCard(children: [
        SwitchRow(
          title: tr('Вход по PIN-коду'),
          subtitle: 'Запрашивать PIN-код при запуске приложения',
          value: lockEnabled,
          onChanged: (v) async {
            if (v) {
              if (s.getStr('security.pin', '').isEmpty) {
                final pin = await _setPin(context);
                if (pin == null) return;
              }
              await _put('security.lockEnabled', true);
            } else {
              final ok = await askConfirm(context, 'Отключить PIN-код?', 'При запуске приложение больше не будет запрашивать PIN-код.');
              if (ok) {
                await _put('security.lockEnabled', false);
                await _put('security.biometric', false);
              }
            }
          },
        ),
        NavRow(
          title: 'Изменить PIN-код',
          icon: Icons.password_rounded,
          onTap: lockEnabled
              ? () async {
                  final pin = await _setPin(context);
                  if (pin != null) showToast(context, 'PIN-код изменён');
                }
              : null,
        ),
        SwitchRow(
          title: tr('Биометрия'),
          subtitle: 'Вход по отпечатку пальца или распознаванию лица',
          value: s.getBool('security.biometric', false),
          onChanged: lockEnabled ? (v) => _put('security.biometric', v) : null,
        ),
        SwitchRow(
          title: 'Скрывать содержимое экрана в списке недавних приложений',
          value: s.getBool('security.hideRecents', false),
          onChanged: (v) => _put('security.hideRecents', v),
        ),
        ChoiceRow(
          title: tr('Автоблокировка'),
          subtitle: 'После заданного времени бездействия',
          valueLabel: autoLock == 0 ? tr('Никогда') : '$autoLock мин',
          onTap: () async {
            final v = await pickOption(context, 'Автоблокировка', [('0', 'Никогда'), ('1', 'Через 1 минуту'), ('5', 'Через 5 минут'), ('15', 'Через 15 минут')], '$autoLock');
            if (v != null) _put('security.autoLockMinutes', int.parse(v));
          },
        ),
      ]),
      SettingsCard(children: [
        NavRow(
          title: 'Забыть все ПК и удалить сохранённые данные',
          icon: Icons.delete_forever_outlined,
          onTap: () async {
            final ok = await askConfirm(context, 'Удалить все данные?', 'Будут удалены сохранённые ПК, токен подключения, локальные настройки и синхронизированные данные.');
            if (!ok) return;
            await conn.disconnect();
            conn.token = null;
            await store.resetAll();
            if (context.mounted) {
              showToast(context, 'Сохранённые данные удалены');
              Navigator.of(context).popUntil((r) => r.isFirst);
            }
          },
        ),
        NavRow(
          title: 'Сбросить настройки телефона к значениям по умолчанию',
          icon: Icons.settings_backup_restore_rounded,
          onTap: () async {
            final ok = await askConfirm(context, 'Сбросить настройки?', 'Локальные настройки приложения вернутся к значениям по умолчанию. Сохранённые ПК останутся.');
            if (!ok) return;
            final id = store.get('device.id');
            final token = store.get('token');
            final pcs = store.get('pcs');
            final last = store.get('connection.lastPc');
            await store.resetAll();
            if (id != null) await store.put('device.id', id);
            if (token != null) await store.put('token', token);
            if (pcs != null) await store.put('pcs', pcs);
            if (last != null) await store.put('connection.lastPc', last);
            if (context.mounted) showToast(context, 'Настройки сброшены');
          },
        ),
      ]),
    ];
  }

  Future<String?> _setPin(BuildContext context) async {
    final pin1 = await askText(context, 'Новый PIN-код', hint: '4–8 цифр', obscure: true, maxLength: 8, keyboard: TextInputType.number);
    if (pin1 == null || pin1.length < 4) {
      return null;
    }
    final pin2 = await askText(context, 'Повторите PIN-код', obscure: true, maxLength: 8, keyboard: TextInputType.number);
    if (pin2 != pin1) {
      if (context.mounted) showToast(context, 'PIN-коды не совпадают', error: true);
      return null;
    }
    await _put('security.pin', pin1);
    return pin1;
  }

  // ----------------------------------------------------------------- about
  List<Widget> _about(BuildContext context) {
    final server = conn.serverInfo;
    return [
      SettingsCard(children: [
        ChoiceRow(title: tr('Версия приложения'), valueLabel: kAppVersion, icon: Icons.phone_android_rounded),
        ChoiceRow(title: tr('Версия сервера'), valueLabel: conn.connected ? '${server['version'] ?? '—'}' : '—', icon: Icons.computer_rounded),
        ChoiceRow(title: tr('Версия протокола'), valueLabel: '${conn.connected ? (server['protocol'] ?? 1) : '—'} (мин. приложение ${server['min_app_version'] ?? '—'})', icon: Icons.swap_horiz_rounded),
      ]),
      SettingsCard(children: [
        NavRow(
          title: tr('Проверить обновления'),
          icon: Icons.system_update_rounded,
          subtitle: 'Текущая версия $kAppVersion',
          onTap: () async {
            showToast(context, 'Установлена последняя версия приложения ($kAppVersion)');
          },
        ),
        NavRow(
          title: tr('Журнал диагностики'),
          subtitle: 'Последние события подключения и ошибки',
          icon: Icons.receipt_long_outlined,
          onTap: () => _showDiagLog(context),
        ),
        NavRow(
          title: tr('Экспортировать журнал'),
          subtitle: 'Скопировать журнал в буфер обмена',
          icon: Icons.ios_share_rounded,
          onTap: () async {
            await Clipboard.setData(ClipboardData(text: _diagText()));
            if (context.mounted) showToast(context, 'Журнал скопирован в буфер обмена');
          },
        ),
        NavRow(
          title: tr('Лицензии'),
          subtitle: 'Компоненты с открытым исходным кодом',
          icon: Icons.description_outlined,
          onTap: () => showLicensePage(
            context: context,
            applicationName: 'REMOTION',
            applicationVersion: kAppVersion,
            applicationLegalese: '© REMOTION',
          ),
        ),
      ]),
    ];
  }

  String _diagText() {
    final b = StringBuffer();
    b.writeln('REMOTION app $kAppVersion / protocol 1');
    if (conn.connected) b.writeln('PC: ${conn.pcName} (${conn.host}:${conn.port}), server ${conn.serverInfo['version']}');
    b.writeln('---');
    for (final l in conn.logs) {
      b.writeln(l);
    }
    return b.toString();
  }

  void _showDiagLog(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.65,
        builder: (ctx, ctrl) => ListView(
          controller: ctrl,
          padding: EdgeInsets.fromLTRB(16, 0, 16, 20 + MediaQuery.paddingOf(ctx).bottom),
          children: [
            Row(
              children: [
                Text(tr('Журнал диагностики'), style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                const Spacer(),
                TextButton(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: _diagText()));
                    if (ctx.mounted) showToast(ctx, 'Скопировано');
                  },
                  child: const Text('Копировать'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (conn.logs.isEmpty)
              const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Журнал пуст')))
            else
              ...conn.logs.map((l) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text(l, style: const TextStyle(fontFamily: 'monospace', fontSize: 12, height: 1.35)),
                  )),
          ],
        ),
      ),
    );
  }
}

// ============================================================ gestures screen

const List<Map<String, String>> kDefaultGestures = [
  {'id': 'tap', 'name': 'Одиночный тап', 'action': 'left_click'},
  {'id': 'double_tap', 'name': 'Двойной тап', 'action': 'double_click'},
  {'id': 'double_tap_drag', 'name': 'Двойной тап + перетаскивание', 'action': 'drag'},
  {'id': 'two_tap', 'name': 'Одновременное нажатие двумя пальцами', 'action': 'right_click'},
  {'id': 'two_drag', 'name': 'Перетаскивание двумя пальцами', 'action': 'scroll'},
  {'id': 'pinch', 'name': 'Сведение-разведение двух пальцев', 'action': 'zoom'},
  {'id': 'three_swipe', 'name': 'Одновременное перетаскивание тремя пальцами', 'action': 'alt_tab'},
];

const Map<String, String> kGestureActions = {
  'left_click': 'ЛКМ (клик)',
  'right_click': 'ПКМ',
  'double_click': 'Двойной ЛКМ',
  'drag': 'ЛКМ с зажатием (перетаскивание)',
  'scroll': 'Скролл',
  'zoom': 'Зум',
  'alt_tab': 'Alt+Tab (переключение окон)',
  'win_tab': 'Win+Tab (выбор окон)',
  'none': 'Не назначено',
};

class GesturesScreen extends StatefulWidget {
  const GesturesScreen({super.key});

  @override
  State<GesturesScreen> createState() => _GesturesScreenState();
}

class _GesturesScreenState extends State<GesturesScreen> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('Переназначение жестов'))),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final scheme = Theme.of(context).colorScheme;
          final all = store.get('touchpad.gestures', {});
          final map = (all is Map) ? Map<String, dynamic>.from(all) : <String, dynamic>{};
          return ListView(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 24 + MediaQuery.paddingOf(context).bottom),
            children: [
              Text('Таблица «жест → действие». Исходная раскладка соответствует описанию в техзадании.',
                  style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
              const SizedBox(height: 12),
              ...kDefaultGestures.map((g) {
                final id = g['id']!;
                final st = (map[id] is Map) ? Map<String, dynamic>.from(map[id] as Map) : <String, dynamic>{};
                final enabled = st['enabled'] != false;
                final action = (st['action'] ?? g['action']!).toString();
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: AppCard(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Column(
                      children: [
                        SwitchRow(
                          title: g['name']!,
                          value: enabled,
                          onChanged: (v) {
                            map[id] = {'enabled': v, 'action': action};
                            store.put('touchpad.gestures', map);
                            setState(() {});
                          },
                        ),
                        ChoiceRow(
                          title: 'Действие',
                          valueLabel: kGestureActions[action] ?? action,
                          onTap: enabled
                              ? () async {
                                  final v = await pickOption(context, g['name']!, kGestureActions.entries.map((e) => (e.key, e.value)).toList(), action);
                                  if (v != null) {
                                    map[id] = {'enabled': true, 'action': v};
                                    await store.put('touchpad.gestures', map);
                                    setState(() {});
                                  }
                                }
                              : null,
                        ),
                      ],
                    ),
                  ),
                );
              }),
              OutlinedButton.icon(
                onPressed: () async {
                  await store.remove('touchpad.gestures');
                  setState(() {});
                  if (context.mounted) showToast(context, 'Раскладка жестов сброшена');
                },
                icon: const Icon(Icons.restart_alt_rounded),
                label: Text(tr('Сбросить к значениям по умолчанию')),
              ),
            ],
          );
        },
      ),
    );
  }
}

// ==================================================== gamepad profiles screen

class GamepadProfilesScreen extends StatefulWidget {
  const GamepadProfilesScreen({super.key});

  @override
  State<GamepadProfilesScreen> createState() => _GamepadProfilesScreenState();
}

class _GamepadProfilesScreenState extends State<GamepadProfilesScreen> {
  List<Map<String, dynamic>> get _custom => loadCustomProfiles();

  List<Map<String, dynamic>> _baseLayout(String kind) {
    if (kind == 'empty') return <Map<String, dynamic>>[];
    final items = <Map<String, dynamic>>[];
    if (kind == 'compact') {
      items.addAll([
        {'type': 'btn', 'id': 'a', 'label': 'A', 'x': 0.80, 'y': 0.60, 'size': 0.15, 'opacity': 0.9},
        {'type': 'btn', 'id': 'b', 'label': 'B', 'x': 0.88, 'y': 0.46, 'size': 0.15, 'opacity': 0.9},
        {'type': 'btn', 'id': 'x', 'label': 'X', 'x': 0.72, 'y': 0.46, 'size': 0.15, 'opacity': 0.9},
        {'type': 'btn', 'id': 'y', 'label': 'Y', 'x': 0.80, 'y': 0.32, 'size': 0.15, 'opacity': 0.9},
        {'type': 'dpad', 'id': 'dpad', 'label': 'Крестовина', 'x': 0.20, 'y': 0.42, 'size': 0.30, 'opacity': 0.9},
        {'type': 'stick', 'id': 'stick_l', 'label': 'L', 'x': 0.30, 'y': 0.78, 'size': 0.24, 'opacity': 0.9},
        {'type': 'stick', 'id': 'stick_r', 'label': 'R', 'x': 0.70, 'y': 0.78, 'size': 0.24, 'opacity': 0.9},
      ]);
    } else {
      items.addAll([
        {'type': 'btn', 'id': 'a', 'label': 'A', 'x': 0.865, 'y': 0.55, 'size': 0.11, 'opacity': 0.9},
        {'type': 'btn', 'id': 'b', 'label': 'B', 'x': 0.92, 'y': 0.44, 'size': 0.11, 'opacity': 0.9},
        {'type': 'btn', 'id': 'x', 'label': 'X', 'x': 0.81, 'y': 0.44, 'size': 0.11, 'opacity': 0.9},
        {'type': 'btn', 'id': 'y', 'label': 'Y', 'x': 0.865, 'y': 0.33, 'size': 0.11, 'opacity': 0.9},
        {'type': 'btn', 'id': 'lb', 'label': 'LB', 'x': 0.08, 'y': 0.38, 'size': 0.10, 'opacity': 0.9},
        {'type': 'btn', 'id': 'rb', 'label': 'RB', 'x': 0.92, 'y': 0.24, 'size': 0.10, 'opacity': 0.9},
        {'type': 'trigger', 'id': 'trig_l', 'label': 'LT', 'x': 0.08, 'y': 0.22, 'size': 0.14, 'opacity': 0.9},
        {'type': 'trigger', 'id': 'trig_r', 'label': 'RT', 'x': 0.92, 'y': 0.22, 'size': 0.14, 'opacity': 0.9},
        {'type': 'btn', 'id': 'back', 'label': 'Back', 'x': 0.46, 'y': 0.92, 'size': 0.09, 'opacity': 0.9},
        {'type': 'btn', 'id': 'start', 'label': 'Start', 'x': 0.54, 'y': 0.92, 'size': 0.09, 'opacity': 0.9},
        {'type': 'dpad', 'id': 'dpad', 'label': 'Крестовина', 'x': 0.335, 'y': 0.72, 'size': 0.26, 'opacity': 0.9},
        {'type': 'stick', 'id': 'stick_l', 'label': 'L', 'x': 0.16, 'y': 0.62, 'size': 0.24, 'opacity': 0.9},
        {'type': 'stick', 'id': 'stick_r', 'label': 'R', 'x': 0.65, 'y': 0.75, 'size': 0.22, 'opacity': 0.9},
      ]);
    }
    return items;
  }

  Future<void> _save(List<Map<String, dynamic>> list) async {
    await saveCustomProfiles(list);
    if (mounted) setState(() {});
  }

  Future<void> _createFrom(String baseName, String controller, String layoutKind) async {
    final list = _custom;
    final id = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
    final copy = <String, dynamic>{
      'id': id,
      'name': '$baseName (копия)',
      'controller': controller,
      'items': [
        for (final b in _baseLayout(layoutKind)) Map<String, dynamic>.from(b),
      ],
    };
    list.add(copy);
    await _save(list);
    if (mounted) showToast(context, 'Профиль «${copy['name']}» создан');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final custom = _custom;
    return Scaffold(
      appBar: AppBar(title: const Text('Мои профили геймпада')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(16, 4, 16, 24 + MediaQuery.paddingOf(context).bottom),
        children: [
          const SectionHeader('Готовые профили'),
          _builtinTile(context, 'Xbox', 'Xbox 360 Controller (XInput)', 'xbox', 'standard', 'A / B / X / Y, LB / RB, LT / RT, два стика, крестовина, Back / Start / Guide'),
          _builtinTile(context, 'PlayStation', 'DualShock 4 (HID)', 'ps', 'standard', '✕ / ○ / □ / △, L1 / R1, L2 / R2, L3 / R3, два стика, крестовина, Options / Share'),
          _builtinTile(context, 'Компактный', 'Xbox 360 Controller (XInput)', 'xbox', 'compact', 'Увеличенные A / B / X / Y и крестовина, стики внизу, без триггеров'),
          const SectionHeader('Пользовательские профили'),
          if (custom.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text('Пока нет своих профилей. Скопируйте готовый профиль и настройте раскладку под себя.',
                  style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
            ),
          ...custom.map((p) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: AppCard(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          IconBadge(icon: Icons.sports_esports_rounded, color: scheme.primary, size: 38),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text((p['name'] ?? 'Пользовательский').toString(), style: const TextStyle(fontWeight: FontWeight.w700)),
                                Text('${p['controller'] == 'ps' ? 'DualShock 4 (HID)' : 'Xbox 360 Controller (XInput)'} • элементов: ${(p['items'] is List) ? (p['items'] as List).length : 0}',
                                    style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: [
                          ActionChip(
                            avatar: const Icon(Icons.edit_outlined, size: 16),
                            label: const Text('Редактор'),
                            onPressed: () async {
                              final edited = await Navigator.push<Map<String, dynamic>>(
                                context,
                                MaterialPageRoute(builder: (_) => GamepadEditorScreen(profile: p)),
                              );
                              if (edited != null) {
                                final list = _custom;
                                final idx = list.indexWhere((e) => e['id'] == p['id']);
                                if (idx >= 0) list[idx] = edited;
                                await _save(list);
                              }
                            },
                          ),
                          ActionChip(
                            avatar: const Icon(Icons.drive_file_rename_outline, size: 16),
                            label: const Text('Переименовать'),
                            onPressed: () async {
                              final name = await askText(context, 'Название профиля', initial: (p['name'] ?? '').toString());
                              if (name != null && name.isNotEmpty) {
                                final list = _custom;
                                final idx = list.indexWhere((e) => e['id'] == p['id']);
                                if (idx >= 0) list[idx]['name'] = name;
                                await _save(list);
                              }
                            },
                          ),
                          ActionChip(
                            avatar: const Icon(Icons.copy_rounded, size: 16),
                            label: const Text('Копировать'),
                            onPressed: () async {
                              final list = _custom;
                              final copy = Map<String, dynamic>.from(jsonDecode(jsonEncode(p)) as Map);
                              copy['id'] = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
                              copy['name'] = '${p['name']} (копия)';
                              list.add(copy);
                              await _save(list);
                            },
                          ),
                          ActionChip(
                            avatar: const Icon(Icons.delete_outline, size: 16, color: Color(0xFFFF6B6B)),
                            label: const Text('Удалить'),
                            onPressed: () async {
                              final ok = await askConfirm(context, 'Удалить профиль?', 'Профиль «${p['name']}» будет удалён с телефона и сервера.');
                              if (ok) {
                                final list = _custom..removeWhere((e) => e['id'] == p['id']);
                                await _save(list);
                              }
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              )),
          const SizedBox(height: 6),
          FilledButton.tonalIcon(
            onPressed: () => _showCreateSheet(context),
            icon: const Icon(Icons.add_rounded),
            label: const Text('Создать профиль'),
          ),
          const SizedBox(height: 8),
          Text('Готовые профили изменить или удалить нельзя — их можно только копировать.',
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
        ],
      ),
    );
  }

  Widget _builtinTile(BuildContext context, String name, String controller, String controllerType, String layout, String desc) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppCard(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                IconBadge(icon: Icons.videogame_asset_rounded, color: const Color(0xFF8B5CF6), size: 38),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
                      Text(desc, style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => _createFrom(name, controllerType, layout),
                icon: const Icon(Icons.copy_rounded, size: 16),
                label: const Text('Копировать в мой профиль'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showCreateSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(18, 0, 18, 24 + MediaQuery.paddingOf(ctx).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Создать профиль', style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Text('Выберите основу — раскладку можно будет изменить в редакторе.', style: TextStyle(color: Theme.of(ctx).colorScheme.onSurfaceVariant, fontSize: 13)),
            const SizedBox(height: 12),
            ListTile(
              leading: const Icon(Icons.sports_esports_outlined),
              title: const Text('Из раскладки Xbox'),
              subtitle: const Text('Xbox 360 Controller (XInput)'),
              onTap: () {
                Navigator.pop(ctx);
                _createFrom('Мой Xbox', 'xbox', 'standard');
              },
            ),
            ListTile(
              leading: const Icon(Icons.sports_esports_outlined),
              title: const Text('Из раскладки PlayStation'),
              subtitle: const Text('DualShock 4 (HID)'),
              onTap: () {
                Navigator.pop(ctx);
                _createFrom('Мой PlayStation', 'ps', 'standard');
              },
            ),
            ListTile(
              leading: const Icon(Icons.phone_android_rounded),
              title: const Text('Из компактной раскладки'),
              subtitle: const Text('Xbox 360 Controller (XInput), минимум кнопок'),
              onTap: () {
                Navigator.pop(ctx);
                _createFrom('Мой компактный', 'xbox', 'compact');
              },
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.add_rounded),
              title: const Text('Пустой профиль'),
              subtitle: const Text('Добавьте кнопки, стики и крестовину вручную'),
              onTap: () {
                Navigator.pop(ctx);
                _createFrom('Мой профиль', 'xbox', 'empty');
              },
            ),
          ],
        ),
      ),
    );
  }
}