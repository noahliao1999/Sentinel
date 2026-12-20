import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../core/ui.dart';

/// 设置页通用表单项：上方小标签 + 输入框，风格与全站一致。
class SettingsField extends StatelessWidget {
  const SettingsField(
    this.label,
    this.controller, {
    super.key,
    this.hint,
    this.helper,
    this.obscure = false,
    this.enabled = true,
    this.suffix,
    this.keyboardType,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;
  final String? helper;
  final bool obscure;
  final bool enabled;
  final Widget? suffix;
  final TextInputType? keyboardType;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.inkSoft,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          TextField(
            controller: controller,
            obscureText: obscure,
            enabled: enabled,
            keyboardType: keyboardType,
            decoration: InputDecoration(
              hintText: hint,
              helperText: helper,
              helperMaxLines: 2,
              suffixIcon: suffix,
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
        ],
      ),
    );
  }
}

/// 配置状态胶囊：已配置为绿、未配置为琥珀。
class SettingsStatusChip extends StatelessWidget {
  const SettingsStatusChip({
    super.key,
    required this.ok,
    required this.okLabel,
    required this.badLabel,
  });

  final bool ok;
  final String okLabel;
  final String badLabel;

  @override
  Widget build(BuildContext context) =>
      StatusChip(label: ok ? okLabel : badLabel, color: ok ? AppColors.down : AppColors.warn);
}

/// 只读键值行：左侧灰标签，右侧值。
class SettingsKv extends StatelessWidget {
  const SettingsKv({
    super.key,
    required this.label,
    required this.value,
    this.mono = false,
  });

  final String label;
  final String value;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 108,
            child: Text(label,
                style: const TextStyle(fontSize: 11, color: AppColors.muted)),
          ),
          Expanded(
            child: SelectableText(
              value.isEmpty ? '—' : value,
              style: TextStyle(
                fontSize: 12,
                color: AppColors.inkSoft,
                height: 1.45,
                fontFamily: mono ? 'Menlo' : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 设置卡片底部的小字说明。
class SettingsNote extends StatelessWidget {
  const SettingsNote(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: const TextStyle(fontSize: 11, color: AppColors.muted, height: 1.6),
      );
}

/// 设置页的统一主按钮样式。
class SettingsPrimaryButton extends StatelessWidget {
  const SettingsPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon = Icons.save_outlined,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData icon;
  final bool busy;

  @override
  Widget build(BuildContext context) => FilledButton.icon(
        icon: Icon(busy ? Icons.hourglass_top : icon, size: 16),
        label: Text(busy ? '$label…' : label),
        onPressed: busy ? null : onPressed,
      );
}

/// 设置页的统一次按钮样式（描边）。
class SettingsSecondaryButton extends StatelessWidget {
  const SettingsSecondaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final style = OutlinedButton.styleFrom(
      foregroundColor: AppColors.inkSoft,
      side: const BorderSide(color: AppColors.lineStrong),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    );
    final text = Text(busy ? '$label…' : label);
    if (icon == null) {
      return OutlinedButton(onPressed: busy ? null : onPressed, style: style, child: text);
    }
    return OutlinedButton.icon(
      onPressed: busy ? null : onPressed,
      style: style,
      icon: Icon(busy ? Icons.hourglass_top : icon, size: 15),
      label: text,
    );
  }
}
