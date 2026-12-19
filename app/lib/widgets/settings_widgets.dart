import 'package:flutter/material.dart';

import 'common.dart';

class SettingsCard extends StatelessWidget {
  final List<Widget> children;
  final EdgeInsetsGeometry margin;
  const SettingsCard({super.key, required this.children, this.margin = const EdgeInsets.only(bottom: 12)});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final list = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      list.add(children[i]);
      if (i < children.length - 1) {
        list.add(Divider(height: 1, indent: 16, endIndent: 16, color: scheme.outline.withValues(alpha: 0.18)));
      }
    }
    return Padding(
      padding: margin,
      child: AppCard(padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4), child: Column(children: list)),
    );
  }
}

class SwitchRow extends StatelessWidget {
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool server;
  final IconData? icon;

  const SwitchRow({super.key, required this.title, required this.value, this.onChanged, this.subtitle, this.server = false, this.icon});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          if (icon != null) ...[Icon(icon, size: 20, color: scheme.onSurfaceVariant), const SizedBox(width: 12)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                    if (server) const ServerBadge(),
                  ],
                ),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(subtitle!, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant, height: 1.3)),
                  ),
              ],
            ),
          ),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class ChoiceRow extends StatelessWidget {
  final String title;
  final String valueLabel;
  final VoidCallback? onTap;
  final String? subtitle;
  final bool server;
  final IconData? icon;

  const ChoiceRow({super.key, required this.title, required this.valueLabel, this.onTap, this.subtitle, this.server = false, this.icon});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        child: Row(
          children: [
            if (icon != null) ...[Icon(icon, size: 20, color: scheme.onSurfaceVariant), const SizedBox(width: 12)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                      if (server) const ServerBadge(),
                    ],
                  ),
                  if (subtitle != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(subtitle!, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant, height: 1.3)),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(valueLabel,
                  textAlign: TextAlign.right, style: TextStyle(color: onTap == null ? scheme.onSurfaceVariant : scheme.primary, fontWeight: FontWeight.w600, fontSize: 14)),
            ),
            if (onTap != null) Icon(Icons.chevron_right, size: 20, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

class SliderRow extends StatelessWidget {
  final String title;
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final String valueLabel;
  final ValueChanged<double>? onChanged;
  final String? subtitle;

  const SliderRow({
    super.key,
    required this.title,
    required this.value,
    required this.min,
    required this.max,
    required this.valueLabel,
    this.divisions,
    this.onChanged,
    this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500))),
              Text(valueLabel, style: TextStyle(fontWeight: FontWeight.w700, color: scheme.primary)),
            ],
          ),
          if (subtitle != null) Text(subtitle!, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
          Slider(value: value.clamp(min, max), min: min, max: max, divisions: divisions, onChanged: onChanged),
        ],
      ),
    );
  }
}

class NavRow extends StatelessWidget {
  final String title;
  final String? subtitle;
  final IconData? icon;
  final VoidCallback? onTap;
  final Widget? trailing;

  const NavRow({super.key, required this.title, this.subtitle, this.icon, this.onTap, this.trailing});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        child: Row(
          children: [
            if (icon != null) ...[Icon(icon, size: 20, color: scheme.onSurfaceVariant), const SizedBox(width: 12)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                  if (subtitle != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(subtitle!, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant, height: 1.3)),
                    ),
                ],
              ),
            ),
            if (trailing != null) trailing!,
            if (onTap != null) Icon(Icons.chevron_right, size: 20, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

Future<String?> pickOption(BuildContext context, String title, List<(String, String)> options, String current) async {
  final res = await showDialog<String>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text(title),
      children: options.map((o) {
        final selected = o.$1 == current;
        return SimpleDialogOption(
          onPressed: () => Navigator.pop(ctx, o.$1),
          child: Row(
            children: [
              Icon(selected ? Icons.radio_button_checked : Icons.radio_button_off,
                  color: selected ? Theme.of(ctx).colorScheme.primary : Theme.of(ctx).colorScheme.onSurfaceVariant, size: 22),
              const SizedBox(width: 12),
              Expanded(child: Text(o.$2, style: TextStyle(fontWeight: selected ? FontWeight.w700 : FontWeight.w400))),
            ],
          ),
        );
      }).toList(),
    ),
  );
  return res;
}

Future<String?> askText(BuildContext context, String title, {String? initial, String? hint, bool obscure = false, int? maxLength, TextInputType? keyboard}) {
  final ctrl = TextEditingController(text: initial ?? '');
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        obscureText: obscure,
        maxLength: maxLength,
        keyboardType: keyboard,
        decoration: InputDecoration(hintText: hint, counterText: ''),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('OK')),
      ],
    ),
  );
}

Future<bool> askConfirm(BuildContext context, String title, String text) async {
  final res = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(text, style: const TextStyle(height: 1.4)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('OK')),
      ],
    ),
  );
  return res == true;
}

class ServerNote extends StatelessWidget {
  final String text;
  const ServerNote(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.cloud_outlined, size: 14, color: scheme.onSurfaceVariant),
          const SizedBox(width: 6),
          Expanded(child: Text(text, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant, height: 1.35))),
        ],
      ),
    );
  }
}