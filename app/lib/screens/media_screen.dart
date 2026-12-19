import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/l10n.dart';
import '../core/utils.dart';
import '../main.dart';
import '../widgets/common.dart';

class MediaScreen extends StatefulWidget {
  const MediaScreen({super.key});

  @override
  State<MediaScreen> createState() => _MediaScreenState();
}

class _MediaScreenState extends State<MediaScreen> {
  Timer? _ticker;
  bool _draggingPos = false;
  double _dragPos = 0;
  double? _pendingSeek;
  bool _draggingVol = false;
  double _dragVol = 0;
  DateTime _lastVolSent = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _volSendTimer;
  Timer? _seekHoldTimer;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (mounted && conn.media['playing'] == true) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _volSendTimer?.cancel();
    _seekHoldTimer?.cancel();
    super.dispose();
  }

  Future<void> _cmd(String cmd, [Map<String, dynamic> extra = const {}]) async {
    if (!conn.connected) return;
    final res = await conn.request({'type': 'media.cmd', 'cmd': cmd, ...extra});
    if (res['ok'] != true && mounted) {
      showToast(context, (res['error'] ?? 'Ошибка').toString(), error: true);
      HapticFeedback.heavyImpact();
    }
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
    // Keep showing the requested target briefly until the new state arrives.
    _seekHoldTimer = Timer(const Duration(milliseconds: 250), () {
      if (mounted) setState(() => _pendingSeek = null);
    });
  }

  void _setVolume(double value, {bool finalSend = true}) {
    final v = value.clamp(0.0, 100.0);
    if (finalSend) {
      _volSendTimer?.cancel();
      conn.request({'type': 'media.cmd', 'cmd': 'volume', 'value': v.round()});
      _lastVolSent = DateTime.now();
    } else {
      if (DateTime.now().difference(_lastVolSent).inMilliseconds > 100) {
        _lastVolSent = DateTime.now();
        conn.request({'type': 'media.cmd', 'cmd': 'volume', 'value': v.round()});
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('Медиа'))),
      body: ListenableBuilder(
        listenable: Listenable.merge([conn, store]),
        builder: (context, _) {
          final scheme = Theme.of(context).colorScheme;
          final m = conn.media;
          final locked = conn.connected && !conn.perm('media.enabled');
          if (locked) {
            return EmptyState(icon: Icons.lock_outline, title: tr('Запрещено на ПК'), subtitle: tr('Запрещено в настройках на ПК'));
          }
          final playing = m['playing'] == true;
          final title = (m['title'] ?? '').toString();
          final artist = (m['artist'] ?? '').toString();
          final album = (m['album'] ?? '').toString();
          final app = (m['app'] ?? '').toString();
          final duration = (m['duration'] is num) ? (m['duration'] as num).toDouble() : 0.0;
          var position = conn.mediaPositionNow;
          if (_draggingPos) {
            position = _dragPos;
          } else if (_pendingSeek != null) {
            position = _pendingSeek!;
          }
          if (duration > 0) position = position.clamp(0.0, duration);
          final hasMedia = title.isNotEmpty || m['available'] == true;
          final canPlayback = conn.perm('media.playback') && hasMedia;
          final canSeek = conn.perm('media.seek') && m['can_seek'] == true && duration > 0;
          final seekStep = store.getInt('media.seekStep', 10);
          final showSeekButtons = store.getBool('media.showSeekButtons', true);
          final cover = m['artwork'];
          final showCover = store.getBool('media.showCover', true);
          final volume = _draggingVol ? _dragVol : ((m['volume'] is num) ? (m['volume'] as num).toDouble() : 0.0);
          final muted = m['muted'] == true;
          final device = (m['device'] is Map) ? Map<String, dynamic>.from(m['device'] as Map) : <String, dynamic>{};
          final canVolume = conn.perm('media.volume');
          final volStep = store.getInt('media.volumeStep', 2);

          return ListView(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 24 + MediaQuery.paddingOf(context).bottom),
            children: [
              Center(
                child: Container(
                  width: 230,
                  height: 230,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(28),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [scheme.primary.withValues(alpha: 0.45), scheme.primary.withValues(alpha: 0.12)],
                    ),
                    boxShadow: [BoxShadow(color: scheme.primary.withValues(alpha: 0.18), blurRadius: 40, offset: const Offset(0, 16))],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: (showCover && artworkBytes(cover) != null)
                      ? Image.memory(
                          artworkBytes(cover)!,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                          errorBuilder: (_, __, ___) => Icon(Icons.music_note_rounded, size: 92, color: scheme.primary),
                        )
                      : Icon(Icons.music_note_rounded, size: 92, color: scheme.primary.withValues(alpha: 0.8)),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                hasMedia ? (title.isEmpty ? '—' : title) : tr('Нет активного воспроизведения'),
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800, color: hasMedia ? null : scheme.onSurfaceVariant),
              ),
              if (hasMedia && (artist.isNotEmpty || album.isNotEmpty)) ...[
                const SizedBox(height: 4),
                Text(
                  [artist, album].where((e) => e.isNotEmpty).join(' • '),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 15),
                ),
              ],
              if (app.isNotEmpty) ...[
                const SizedBox(height: 8),
                Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(10)),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.apps_rounded, size: 14, color: scheme.onSurfaceVariant),
                        const SizedBox(width: 5),
                        Text(app, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              _buildProgress(context, position, duration, canSeek),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _iconBtn(
                    Icons.repeat_rounded,
                    active: (m['repeat'] ?? 'none') != 'none',
                    enabled: m['can_repeat'] == true && canPlayback,
                    badge: switch (m['repeat']) { 'one' => '1', 'list' => '∞', _ => null },
                    onTap: () => _cmd('repeat_next'),
                    tooltip: tr('Повтор'),
                  ),
                  _iconBtn(Icons.skip_previous_rounded, enabled: canPlayback && m['can_prev'] == true, onTap: () => _cmd('prev'), size: 34),
                  if (showSeekButtons)
                    _iconBtn(Icons.replay_10_rounded, enabled: canSeek, onTap: () => _cmd('seek_by', {'value': -seekStep}))
                  else
                    const SizedBox(width: 40),
                  GestureDetector(
                    onTap: canPlayback ? () => _cmd('play_pause') : null,
                    child: Container(
                      width: 74,
                      height: 74,
                      decoration: BoxDecoration(
                        color: canPlayback ? scheme.primary : scheme.surfaceContainerHighest,
                        shape: BoxShape.circle,
                        boxShadow: canPlayback
                            ? [BoxShadow(color: scheme.primary.withValues(alpha: 0.35), blurRadius: 22, offset: const Offset(0, 8))]
                            : null,
                      ),
                      child: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                          size: 44, color: canPlayback ? Colors.white : scheme.onSurfaceVariant),
                    ),
                  ),
                  if (showSeekButtons)
                    _iconBtn(Icons.forward_10_rounded, enabled: canSeek, onTap: () => _cmd('seek_by', {'value': seekStep}))
                  else
                    const SizedBox(width: 40),
                  _iconBtn(Icons.skip_next_rounded, enabled: canPlayback && m['can_next'] == true, onTap: () => _cmd('next'), size: 34),
                  _iconBtn(
                    Icons.shuffle_rounded,
                    active: m['shuffle'] == true,
                    enabled: m['can_shuffle'] == true && canPlayback,
                    onTap: () => _cmd('shuffle'),
                    tooltip: tr('Случайный порядок'),
                  ),
                ],
              ),
              const SizedBox(height: 22),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(muted ? Icons.volume_off_rounded : Icons.volume_up_rounded, color: scheme.primary, size: 22),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(tr('Громкость'), style: Theme.of(context).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
                              Text(
                                (device['name'] ?? '').toString().isEmpty ? '—' : device['name'].toString(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: tr('Без звука'),
                          onPressed: canVolume ? () => _cmd('mute') : null,
                          icon: Icon(muted ? Icons.volume_off_rounded : Icons.volume_mute_outlined),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        IconButton(
                          onPressed: canVolume ? () => _setVolume(volume - volStep) : null,
                          icon: const Icon(Icons.remove_rounded),
                        ),
                        Expanded(
                          child: Slider(
                            value: volume.clamp(0.0, 100.0),
                            max: 100,
                            onChanged: canVolume
                                ? (v) {
                                    setState(() {
                                      _draggingVol = true;
                                      _dragVol = v;
                                    });
                                    _setVolume(v, finalSend: false);
                                  }
                                : null,
                            onChangeEnd: canVolume
                                ? (v) {
                                    setState(() => _draggingVol = false);
                                    _setVolume(v);
                                  }
                                : null,
                          ),
                        ),
                        IconButton(
                          onPressed: canVolume ? () => _setVolume(volume + volStep) : null,
                          icon: const Icon(Icons.add_rounded),
                        ),
                        SizedBox(
                          width: 44,
                          child: Text('${volume.round()}%', textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ],
                    ),
                    if (!canVolume)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Row(children: [
                          const ServerBadge(),
                          const SizedBox(width: 8),
                          Expanded(child: Text(tr('Изменение громкости запрещено на ПК'), style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant))),
                        ]),
                      ),
                  ],
                ),
              ),
              if (conn.limit('media.can_app_volume', false) == true && m['app_volume'] is Map && store.getBool('media.showAppVolume', true)) ...[
                const SizedBox(height: 12),
                _appVolumeCard(context, Map<String, dynamic>.from(m['app_volume'] as Map)),
              ],
              if (conn.limit('media.can_output', false) == true && store.getBool('media.showOutputs', true) && m['devices'] is List && (m['devices'] as List).isNotEmpty) ...[
                const SizedBox(height: 12),
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Устройство воспроизведения', style: Theme.of(context).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 4),
                      ...(m['devices'] as List).whereType<Map>().map((d) {
                        final active = d['active'] == true;
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          leading: Icon(active ? Icons.radio_button_checked : Icons.radio_button_off,
                              color: active ? scheme.primary : scheme.onSurfaceVariant),
                          title: Text((d['name'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
                          onTap: active ? null : () => _cmd('output', {'device': d['id']}),
                        );
                      }),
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

  Widget _buildProgress(BuildContext context, double position, double duration, bool canSeek) {
    final scheme = Theme.of(context).colorScheme;
    final display = _draggingPos ? _dragPos.clamp(0.0, duration > 0 ? duration : 1.0) : position;
    final max = duration > 0 ? duration : 1.0;
    final value = display.clamp(0.0, max);
    final showTooltip = _draggingPos || _pendingSeek != null;
    return Column(
      children: [
        LayoutBuilder(builder: (context, c) {
          final frac = duration > 0 ? value / duration : 0.0;
          const tooltipWidth = 100.0;
          const trackPadding = 24.0;
          final maxLeft = c.maxWidth > tooltipWidth ? c.maxWidth - tooltipWidth : 0.0;
          final tooltipLeft = (trackPadding + frac * (c.maxWidth - trackPadding * 2) - tooltipWidth / 2)
              .clamp(0.0, maxLeft)
              .toDouble();
          return SizedBox(
            height: 92,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                // Keep the Stack children stable: hiding/showing the bubble
                // must not recreate the Slider and cancel its drag gesture.
                Positioned(
                  left: tooltipLeft,
                  top: 0,
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: showTooltip ? 1.0 : 0.0,
                      child: Container(
                        width: tooltipWidth,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        decoration: BoxDecoration(
                          color: scheme.primary,
                          borderRadius: BorderRadius.circular(12),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.28),
                              blurRadius: 10,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Text(
                          fmtDuration(display),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 6,
                      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 9),
                      overlayShape: const RoundSliderOverlayShape(overlayRadius: 22),
                    ),
                    child: Slider(
                      key: const ValueKey('media-seek-slider'),
                      value: value,
                      max: max,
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
              ],
            ),
          );
        }),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              Text(fmtDuration(display), style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
              const Spacer(),
              Text(duration > 0 ? fmtDuration(duration) : '--:--', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _appVolumeCard(BuildContext context, Map<String, dynamic> appVol) {
    final name = (appVol['name'] ?? '').toString();
    final vol = (appVol['volume'] is num) ? (appVol['volume'] as num).toDouble() : 0.0;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Громкость приложения: $name', style: Theme.of(context).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
          Slider(
            value: vol.clamp(0.0, 100.0),
            max: 100,
            onChanged: (v) => setState(() {}),
            onChangeEnd: (v) => _cmd('app_volume', {'app': name, 'value': v.round()}),
          ),
        ],
      ),
    );
  }

  Widget _iconBtn(IconData icon,
      {bool enabled = true, bool active = false, double size = 28, VoidCallback? onTap, String? badge, String? tooltip}) {
    final scheme = Theme.of(context).colorScheme;
    final color = !enabled ? scheme.onSurfaceVariant.withValues(alpha: 0.4) : (active ? scheme.primary : scheme.onSurface);
    final btn = InkWell(
      borderRadius: BorderRadius.circular(24),
      onTap: enabled ? onTap : null,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Icon(icon, size: size, color: color),
            if (badge != null)
              Positioned(
                right: -6,
                top: -4,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0),
                  decoration: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(6)),
                  child: Text(badge, style: const TextStyle(fontSize: 9, color: Colors.white, fontWeight: FontWeight.w800)),
                ),
              ),
          ],
        ),
      ),
    );
    return tooltip != null ? Tooltip(message: tooltip, child: btn) : btn;
  }
}