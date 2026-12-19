import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';

import '../core/l10n.dart';
import '../main.dart';

class LockScreen extends StatefulWidget {
  final VoidCallback onUnlocked;
  final bool autoPrompt;
  const LockScreen({super.key, required this.onUnlocked, this.autoPrompt = false});

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  String _pin = '';
  String? _error;
  bool _bioAvailable = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final useBio = store.getBool('security.biometric', false);
    if (!useBio) return;
    try {
      final auth = LocalAuthentication();
      final can = await auth.canCheckBiometrics || await auth.isDeviceSupported();
      if (mounted) setState(() => _bioAvailable = can);
      if (can && widget.autoPrompt) _bio();
    } catch (_) {}
  }

  Future<void> _bio() async {
    try {
      final auth = LocalAuthentication();
      final ok = await auth.authenticate(
        localizedReason: tr('Разблокируйте приложение REMOTION'),
        biometricOnly: false,
        persistAcrossBackgrounding: true,
      );
      if (ok) widget.onUnlocked();
    } catch (_) {}
  }

  void _tap(String d) {
    if (_pin.length >= 8) return;
    setState(() {
      _pin += d;
      _error = null;
    });
    final saved = store.getStr('security.pin', '');
    if (saved.isNotEmpty && _pin.length == saved.length) {
      if (_pin == saved) {
        HapticFeedback.lightImpact();
        widget.onUnlocked();
      } else {
        HapticFeedback.heavyImpact();
        setState(() {
          _error = tr('Неверный PIN-код');
          _pin = '';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.lock_outline, size: 48, color: scheme.primary),
                const SizedBox(height: 14),
                Text('REMOTION', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Text(tr('Введите PIN-код для входа'), style: TextStyle(color: scheme.onSurfaceVariant)),
                const SizedBox(height: 24),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: List.generate(
                    (store.getStr('security.pin', '').length).clamp(4, 8),
                    (i) => Container(
                      width: 14,
                      height: 14,
                      margin: const EdgeInsets.symmetric(horizontal: 6),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: i < _pin.length ? scheme.primary : scheme.surfaceContainerHighest,
                      ),
                    ),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: const TextStyle(color: Color(0xFFFF6B6B))),
                ],
                const SizedBox(height: 22),
                SizedBox(
                  width: 270,
                  child: Column(
                    children: [
                      for (final row in const [['1', '2', '3'], ['4', '5', '6'], ['7', '8', '9']])
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: row
                              .map((d) => _Key(
                                    label: d,
                                    onTap: () => _tap(d),
                                  ))
                              .toList(),
                        ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          _Key(
                            icon: _bioAvailable ? Icons.fingerprint : Icons.backspace_outlined,
                            onTap: () {
                              if (_bioAvailable) {
                                _bio();
                              } else if (_pin.isNotEmpty) {
                                setState(() => _pin = _pin.substring(0, _pin.length - 1));
                              }
                            },
                          ),
                          _Key(label: '0', onTap: () => _tap('0')),
                          _Key(
                            icon: Icons.backspace_outlined,
                            onTap: () {
                              if (_pin.isNotEmpty) setState(() => _pin = _pin.substring(0, _pin.length - 1));
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Key extends StatelessWidget {
  final String? label;
  final IconData? icon;
  final VoidCallback onTap;
  const _Key({this.label, this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Material(
        color: scheme.surfaceContainer,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 76,
            height: 76,
            child: Center(
              child: label != null
                  ? Text(label!, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w500))
                  : Icon(icon, size: 28),
            ),
          ),
        ),
      ),
    );
  }
}