import 'dart:convert';

import 'package:flutter/material.dart';

import '../core/l10n.dart';
import '../main.dart';
import '../widgets/common.dart';

/// Editor for a custom gamepad layout. Returns the edited profile map or null.
class GamepadEditorScreen extends StatefulWidget {
  final Map<String, dynamic> profile;
  const GamepadEditorScreen({super.key, required this.profile});

  @override
  State<GamepadEditorScreen> createState() => _GamepadEditorScreenState();
}

class _GamepadEditorScreenState extends State<GamepadEditorScreen> {
  late String _name;
  late String _controller;
  late List<Map<String, dynamic>> _items;
  int? _selected;
  Size _canvas = Size.zero;

  @override
  void initState() {
    super.initState();
    _name = (widget.profile['name'] ?? 'Пользовательский').toString();
    _controller = (widget.profile['controller'] ?? 'xbox') == 'ps' ? 'ps' : 'xbox';
    final raw = widget.profile['items'];
    _items = raw is List
        ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : <Map<String, dynamic>>[];
  }

  void _add(String type, {String? id, String? label, String? key}) {
    final n = _items.length + 1;
    final item = <String, dynamic>{
      'type': type,
      'id': id ?? '${type}_$n',
      'label': label ?? (type == 'btn' ? 'Кнопка $n' : (type == 'stick' ? 'L' : (type == 'dpad' ? 'Крестовина' : 'LT'))),
      'x': 0.5 + ((n % 5) - 2) * 0.06,
      'y': 0.5 + ((n % 3) - 1) * 0.08,
      'size': type == 'stick' ? 0.22 : (type == 'dpad' ? 0.20 : (type == 'trigger' ? 0.16 : 0.11)),
      'opacity': 0.9,
    };
    if (type == 'btn') item['key'] = key ?? '';
    setState(() {
      _items.add(item);
      _selected = _items.length - 1;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sel = (_selected != null && _selected! < _items.length) ? _items[_selected!] : null;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Редактор раскладки'),
        actions: [
          TextButton(
            onPressed: () {
              final map = Map<String, dynamic>.from(widget.profile)
                ..['name'] = _name.trim().isEmpty ? 'Пользовательский' : _name.trim()
                ..['controller'] = _controller
                ..['items'] = _items;
              Navigator.pop(context, map);
            },
            child: const Text('Сохранить', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(16, 4, 16, 24 + MediaQuery.paddingOf(context).bottom),
        children: [
          AppCard(
            child: Column(
              children: [
                TextFormField(
                  initialValue: _name,
                  decoration: const InputDecoration(labelText: 'Название профиля'),
                  onChanged: (v) => _name = v,
                ),
                const SizedBox(height: 12),
                const Align(alignment: Alignment.centerLeft, child: Text('Виртуальный геймпад:')),
                const SizedBox(height: 8),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'xbox', label: Text('Xbox')),
                    ButtonSegment(value: 'ps', label: Text('PlayStation')),
                  ],
                  selected: {_controller},
                  onSelectionChanged: (s) => setState(() => _controller = s.first),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          AspectRatio(
            aspectRatio: 16 / 9,
            child: LayoutBuilder(builder: (context, c) {
              _canvas = Size(c.maxWidth, c.maxHeight);
              final s = _canvas.shortestSide;
              return Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF0B0F15),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: Colors.white12),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  children: [
                    for (var i = 0; i < _items.length; i++) _itemWidget(i, s),
                    if (_items.isEmpty)
                      const Center(child: Text('Добавьте кнопки ниже', style: TextStyle(color: Colors.white38))),
                  ],
                ),
              );
            }),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ActionChip(avatar: const Icon(Icons.add, size: 18), label: const Text('Кнопка'), onPressed: () => _add('btn')),
              ActionChip(label: const Text('Стик L'), onPressed: () => _add('stick', id: 'stick_l', label: 'L')),
              ActionChip(label: const Text('Стик R'), onPressed: () => _add('stick', id: 'stick_r', label: 'R')),
              ActionChip(label: const Text('Крестовина'), onPressed: () => _add('dpad', id: 'dpad')),
              ActionChip(label: const Text('Триггер LT'), onPressed: () => _add('trigger', id: 'trig_l', label: 'LT')),
              ActionChip(label: const Text('Триггер RT'), onPressed: () => _add('trigger', id: 'trig_r', label: 'RT')),
            ],
          ),
          const SizedBox(height: 14),
          if (sel == null)
            Text('Нажмите на элемент на макете, чтобы изменить его размер, прозрачность и привязку к клавише. Перетаскивайте элементы пальцем.',
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13))
          else
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text('Элемент: ${sel['type']} (${sel['id']})', style: const TextStyle(fontWeight: FontWeight.w700)),
                      const Spacer(),
                      IconButton(
                        tooltip: 'Удалить',
                        icon: const Icon(Icons.delete_outline, color: Color(0xFFFF6B6B)),
                        onPressed: () => setState(() {
                          _items.removeAt(_selected!);
                          _selected = null;
                        }),
                      ),
                    ],
                  ),
                  if (sel['type'] == 'btn' || sel['type'] == 'trigger') ...[
                    TextFormField(
                      key: ValueKey('label_${sel['id']}'),
                      initialValue: (sel['label'] ?? '').toString(),
                      decoration: const InputDecoration(labelText: 'Надпись на кнопке'),
                      onChanged: (v) => setState(() => sel['label'] = v),
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (sel['type'] == 'btn') ...[
                    TextFormField(
                      key: ValueKey('key_${sel['id']}'),
                      initialValue: (sel['key'] ?? '').toString(),
                      decoration: const InputDecoration(
                        labelText: 'Клавиша клавиатуры (необязательно)',
                        hintText: 'например: win, alt+tab, esc, f5',
                      ),
                      onChanged: (v) => setState(() => sel['key'] = v),
                    ),
                    const SizedBox(height: 10),
                  ],
                  Row(
                    children: [
                      const Text('Размер'),
                      Expanded(
                        child: Slider(
                          value: ((sel['size'] is num) ? (sel['size'] as num).toDouble() : 0.11).clamp(0.05, 0.4),
                          min: 0.05,
                          max: 0.4,
                          onChanged: (v) => setState(() => sel['size'] = v),
                        ),
                      ),
                      Text('${(((sel['size'] is num) ? sel['size'] as num : 0.11) * 100).round()}'),
                    ],
                  ),
                  Row(
                    children: [
                      const Text('Прозрачность'),
                      Expanded(
                        child: Slider(
                          value: ((sel['opacity'] is num) ? (sel['opacity'] as num).toDouble() : 0.9).clamp(0.2, 1.0),
                          min: 0.2,
                          max: 1.0,
                          onChanged: (v) => setState(() => sel['opacity'] = v),
                        ),
                      ),
                      Text('${(((sel['opacity'] is num) ? sel['opacity'] as num : 0.9) * 100).round()}%'),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _itemWidget(int i, double s) {
    final it = _items[i];
    final accent = Theme.of(context).colorScheme.primary;
    final x = ((it['x'] is num) ? (it['x'] as num).toDouble() : 0.5) * _canvas.width;
    final y = ((it['y'] is num) ? (it['y'] as num).toDouble() : 0.5) * _canvas.height;
    final size = ((it['size'] is num) ? (it['size'] as num).toDouble() : 0.11) * s;
    final selected = _selected == i;
    final type = (it['type'] ?? 'btn').toString();
    final opacity = ((it['opacity'] is num) ? (it['opacity'] as num).toDouble() : 0.9).clamp(0.2, 1.0);

    Widget inner;
    if (type == 'stick') {
      inner = Container(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: accent.withValues(alpha: 0.35),
          border: Border.all(color: Colors.white38, width: 2),
        ),
        alignment: Alignment.center,
        child: Text((it['label'] ?? 'L').toString(), style: const TextStyle(fontWeight: FontWeight.w800)),
      );
    } else if (type == 'dpad') {
      inner = Container(
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(10)),
        alignment: Alignment.center,
        child: const Icon(Icons.add, color: Colors.white70),
      );
    } else if (type == 'trigger') {
      inner = Container(
        decoration: BoxDecoration(color: accent.withValues(alpha: 0.4), borderRadius: BorderRadius.circular(10)),
        alignment: Alignment.center,
        child: Text((it['label'] ?? 'LT').toString(), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 11)),
      );
    } else {
      inner = Container(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: accent.withValues(alpha: 0.55),
          border: Border.all(color: Colors.white38),
        ),
        alignment: Alignment.center,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Text((it['label'] ?? '').toString(), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
          ),
        ),
      );
    }

    return Positioned(
      left: x - size / 2,
      top: y - size / 2,
      width: type == 'trigger' ? size * 0.55 : size,
      height: size,
      child: GestureDetector(
        onTap: () => setState(() => _selected = i),
        onPanStart: (_) => setState(() => _selected = i),
        onPanUpdate: (d) => setState(() {
          final nx = x + d.delta.dx;
          final ny = y + d.delta.dy;
          it['x'] = (nx / _canvas.width).clamp(0.0, 1.0);
          it['y'] = (ny / _canvas.height).clamp(0.0, 1.0);
        }),
        child: Opacity(
          opacity: opacity,
          child: Container(
            decoration: BoxDecoration(
              shape: type == 'btn' || type == 'stick' ? BoxShape.circle : BoxShape.rectangle,
              borderRadius: type == 'btn' || type == 'stick' ? null : BorderRadius.circular(10),
              border: selected ? Border.all(color: Colors.white, width: 2) : null,
            ),
            child: inner,
          ),
        ),
      ),
    );
  }
}

/// Helpers for working with the custom profiles list stored in prefs/synced settings.
List<Map<String, dynamic>> loadCustomProfiles() {
  final raw = store.synced('gamepad.custom_profiles', null) ?? store.get('gamepad.customProfiles', []);
  if (raw is List) return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  return [];
}

Future<void> saveCustomProfiles(List<Map<String, dynamic>> profiles) async {
  await store.put('gamepad.customProfiles', jsonDecode(jsonEncode(profiles)));
  conn.syncSet({'gamepad': {'custom_profiles': jsonDecode(jsonEncode(profiles))}});
}