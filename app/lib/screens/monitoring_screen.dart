import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/l10n.dart';
import '../core/metrics.dart';
import '../core/utils.dart';
import '../main.dart';
import '../widgets/common.dart';
import '../widgets/graphs.dart';

class MonitoringScreen extends StatefulWidget {
  const MonitoringScreen({super.key});

  @override
  State<MonitoringScreen> createState() => _MonitoringScreenState();
}

class _MonitoringScreenState extends State<MonitoringScreen> {
  Timer? _ticker;
  int _gpuIndex = 0;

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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('Мониторинг'))),
      body: ListenableBuilder(
        listenable: Listenable.merge([conn, store]),
        builder: (context, _) {
          final scheme = Theme.of(context).colorScheme;
          if (conn.connected && !conn.perm('monitoring')) {
            return EmptyState(icon: Icons.lock_outline, title: tr('Запрещено на ПК'), subtitle: tr('Запрещено в настройках на ПК'));
          }
          final d = conn.monitoring;
          final empty = d.isEmpty || d['cpu'] == null;
          if (empty) {
            return EmptyState(
              icon: Icons.monitor_heart_outlined,
              title: conn.connected ? tr('Загрузка…') : tr('Нет связи'),
              subtitle: conn.connected ? null : 'Подключитесь к ПК, чтобы видеть состояние системы',
            );
          }
          final showNa = store.getBool('monitoring.showNa', true);
          final blocks = (d['blocks'] is Map) ? d['blocks'] as Map : const {};
          final children = <Widget>[];

          // Header
          children.add(AppCard(
            padding: const EdgeInsets.all(16),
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
                          Text((d['host'] ?? conn.pcName).toString(),
                              style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                          Text((d['os'] ?? '').toString(), style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: (conn.connected ? const Color(0xFF22C59B) : const Color(0xFFEAB308)).withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(conn.connected ? 'Онлайн' : 'Ожидание',
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: conn.connected ? const Color(0xFF22C59B) : const Color(0xFFEAB308))),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Icon(Icons.schedule_rounded, size: 16, color: scheme.onSurfaceVariant),
                    const SizedBox(width: 6),
                    Text('Время работы: ${fmtUptime((d['uptime'] is num) ? d['uptime'] as num : 0)}',
                        style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
                  ],
                ),
              ],
            ),
          ));
          const gap = SizedBox(height: 12);

          // CPU
          if (blocks['cpu'] != false && d['cpu'] is Map) {
            final cpu = Map<String, dynamic>.from(d['cpu'] as Map);
            final load = (cpu['load'] is num) ? (cpu['load'] as num) : 0;
            final cores = (cpu['cores'] is List) ? cpu['cores'] : const [];
            final info = metricCatalog['cpu_load']!;
            children.add(gap);
            children.add(AppCard(
              onTap: () => _openDetail(tr('Процессор'), ['cpu_load'], info.color),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _cardHeader(context, Icons.memory, tr('Процессор'), info.color),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text('${fmtNum(load)}%', style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
                      const SizedBox(width: 10),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          '${cpu['count'] ?? cores.length} ядер • ${cpu['freq'] != null ? '${((cpu['freq'] as num) / 1000).toStringAsFixed(2)} ГГц' : '—'} • ${cpu['temp'] != null ? '${fmtNum(cpu['temp'])} °C' : 'Н/Д'}',
                          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  MiniGraph(values: conn.series('cpu_load').map((p) => p[1]).toList(), color: info.color, height: 58),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: cores.map<Widget>((c) {
                      final v = (c is num) ? c.toDouble() : 0.0;
                      return SizedBox(
                        width: 30,
                        child: Column(
                          children: [
                            Container(
                              height: 26,
                              decoration: BoxDecoration(
                                color: scheme.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(5),
                              ),
                              alignment: Alignment.bottomCenter,
                              child: FractionallySizedBox(
                                heightFactor: (v / 100).clamp(0.0, 1.0),
                                child: Container(
                                  decoration: BoxDecoration(color: v > 85 ? const Color(0xFFF04A6A) : info.color, borderRadius: BorderRadius.circular(4)),
                                ),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text('${v.round()}', style: TextStyle(fontSize: 9, color: scheme.onSurfaceVariant)),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 6),
                  Text((cpu['model'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                ],
              ),
            ));
          }

          // RAM
          if (blocks['ram'] != false && d['ram'] is Map) {
            final ram = Map<String, dynamic>.from(d['ram'] as Map);
            final pct = (ram['percent'] is num) ? (ram['percent'] as num) : 0;
            final info = metricCatalog['ram_pct']!;
            children.add(gap);
            children.add(AppCard(
              onTap: () => _openDetail(tr('Оперативная память'), ['ram_pct', 'ram_used'], info.color),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _cardHeader(context, Icons.developer_board, tr('Оперативная память'), info.color),
                  Text(
                    '${fmtNum((ram['used'] as num?) ?? 0)} / ${fmtNum((ram['total'] as num?) ?? 0)} ГБ (${fmtNum(pct)}%)',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 2),
                  Text('Доступно: ${fmtNum((ram['available'] as num?) ?? 0)} ГБ', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
                  const SizedBox(height: 8),
                  MiniGraph(values: conn.series('ram_pct').map((p) => p[1]).toList(), color: info.color, height: 54),
                ],
              ),
            ));
          }

          // GPU
          if (blocks['gpu'] != false && d['gpu'] is List && (d['gpu'] as List).isNotEmpty) {
            final gpus = (d['gpu'] as List).whereType<Map>().toList();
            final idx = _gpuIndex.clamp(0, gpus.length - 1);
            final g = Map<String, dynamic>.from(gpus[idx]);
            final info = metricCatalog['gpu_load']!;
            children.add(gap);
            children.add(AppCard(
              onTap: () => _openDetail(tr('Видеокарта'), ['gpu_load', 'gpu_temp', 'gpu_mem', 'gpu_power'], info.color),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _cardHeader(context, Icons.videogame_asset_outlined, tr('Видеокарта'), info.color),
                  if (gpus.length > 1)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Wrap(
                        spacing: 6,
                        children: List.generate(gpus.length, (i) {
                          final active = i == idx;
                          return ChoiceChip(
                            label: Text(shortName((gpus[i]['name'] ?? 'GPU $i').toString(), 22), style: const TextStyle(fontSize: 11)),
                            selected: active,
                            onSelected: (_) => setState(() => _gpuIndex = i),
                          );
                        }),
                      ),
                    ),
                  Text((g['name'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                  const SizedBox(height: 4),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(g['load'] != null ? '${fmtNum(g['load'])}%' : 'Н/Д',
                          style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
                      const SizedBox(width: 10),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          g['na'] == true
                              ? 'Датчики видеокарты недоступны'
                              : [
                                  if (g['temp'] != null) '${fmtNum(g['temp'])} °C',
                                  if (g['mem_used'] != null && g['mem_total'] != null) '${fmtNum(g['mem_used'], 0)} / ${fmtNum(g['mem_total'], 0)} МБ',
                                ].join(' • '),
                          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  MiniGraph(values: conn.series('gpu_load').map((p) => p[1]).toList(), color: info.color, height: 54),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 14,
                    runSpacing: 6,
                    children: [
                      _kv(context, 'Ядро', g['core_freq'] != null ? '${fmtNum(g['core_freq'], 0)} МГц' : 'Н/Д'),
                      _kv(context, 'Память', g['mem_freq'] != null ? '${fmtNum(g['mem_freq'], 0)} МГц' : 'Н/Д'),
                      _kv(context, 'Вентилятор', g['fan'] != null ? '${fmtNum(g['fan'], 0)}%' : 'Н/Д'),
                      _kv(context, 'Потребление', g['power'] != null ? '${fmtNum(g['power'])} Вт' : 'Н/Д'),
                    ],
                  ),
                ],
              ),
            ));
          }

          // Network
          if (blocks['network'] != false && d['net'] is Map) {
            final net = Map<String, dynamic>.from(d['net'] as Map);
            final down = metricCatalog['net_down']!;
            final up = metricCatalog['net_up']!;
            children.add(gap);
            children.add(AppCard(
              onTap: () => _openDetail(tr('Интернет'), ['net_down', 'net_up', 'ping'], down.color),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _cardHeader(context, Icons.wifi_rounded, tr('Интернет'), down.color),
                  Row(
                    children: [
                      Icon(Icons.south_rounded, size: 16, color: down.color),
                      const SizedBox(width: 4),
                      Text(fmtSpeed((net['down'] as num?) ?? 0), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                      const SizedBox(width: 16),
                      Icon(Icons.north_rounded, size: 16, color: up.color),
                      const SizedBox(width: 4),
                      Text(fmtSpeed((net['up'] as num?) ?? 0), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                      const Spacer(),
                      Text(net['ping'] != null ? 'Ping ${fmtNum(net['ping'], 0)} мс' : 'Ping Н/Д',
                          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  MiniGraph(
                    values: conn.series('net_down').map((p) => p[1]).toList(),
                    values2: conn.series('net_up').map((p) => p[1]).toList(),
                    color: down.color,
                    color2: up.color,
                    height: 54,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${net['adapter'] ?? '—'}${(net['type'] ?? '').toString().isNotEmpty ? ' • ${net['type']}' : ''} • IP ${net['ip'] ?? '—'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ));
          }

          // Disks
          if (blocks['disks'] != false && d['disks'] is List) {
            final disks = (d['disks'] as List).whereType<Map>().toList();
            final io = (d['disk_io'] is Map) ? Map<String, dynamic>.from(d['disk_io'] as Map) : <String, dynamic>{};
            final rd = metricCatalog['disk_read']!;
            final wr = metricCatalog['disk_write']!;
            children.add(gap);
            children.add(AppCard(
              onTap: () => _openDetail(tr('Диски'), ['disk_read', 'disk_write'], rd.color),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _cardHeader(context, Icons.storage_rounded, tr('Диски'), rd.color),
                  Row(
                    children: [
                      Icon(Icons.download_rounded, size: 15, color: rd.color),
                      const SizedBox(width: 4),
                      Text(io['read'] != null ? '${fmtNum(io['read'], 2)} МБ/с' : '—', style: const TextStyle(fontWeight: FontWeight.w700)),
                      const SizedBox(width: 16),
                      Icon(Icons.upload_rounded, size: 15, color: wr.color),
                      const SizedBox(width: 4),
                      Text(io['write'] != null ? '${fmtNum(io['write'], 2)} МБ/с' : '—', style: const TextStyle(fontWeight: FontWeight.w700)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  MiniGraph(
                    values: conn.series('disk_read').map((p) => p[1]).toList(),
                    values2: conn.series('disk_write').map((p) => p[1]).toList(),
                    color: rd.color,
                    color2: wr.color,
                    height: 48,
                  ),
                  const SizedBox(height: 10),
                  ...disks.map((dk) {
                    final pct = ((dk['percent'] as num?) ?? 0) / 100.0;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text('${dk['mount']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                              const Spacer(),
                              Text('${fmtNum((dk['used'] as num?) ?? 0)} / ${fmtNum((dk['total'] as num?) ?? 0)} ГБ • свободно ${fmtNum((dk['free'] as num?) ?? 0)} ГБ',
                                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                            ],
                          ),
                          const SizedBox(height: 4),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: pct.clamp(0.0, 1.0),
                              minHeight: 6,
                              backgroundColor: scheme.surfaceContainerHighest,
                              color: pct > 0.9 ? const Color(0xFFF04A6A) : (pct > 0.75 ? const Color(0xFFEAB308) : rd.color),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                ],
              ),
            ));
          }

          // Temperatures
          if (blocks['temps'] != false && d['temps'] is List) {
            final temps = (d['temps'] as List).whereType<Map>().where((t) => showNa || t['value'] != null).toList();
            if (temps.isNotEmpty) {
              children.add(gap);
              children.add(AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _cardHeader(context, Icons.thermostat_rounded, tr('Температуры'), const Color(0xFFFF7A45)),
                    ...temps.map((t) {
                      final v = t['value'];
                      final status = (t['status'] ?? 'na').toString();
                      final color = switch (status) {
                        'hot' => const Color(0xFFF04A6A),
                        'warm' => const Color(0xFFEAB308),
                        'ok' => const Color(0xFF22C59B),
                        _ => scheme.onSurfaceVariant,
                      };
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Row(
                          children: [
                            Container(width: 9, height: 9, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                            const SizedBox(width: 10),
                            Expanded(child: Text((t['name'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13))),
                            Text(v is num ? '${fmtNum(v)} °C' : 'Н/Д',
                                style: TextStyle(fontWeight: FontWeight.w700, color: v is num ? color : scheme.onSurfaceVariant)),
                          ],
                        ),
                      );
                    }),
                  ],
                ),
              ));
            }
          }

          // Fans
          if (blocks['fans'] != false && d['fans'] is List && showNa) {
            final fans = (d['fans'] as List).whereType<Map>().toList();
            if (fans.isNotEmpty) {
              children.add(gap);
              children.add(AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _cardHeader(context, Icons.toys_outlined, tr('Вентиляторы'), const Color(0xFF4C8DFF)),
                    ...fans.map((f) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          child: Row(
                            children: [
                              Expanded(child: Text((f['name'] ?? '').toString(), style: const TextStyle(fontSize: 13))),
                              Text(f['rpm'] != null ? f['rpm'].toString() : 'Н/Д',
                                  style: TextStyle(fontWeight: FontWeight.w700, color: f['rpm'] != null ? null : scheme.onSurfaceVariant)),
                            ],
                          ),
                        )),
                  ],
                ),
              ));
            }
          }

          return ListView(padding: EdgeInsets.fromLTRB(16, 4, 16, 28 + MediaQuery.paddingOf(context).bottom), children: children);
        },
      ),
    );
  }

  Widget _cardHeader(BuildContext context, IconData icon, String title, Color color) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 8),
          Text(title, style: Theme.of(context).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
          const Spacer(),
          Icon(Icons.open_in_full_rounded, size: 14, color: Theme.of(context).colorScheme.onSurfaceVariant),
        ],
      ),
    );
  }

  Widget _kv(BuildContext context, String k, String v) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(k, style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
        Text(v, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
      ],
    );
  }

  void _openDetail(String title, List<String> metrics, Color color) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => MonitoringDetailScreen(title: title, metrics: metrics, color: color)));
  }
}

class MonitoringDetailScreen extends StatefulWidget {
  final String title;
  final List<String> metrics;
  final Color color;
  const MonitoringDetailScreen({super.key, required this.title, required this.metrics, required this.color});

  @override
  State<MonitoringDetailScreen> createState() => _MonitoringDetailScreenState();
}

class _MonitoringDetailScreenState extends State<MonitoringDetailScreen> {
  int _period = 60;
  int _metricIndex = 0;
  double? _cursorX;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _period = store.getInt('monitoring.defaultPeriod', 60);
    if (![60, 300, 900, 3600].contains(_period)) _period = 60;
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    conn.send({
      'type': 'monitoring.history',
      'id': 'hist_${widget.metrics.join('_')}',
      'metrics': widget.metrics,
      'seconds': _period,
    });
    // history arrives via state change; give it a moment
    await Future.delayed(const Duration(milliseconds: 350));
    if (mounted) setState(() => _loading = false);
  }

  List<List<double>> _points(String key) {
    final server = conn.serverHistory[key];
    if (server != null && server.isNotEmpty) return server;
    final now = DateTime.now().millisecondsSinceEpoch / 1000.0;
    return conn.series(key, seconds: _period).map((p) => [p[0], p[1]]).toList();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final info = metricCatalog[widget.metrics[_metricIndex.clamp(0, widget.metrics.length - 1)]] ?? metricCatalog['cpu_load']!;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: ListenableBuilder(
        listenable: conn,
        builder: (context, _) {
          final pts = _points(info.key);
          final values = pts.map((p) => p[1]).toList();
          final maxV = values.isEmpty ? 0.0 : values.reduce(math.max);
          final minV = values.isEmpty ? 0.0 : values.reduce(math.min);
          final avgV = values.isEmpty ? 0.0 : values.reduce((a, b) => a + b) / values.length;
          final latest = values.isEmpty ? null : values.last;
          // nearest point at cursor
          double? cursorT;
          double? cursorV;
          if (_cursorX != null && pts.isNotEmpty) {
            final minT = pts.map((p) => p[0]).reduce(math.min);
            final maxT = pts.map((p) => p[0]).reduce(math.max);
            final t = minT + (_cursorX! / (context.size?.width ?? 1)) * math.max(1e-6, maxT - minT);
            var best = pts.first;
            for (final p in pts) {
              if ((p[0] - t).abs() < (best[0] - t).abs()) best = p;
            }
            cursorT = best[0];
            cursorV = best[1];
          }
          return ListView(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 24 + MediaQuery.paddingOf(context).bottom),
            children: [
              if (widget.metrics.length > 1)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Wrap(
                    spacing: 8,
                    children: List.generate(widget.metrics.length, (i) {
                      final m = metricCatalog[widget.metrics[i]];
                      return ChoiceChip(
                        label: Text(m?.label ?? widget.metrics[i], style: const TextStyle(fontSize: 12)),
                        selected: i == _metricIndex,
                        onSelected: (_) => setState(() {
                          _metricIndex = i;
                          _cursorX = null;
                        }),
                      );
                    }),
                  ),
                ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(latest != null ? info.format(latest) : '—',
                      style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800, color: widget.color)),
                  const Spacer(),
                  Text(info.label, style: TextStyle(color: scheme.onSurfaceVariant)),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [60, 300, 900, 3600].map((p) {
                  final label = p == 60 ? '1 мин' : (p == 300 ? '5 мин' : (p == 900 ? '15 мин' : '1 час'));
                  final active = p == _period;
                  return ChoiceChip(
                    label: Text(label, style: TextStyle(fontSize: 12, color: active ? Colors.white : null)),
                    selected: active,
                    selectedColor: widget.color,
                    onSelected: (_) {
                      setState(() {
                        _period = p;
                        _cursorX = null;
                      });
                      _load();
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),
              AppCard(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    SizedBox(
                      height: 240,
                      child: LayoutBuilder(builder: (context, c) {
                        return GestureDetector(
                          onPanDown: (d) => setState(() => _cursorX = d.localPosition.dx),
                          onPanUpdate: (d) => setState(() => _cursorX = d.localPosition.dx),
                          onPanEnd: (_) => setState(() => _cursorX = null),
                          child: _loading && pts.isEmpty
                              ? const Center(child: CircularProgressIndicator())
                              : DetailGraph(points: pts, color: info.color, cursorX: _cursorX),
                        );
                      }),
                    ),
                    const SizedBox(height: 8),
                    if (cursorT != null)
                      Row(
                        children: [
                          Container(width: 8, height: 8, decoration: BoxDecoration(color: info.color, shape: BoxShape.circle)),
                          const SizedBox(width: 6),
                          Text('${info.format(cursorV ?? 0)}', style: const TextStyle(fontWeight: FontWeight.w800)),
                          const Spacer(),
                          Text(timeLabel(cursorT!), style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
                        ],
                      )
                    else
                      Text('Коснитесь графика, чтобы увидеть точное значение', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  _stat(context, 'Максимум', info.format(maxV), const Color(0xFFF04A6A)),
                  const SizedBox(width: 8),
                  _stat(context, 'Среднее', info.format(avgV), widget.color),
                  const SizedBox(width: 8),
                  _stat(context, 'Минимум', info.format(minV), const Color(0xFF22C59B)),
                ],
              ),
              const SizedBox(height: 10),
              Text('Период: ${_period == 60 ? '1 минута' : (_period == 300 ? '5 минут' : (_period == 900 ? '15 минут' : '1 час'))} • точек: ${pts.length}',
                  style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
            ],
          );
        },
      ),
    );
  }

  String timeLabel(double epochSec) {
    final dt = DateTime.fromMillisecondsSinceEpoch((epochSec * 1000).round());
    return '${pad2(dt.hour)}:${pad2(dt.minute)}:${pad2(dt.second)}';
  }

  Widget _stat(BuildContext context, String label, String value, Color color) {
    return Expanded(
      child: AppCard(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            const SizedBox(height: 4),
            Text(value, style: TextStyle(fontWeight: FontWeight.w800, color: color, fontSize: 15)),
          ],
        ),
      ),
    );
  }
}