import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../core/l10n.dart';
import '../main.dart';
import '../widgets/common.dart';

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key});

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  final _host = TextEditingController();
  final _port = TextEditingController(text: '47801');
  final _code = TextEditingController();
  bool _discovering = false;
  bool _connecting = false;
  List<Map<String, dynamic>> _found = [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _host.text = conn.host;
    if (conn.port != 47801 && conn.port > 0) _port.text = conn.port.toString();
  }

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _discover() async {
    setState(() {
      _discovering = true;
      _found = [];
      _error = null;
    });
    if (!await conn.ensureLocalNetworkPermission()) {
      if (!mounted) return;
      setState(() {
        _discovering = false;
        _error = conn.lastError;
      });
      showToast(context, conn.lastError ?? 'Нет доступа к локальной сети', error: true);
      return;
    }
    final res = await conn.discover(wait: const Duration(milliseconds: 800));
    if (!mounted) return;
    setState(() {
      _discovering = false;
      _found = res;
      if (res.isEmpty && conn.lastError != null) _error = conn.lastError;
    });
  }

  Future<void> _connect({String? host, int? port, String? code, String? token}) async {
    final h = (host ?? _host.text).trim();
    final p = port ?? int.tryParse(_port.text.trim()) ?? 47801;
    final c = (code ?? _code.text).trim();
    if (h.isEmpty) {
      setState(() => _error = 'Введите адрес ПК');
      return;
    }
    setState(() {
      _connecting = true;
      _error = null;
    });
    try {
      await conn.connect(h: h, p: p, code: c.isEmpty ? null : c, useToken: c.isEmpty ? (token ?? conn.tokenFor(h, p)) : null);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${tr('Подключено')}: ${conn.pcName}')));
      Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = conn.lastError ?? 'Не удалось подключиться к $h:$p';
        });
        HapticFeedback.heavyImpact();
      }
    } finally {
      if (mounted) setState(() => _connecting = false);
    }
  }

  Future<void> _scanQr() async {
    final raw = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const _QrScanPage()),
    );
    if (raw == null || !mounted) return;
    try {
      final uri = Uri.parse(raw);
      final q = uri.queryParameters;
      final h = q['host'] ?? '';
      final p = int.tryParse(q['port'] ?? '') ?? 47801;
      final c = q['code'] ?? '';
      if (h.isEmpty) {
        setState(() => _error = 'Некорректный QR-код');
        return;
      }
      _host.text = h;
      _port.text = p.toString();
      _code.text = c;
      await _connect(host: h, port: p, code: c);
    } catch (_) {
      setState(() => _error = 'Некорректный QR-код');
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Подключение к ПК'))),
      body: ListView(
        padding: EdgeInsets.fromLTRB(16, 4, 16, 24 + MediaQuery.paddingOf(context).bottom),
        children: [
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _ActionCard(
                    icon: Icons.qr_code_scanner_rounded,
                    title: tr('Сканировать QR-код'),
                    subtitle: 'remotion://pair…',
                    color: const Color(0xFF4C8DFF),
                    onTap: _scanQr,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _ActionCard(
                    icon: Icons.wifi_find_rounded,
                    title: tr('Найти ПК в сети'),
                    subtitle: _discovering ? tr('Поиск…') : 'UDP 47800',
                    color: const Color(0xFF22C59B),
                    onTap: _discovering ? null : _discover,
                  ),
                ),
              ],
            ),
          ),
          if (_discovering)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: LinearProgressIndicator(minHeight: 3),
            ),
          if (_found.isNotEmpty) ...[
            SectionHeader(tr('Найденные ПК')),
            ..._found.map((pc) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: AppCard(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    onTap: () {
                      _host.text = pc['host'].toString();
                      _port.text = (pc['port'] ?? 47801).toString();
                      showToast(context, 'Введите код подключения с экрана ПК');
                    },
                    child: Row(
                      children: [
                        const IconBadge(icon: Icons.computer_rounded, color: Color(0xFF22C59B), size: 40),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(pc['name'].toString(), style: const TextStyle(fontWeight: FontWeight.w700)),
                              Text('${pc['host']}:${pc['port']} • v${pc['version']}', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
                            ],
                          ),
                        ),
                        const Icon(Icons.chevron_right),
                      ],
                    ),
                  ),
                )),
          ],
          if (_found.isEmpty && !_discovering)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                'Сервер REMOTION на ПК должен быть запущен. Код подключения и QR-код показаны в окне программы на ПК и обновляются автоматически.',
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13, height: 1.4),
              ),
            ),
          SectionHeader(tr('Подключение по адресу')),
          AppCard(
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: _host,
                        keyboardType: TextInputType.url,
                        decoration: InputDecoration(labelText: tr('Адрес'), hintText: '192.168.1.5'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: _port,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(labelText: tr('Порт')),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _code,
                  keyboardType: TextInputType.number,
                  maxLength: 8,
                  decoration: InputDecoration(
                    labelText: tr('Код подключения'),
                    hintText: '6 цифр с экрана ПК',
                    counterText: '',
                    prefixIcon: const Icon(Icons.password_rounded),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const Icon(Icons.error_outline, color: Color(0xFFFF6B6B), size: 18),
                      const SizedBox(width: 8),
                      Expanded(child: Text(_error!, style: const TextStyle(color: Color(0xFFFF6B6B), fontSize: 13))),
                    ],
                  ),
                ],
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _connecting ? null : () => _connect(),
                    icon: _connecting
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.link_rounded),
                    label: Text(_connecting ? tr('Подключение…') : tr('Подключиться')),
                  ),
                ),
              ],
            ),
          ),
          if (conn.savedPcs.isNotEmpty) ...[
            SectionHeader(tr('Сохранённые ПК')),
            ...conn.savedPcs.map((pc) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: AppCard(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    child: Row(
                      children: [
                        const IconBadge(icon: Icons.computer_outlined, color: Color(0xFF8B5CF6), size: 38),
                        const SizedBox(width: 12),
                        Expanded(
                          child: InkWell(
                            onTap: () async {
                              final h = pc['host'].toString();
                              final p = (pc['port'] ?? 47801) as int;
                              _host.text = h;
                              _port.text = p.toString();
                              final savedToken = conn.tokenFor(h, p);
                              if (savedToken != null && savedToken.isNotEmpty) {
                                await _connect(host: h, port: p, token: savedToken);
                              } else {
                                showToast(context, 'Введите код подключения с экрана ПК');
                              }
                            },
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text((pc['name'] ?? 'ПК').toString(), style: const TextStyle(fontWeight: FontWeight.w700)),
                                Text('${pc['host']}:${pc['port']}', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
                              ],
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: tr('Забыть ПК'),
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () async {
                            await conn.forgetPc(pc['host'].toString(), pc['port'] as int);
                            if (mounted) setState(() {});
                          },
                        ),
                      ],
                    ),
                  ),
                )),
          ],
        ],
      ),
    );
  }
}

class _ActionCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;
  final VoidCallback? onTap;

  const _ActionCard({required this.icon, required this.title, required this.subtitle, required this.color, this.onTap});

  @override
  Widget build(BuildContext context) {
    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IconBadge(icon: icon, color: color, size: 42),
          const SizedBox(height: 10),
          Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
          const SizedBox(height: 2),
          Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12)),
        ],
      ),
    );
  }
}

class _QrScanPage extends StatefulWidget {
  const _QrScanPage();

  @override
  State<_QrScanPage> createState() => _QrScanPageState();
}

class _QrScanPageState extends State<_QrScanPage> {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    formats: const [BarcodeFormat.qrCode],
  );
  bool _handled = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(tr('Сканировать QR-код')),
        actions: [
          IconButton(
            onPressed: () => _controller.toggleTorch(),
            icon: const Icon(Icons.flashlight_on_outlined),
          ),
        ],
      ),
      body: SafeArea(
        child: Stack(
          alignment: Alignment.center,
          children: [
            MobileScanner(
              controller: _controller,
              errorBuilder: (context, error) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.no_photography_outlined, color: Colors.white70, size: 48),
                      const SizedBox(height: 12),
                      Text(
                        tr('Камера недоступна. Разрешите доступ к камере в настройках телефона.'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white70, height: 1.4),
                      ),
                    ],
                  ),
                ),
              ),
              onDetect: (capture) {
                if (_handled) return;
                for (final b in capture.barcodes) {
                  final raw = b.rawValue;
                  if (raw != null && raw.startsWith('remotion://')) {
                    _handled = true;
                    HapticFeedback.mediumImpact();
                    Navigator.pop(context, raw);
                    return;
                  }
                }
              },
            ),
            IgnorePointer(
              child: Container(
                width: 250,
                height: 250,
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.white, width: 3),
                  borderRadius: BorderRadius.circular(24),
                ),
              ),
            ),
            Positioned(
              left: 24,
              right: 24,
              bottom: 24,
              child: Text(
                tr('Наведите камеру на QR-код в окне REMOTION на ПК'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70),
              ),
            ),
          ],
        ),
      ),
    );
  }
}