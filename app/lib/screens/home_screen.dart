import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/connection.dart';
import '../core/l10n.dart';
import '../core/metrics.dart';
import '../core/utils.dart';
import '../main.dart';
import '../widgets/common.dart';
import '../widgets/graphs.dart';
import 'connect_screen.dart';
import 'gamepad_screen.dart';
import 'media_screen.dart';
import 'monitoring_screen.dart';
import 'power_screen.dart';
import 'screen_control_screen.dart';
import 'settings_screen.dart';
import 'touchpad_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    conn.addListener(_onConn);
  }

  @override
  void dispose() {
    _ticker?.cancel();
    conn.removeListener(_onConn);
    super.dispose();
  }

  void _onConn() {}

  void _openIfAllowed(String perm, Widget Function() builder) {
    if (!conn.connected) {
      showToast(context, tr('Нет связи с ПК'));
      return;
    }
    if (!conn.perm(perm)) {
      showToast(context, tr('Запрещено в настройках на ПК'), error: true);
      return;
    }
    Navigator.push(context, MaterialPageRoute(builder: (_) => builder()));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListenableBuilder(
          listenable: Listenable.merge([conn, store]),
          builder: (context, _) {
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
              children: [
                _header(context),
                const SizedBox(height: 14),
                _ConnectionCard(onTap: _showConnectionSheet),
                const SizedBox(height: 14),
                _MediaTile(
                  onOpen: () => _openIfAllowed('media.enabled', () => const MediaScreen()),
                  onCommand: _mediaCommand,
                ),
                const SizedBox(height: 12),
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: _Tile(
                          icon: Icons.touch_app_outlined,
                          color: const Color(0xFF4C8DFF),
                          title: tr('Тачпад'),
                          subtitle: tr('Курсор, жесты и клавиатура'),
                          locked: conn.connected && !conn.perm('touchpad'),
                          onTap: () => _openIfAllowed('touchpad', () => const TouchpadScreen()),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _Tile(
                          icon: Icons.sports_esports_outlined,
                          color: const Color(0xFF8B5CF6),
                          title: tr('Геймпад'),
                          subtitle: _gamepadSubtitle(),
                          locked: conn.connected && !conn.perm('gamepad'),
                          onTap: () => _openIfAllowed('gamepad', () => const GamepadScreen()),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: _ScreenTile(onTap: () => _openIfAllowed('screen.enabled', () => const ScreenControlScreen()))),
                      const SizedBox(width: 12),
                      Expanded(child: _MonitoringTile(onTap: () => _openIfAllowed('monitoring', () => const MonitoringScreen()))),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _PowerTile(onTap: () => _openIfAllowed('power.enabled', () => const PowerScreen())),
              ],
            );
          },
        ),
      ),
    );
  }

  String _gamepadSubtitle() {
    if (!conn.connected) return tr('Профиль');
    final types = conn.limit('gamepad.types', {}) as Map;
    final def = store.getStr('gamepad.defaultProfile', 'xbox');
    final custom = _customProfiles();
    String name = switch (def) {
      'xbox' => 'Xbox',
      'ps' => 'PlayStation',
      'compact' => 'Компактный',
      _ => custom.where((p) => p['id'] == def).map((p) => p['name'].toString()).firstOrNull ?? 'Пользовательский',
    };
    if (def == 'xbox' && types['xbox'] == false) name = 'Недоступно';
    if (def == 'ps' && types['ps'] == false) name = 'Недоступно';
    return '${tr('Профиль')}: $name';
  }

  List<Map<String, dynamic>> _customProfiles() {
    final raw = store.synced('gamepad.custom_profiles', null) ?? store.get('gamepad.customProfiles', []);
    if (raw is List) return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    return [];
  }

  Widget _header(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            gradient: const LinearGradient(colors: [Color(0xFF4C8DFF), Color(0xFF8B5CF6)]),
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Icon(Icons.cast_connected_rounded, color: Colors.white, size: 22),
        ),
        const SizedBox(width: 10),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('REMOTION',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800, letterSpacing: 1.2)),
            Text(tr('пульт управления ПК'), style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ],
        ),
        const Spacer(),
        IconButton(
          tooltip: tr('Настройки'),
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen())),
          icon: const Icon(Icons.settings_outlined, size: 26),
        ),
      ],
    );
  }

  Future<void> _mediaCommand(String cmd) async {
    if (!conn.connected) return;
    if (!conn.perm('media.enabled')) {
      showToast(context, tr('Запрещено в настройках на ПК'), error: true);
      return;
    }
    HapticFeedback.selectionClick();
    final res = await conn.request({'type': 'media.cmd', 'cmd': cmd});
    if (res['ok'] != true && mounted) {
      showToast(context, (res['error'] ?? 'Ошибка').toString(), error: true);
    }
  }

  void _showConnectionSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => ListenableBuilder(
        listenable: conn,
        builder: (ctx, _) {
          final pcs = conn.savedPcs;
          return Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.of(ctx).viewInsets.bottom + MediaQuery.of(ctx).padding.bottom),
            child: SingleChildScrollView(
              child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(tr('Подключение к ПК'), style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 12),
                _statusBlock(ctx),
                const SizedBox(height: 14),
                if (conn.connected)
                  OutlinedButton.icon(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await conn.disconnect();
                    },
                    icon: const Icon(Icons.link_off),
                    label: Text(tr('Отключиться от ПК')),
                  ),
                if (!conn.connected && conn.host.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      conn.reconnectNow();
                    },
                    icon: const Icon(Icons.refresh),
                    label: Text(tr('Подключиться')),
                  ),
                ],
                const SizedBox(height: 8),
                FilledButton.tonalIcon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    Navigator.push(context, MaterialPageRoute(builder: (_) => const ConnectScreen()));
                  },
                  icon: const Icon(Icons.qr_code_2),
                  label: Text(tr('Подключиться к другому ПК')),
                ),
                if (pcs.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(tr('Сохранённые ПК'), style: Theme.of(ctx).textTheme.labelLarge),
                  const SizedBox(height: 6),
                  ...pcs.map((pc) => ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.computer_outlined),
                        title: Text((pc['name'] ?? 'ПК').toString()),
                        subtitle: Text('${pc['host']}:${pc['port']}'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () async {
                          Navigator.pop(ctx);
                          await _connectToSaved(pc);
                        },
                      )),
                ],
              ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _connectToSaved(Map<String, dynamic> pc) async {
    final codeCtrl = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text((pc['name'] ?? 'ПК').toString()),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('${pc['host']}:${pc['port']}', style: TextStyle(color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
            const SizedBox(height: 14),
            TextField(
              controller: codeCtrl,
              keyboardType: TextInputType.number,
              autofocus: true,
              decoration: InputDecoration(labelText: tr('Код подключения'), hintText: '6 цифр с экрана ПК'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Отмена'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, codeCtrl.text.trim()), child: Text(tr('Подключиться'))),
        ],
      ),
    );
    if (code == null) return;
    try {
      final h = pc['host'].toString();
      final p = (pc['port'] ?? 47801) as int;
      await conn.connect(
        h: h,
        p: p,
        code: code.isEmpty ? null : code,
        useToken: code.isEmpty ? conn.tokenFor(h, p) : null,
      );
    } catch (e) {
      if (mounted) showToast(context, conn.lastError ?? 'Не удалось подключиться', error: true);
    }
  }

  Widget _statusBlock(BuildContext ctx) {
    final scheme = Theme.of(ctx).colorScheme;
    final (color, label) = switch (conn.status) {
      ConnStatus.connected => (const Color(0xFF22C59B), tr('Подключено')),
      ConnStatus.connecting => (const Color(0xFFEAB308), tr('Подключение…')),
      ConnStatus.reconnecting => (const Color(0xFFEAB308), tr('Переподключение…')),
      ConnStatus.waitingPc => (const Color(0xFF4C8DFF), tr('Ожидание ПК…')),
      ConnStatus.disconnected => (scheme.onSurfaceVariant, tr('Не подключено')),
    };
    return Row(
      children: [
        Container(width: 12, height: 12, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(conn.pcName.isNotEmpty ? conn.pcName : label,
                  style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              Text(
                conn.connected
                    ? '$label • ${conn.host}:${conn.port}'
                    : (conn.lastError ?? (conn.host.isEmpty ? tr('Нажмите, чтобы подключиться или выбрать ПК') : '${conn.host}:${conn.port}')),
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ConnectionCard extends StatelessWidget {
  final VoidCallback onTap;
  const _ConnectionCard({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (color, label) = switch (conn.status) {
      ConnStatus.connected => (const Color(0xFF22C59B), tr('Подключено')),
      ConnStatus.connecting => (const Color(0xFFEAB308), tr('Подключение…')),
      ConnStatus.reconnecting => (const Color(0xFFEAB308), tr('Переподключение…')),
      ConnStatus.waitingPc => (const Color(0xFF4C8DFF), tr('Ожидание ПК…')),
      ConnStatus.disconnected => (const Color(0xFF8A94A6), tr('Не подключено')),
    };
    final subtitle = conn.connected
        ? '${conn.host}:${conn.port}'
        : conn.status == ConnStatus.disconnected
            ? tr('Нажмите, чтобы подключиться или выбрать ПК')
            : (conn.lastError ?? '${conn.host}:${conn.port}');
    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          Stack(
            alignment: Alignment.center,
            children: [
              Container(width: 40, height: 40, decoration: BoxDecoration(color: color.withValues(alpha: 0.16), shape: BoxShape.circle)),
              Container(width: 12, height: 12, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
            ],
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        conn.pcName.isNotEmpty && conn.status != ConnStatus.disconnected ? conn.pcName : label,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    if (conn.connected) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(color: color.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(8)),
                        child: Text(label, style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w700)),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(subtitle, overflow: TextOverflow.ellipsis, style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
              ],
            ),
          ),
          Icon(Icons.expand_more, color: scheme.onSurfaceVariant),
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;
  final bool locked;
  final Widget? child;

  const _Tile({
    required this.icon,
    required this.color,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.locked = false,
    this.child,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Opacity(
      opacity: locked ? 0.55 : 1,
      child: AppCard(
        onTap: onTap,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                IconBadge(icon: locked ? Icons.lock_outline : icon, color: color, size: 40),
                const Spacer(),
                if (locked) Icon(Icons.lock, size: 16, color: scheme.onSurfaceVariant),
              ],
            ),
            const SizedBox(height: 10),
            Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            if (subtitle != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(subtitle!, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
              ),
            if (child != null) ...[const SizedBox(height: 8), child!],
          ],
        ),
      ),
    );
  }
}

class _MediaTile extends StatefulWidget {
  final VoidCallback onOpen;
  final void Function(String cmd) onCommand;
  const _MediaTile({required this.onOpen, required this.onCommand});

  @override
  State<_MediaTile> createState() => _MediaTileState();
}

class _MediaTileState extends State<_MediaTile> {
  Timer? _timer;
  Timer? _seekHoldTimer;
  bool _draggingPos = false;
  double _dragPos = 0;
  double? _pendingSeek;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (mounted && conn.media['playing'] == true) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _seekHoldTimer?.cancel();
    super.dispose();
  }

  Future<void> _seekTo(double value) async {
    _seekHoldTimer?.cancel();
    if (!conn.connected) return;
    setState(() => _pendingSeek = value);
    final res = await conn.request({'type': 'media.cmd', 'cmd': 'seek', 'value': value});
    if (!mounted) return;
    if (res['ok'] != true) {
      setState(() => _pendingSeek = null);
      showToast(context, (res['error'] ?? 'Ошибка').toString(), error: true);
      HapticFeedback.heavyImpact();
      return;
    }
    _seekHoldTimer = Timer(const Duration(milliseconds: 250), () {
      if (mounted) setState(() => _pendingSeek = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final media = conn.media;
    final playing = media['playing'] == true;
    final title = (media['title'] ?? '').toString();
    final artist = (media['artist'] ?? '').toString();
    final app = (media['app'] ?? '').toString();
    final duration = (media['duration'] is num) ? (media['duration'] as num).toDouble() : 0.0;
    var position = conn.mediaPositionNow;
    if (_draggingPos) {
      position = _dragPos;
    } else if (_pendingSeek != null) {
      position = _pendingSeek!;
    }
    if (duration > 0) position = position.clamp(0.0, duration);
    final hasMedia = title.isNotEmpty || (media['available'] == true && media['playing'] == true);
    final accent = scheme.primary;
    final canPlayback = conn.perm('media.playback');
    final canSeek = conn.perm('media.seek') && media['can_seek'] == true && duration > 0 && hasMedia;

    Widget cover() {
      final bytes = store.getBool('media.showCover', true) ? artworkBytes(media['artwork']) : null;
      if (bytes != null) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: Image.memory(bytes, width: 84, height: 84, fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, __, ___) => _coverPlaceholder(scheme)),
        );
      }
      return _coverPlaceholder(scheme);
    }

    return AppCard(
      onTap: widget.onOpen,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconBadge(icon: Icons.play_circle_outline, color: accent, size: 30),
              const SizedBox(width: 8),
              Text(tr('Медиа'), style: Theme.of(context).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
              const Spacer(),
              if (app.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)),
                  child: Text(app, style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              cover(),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      hasMedia ? title : tr('Нет активного воспроизведения'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: hasMedia ? null : scheme.onSurfaceVariant,
                          ),
                    ),
                    if (hasMedia && artist.isNotEmpty)
                      Text(artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: scheme.onSurfaceVariant)),
                    const SizedBox(height: 8),
                    _buildTileProgress(context, position, duration, canSeek, accent),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Text(fmtDuration(position), style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                        const Spacer(),
                        Text(duration > 0 ? fmtDuration(duration) : '--:--', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _ctrl(Icons.skip_previous_rounded, () => widget.onCommand('prev'),
                  enabled: hasMedia && canPlayback && media['can_prev'] == true),
              const SizedBox(width: 26),
              GestureDetector(
                onTap: (hasMedia && canPlayback) ? () => widget.onCommand('play_pause') : null,
                child: Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: (hasMedia && canPlayback) ? accent : scheme.surfaceContainerHighest,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      color: (hasMedia && canPlayback) ? Colors.white : scheme.onSurfaceVariant, size: 28),
                ),
              ),
              const SizedBox(width: 26),
              _ctrl(Icons.skip_next_rounded, () => widget.onCommand('next'),
                  enabled: hasMedia && canPlayback && media['can_next'] == true),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTileProgress(BuildContext context, double position, double duration, bool canSeek, Color accent) {
    final max = duration > 0 ? duration : 1.0;
    final value = (duration > 0 ? position : 0.0).clamp(0.0, max);
    final showTooltip = _draggingPos || _pendingSeek != null;
    return SizedBox(
      height: 26,
      child: LayoutBuilder(builder: (context, c) {
        final frac = duration > 0 ? value / duration : 0.0;
        const tooltipWidth = 92.0;
        final maxLeft = c.maxWidth > tooltipWidth ? c.maxWidth - tooltipWidth : 0.0;
        final tooltipLeft = (frac * c.maxWidth - tooltipWidth / 2)
            .clamp(0.0, maxLeft)
            .toDouble();
        return Stack(
          clipBehavior: Clip.none,
          children: [
            // Fixed child order keeps the Slider element alive while dragging.
            Positioned(
              left: tooltipLeft,
              top: -38,
              child: IgnorePointer(
                child: Opacity(
                  opacity: showTooltip ? 1.0 : 0.0,
                  child: Container(
                    width: tooltipWidth,
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                    decoration: BoxDecoration(
                      color: accent,
                      borderRadius: BorderRadius.circular(10),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.26),
                          blurRadius: 8,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: Text(
                      fmtDuration(position),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              bottom: 0,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: canSeek ? () {} : null,
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 5,
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
                    overlayShape: const RoundSliderOverlayShape(overlayRadius: 20),
                    activeTrackColor: accent,
                    inactiveTrackColor: accent.withValues(alpha: 0.22),
                    thumbColor: accent,
                    overlayColor: accent.withValues(alpha: 0.16),
                  ),
                  child: Slider(
                    key: const ValueKey('tile-seek-slider'),
                    value: value,
                    max: max,
                    padding: EdgeInsets.zero,
                    onChanged: canSeek
                        ? (v) {
                            setState(() {
                              _draggingPos = true;
                              _dragPos = v;
                            });
                          }
                        : null,
                    onChangeEnd: canSeek
                        ? (v) {
                            setState(() {
                              _draggingPos = false;
                            });
                            _seekTo(v);
                          }
                        : null,
                  ),
                ),
              ),
            ),
          ],
        );
      }),
    );
  }

  Widget _coverPlaceholder(ColorScheme scheme) {
    return Container(
      width: 84,
      height: 84,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: LinearGradient(colors: [
          scheme.primary.withValues(alpha: 0.35),
          scheme.primary.withValues(alpha: 0.12),
        ]),
      ),
      child: Icon(Icons.music_note_rounded, color: scheme.primary, size: 34),
    );
  }

  Widget _ctrl(IconData icon, VoidCallback onTap, {bool enabled = true}) {
    return IconButton(
      onPressed: enabled ? onTap : null,
      iconSize: 30,
      icon: Icon(icon),
    );
  }
}

class _ScreenTile extends StatelessWidget {
  final VoidCallback onTap;
  const _ScreenTile({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final monitors = (conn.screen['monitors'] is List) ? conn.screen['monitors'] as List : const [];
    return _Tile(
      icon: Icons.monitor_outlined,
      color: const Color(0xFF22C59B),
      title: tr('Экран'),
      onTap: onTap,
      locked: conn.connected && !conn.perm('screen.enabled'),
      child: monitors.isEmpty
          ? Text(conn.connected ? tr('Нет данных') : '—', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12))
          : Column(
              children: monitors.take(3).map((m) {
                final name = (m['name'] ?? '').toString();
                final b = (m['brightness'] is num) ? (m['brightness'] as num).toInt() : 0;
                final ok = m['supports_brightness'] == true;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(shortName(name, 14), maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                          ),
                          Text(ok ? '$b%' : '—', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                        ],
                      ),
                      const SizedBox(height: 3),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: ok ? b / 100 : 0,
                          minHeight: 5,
                          backgroundColor: scheme.surfaceContainerHighest,
                          color: const Color(0xFF22C59B),
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
    );
  }
}

class _MonitoringTile extends StatelessWidget {
  final VoidCallback onTap;
  const _MonitoringTile({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final syncedParams = store.synced('monitoring.tile_params', null);
    final params = syncedParams is List
        ? syncedParams.map((e) => e.toString()).toList()
        : store.getList('monitoring.tileParams', defaultTileMetrics);
    final flat = (conn.monitoring['flat'] is Map) ? conn.monitoring['flat'] as Map : const {};
    return _Tile(
      icon: Icons.monitor_heart_outlined,
      color: const Color(0xFFFF7A45),
      title: tr('Мониторинг'),
      onTap: onTap,
      locked: conn.connected && !conn.perm('monitoring'),
      child: Column(
        children: params.take(2).map((key) {
          final info = metricCatalog[key] ?? metricCatalog['cpu_load']!;
          final v = flat[key];
          final series = conn.series(key, seconds: 60).map((p) => p[1]).toList();
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(shortName(info.label, 15), maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                    ),
                  Text(v is num ? info.format(v) : '—',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: info.color)),
                  ],
                ),
                const SizedBox(height: 2),
                MiniGraph(values: series, color: info.color, height: 30),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }
}

class _PowerTile extends StatelessWidget {
  final VoidCallback onTap;
  const _PowerTile({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final p = conn.power;
    final sched = p['schedule'];
    final accent = const Color(0xFFEAB308);
    Widget body;
    if (sched is Map) {
      final at = (sched['at'] is num) ? (sched['at'] as num).toInt() : 0;
      final dt = DateTime.fromMillisecondsSinceEpoch(at);
      var remaining = (sched['remaining'] is num) ? (sched['remaining'] as num).toInt() : 0;
      final ts = (p['ts'] is num) ? (p['ts'] as num).toInt() : 0;
      if (ts > 0) remaining -= ((DateTime.now().millisecondsSinceEpoch - ts) / 1000).round();
      final action = powerActionPast(sched['action'].toString());
      body = Row(
        children: [
          Icon(Icons.timer_outlined, color: accent, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('$action ${tr('в')} ${fmtClock(dt)}',
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                Text('${tr('через')} ${fmtCountdown(remaining < 0 ? 0 : remaining)}',
                    style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(color: accent.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(8)),
            child: Text(tr('Запланировано'), style: TextStyle(color: accent, fontSize: 11, fontWeight: FontWeight.w700)),
          ),
        ],
      );
    } else {
      final status = p['status']?.toString() ?? '';
      final label = status == 'sleeping'
          ? tr('ПК в спящем режиме')
          : (status == 'shutting_down' || conn.expectOffline ? tr('ПК завершает работу') : tr('ПК работает'));
      final uptime = (p['uptime'] is num) ? (p['uptime'] as num) : 0;
      body = Row(
        children: [
          Icon(status == 'sleeping' ? Icons.bedtime_outlined : Icons.power_settings_new_rounded, color: accent, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                Text(conn.connected ? '${tr('время работы')} ${fmtUptime(uptime)}' : tr('Нет запланированных действий'),
                    style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
          Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
        ],
      );
    }
    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      child: Opacity(
        opacity: (conn.connected && !conn.perm('power.enabled')) ? 0.55 : 1,
        child: Row(
          children: [
            IconBadge(icon: Icons.power_settings_new_rounded, color: accent, size: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('Питание'), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  body,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

