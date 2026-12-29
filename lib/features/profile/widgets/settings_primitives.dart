import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// Compact, reusable visual language for account and playback preferences.
/// It deliberately uses the app's existing graphite palette and Arabic font.
class SettingsPageIntro extends StatelessWidget {
  const SettingsPageIntro({
    super.key,
    required this.title,
    required this.description,
    this.icon,
    this.padding = const EdgeInsetsDirectional.fromSTEB(20, 18, 20, 18),
  });

  final String title;
  final String description;
  final IconData? icon;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Padding(
    padding: padding,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (icon != null) ...[
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: AppColors.surfaceElevated,
              borderRadius: BorderRadius.circular(AppRadius.sm),
              border: Border.all(color: AppColors.border),
            ),
            child: Icon(icon, size: 19, color: AppColors.primaryMuted),
          ),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontFamily: 'ThmanyahSans',
                  fontSize: 22,
                  height: 1.2,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                description,
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontFamily: 'ThmanyahSans',
                  fontSize: 12.5,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class SettingsSectionHeading extends StatelessWidget {
  const SettingsSectionHeading({
    super.key,
    required this.title,
    this.description,
    this.trailing,
    this.padding = const EdgeInsetsDirectional.fromSTEB(20, 18, 20, 8),
  });

  final String title;
  final String? description;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Padding(
    padding: padding,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontFamily: 'ThmanyahSans',
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (description != null) ...[
                const SizedBox(height: 2),
                Text(
                  description!,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontFamily: 'ThmanyahSans',
                    fontSize: 11.5,
                    height: 1.35,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (trailing != null) ...[const SizedBox(width: 12), trailing!],
      ],
    ),
  );
}

class SettingsPanel extends StatelessWidget {
  const SettingsPanel({super.key, required this.children, this.padding});

  final List<Widget> children;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 2),
    child: Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      clipBehavior: Clip.antiAlias,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: AppColors.border.withValues(alpha: 0.82)),
        ),
        child: Padding(
          padding: padding ?? EdgeInsets.zero,
          child: Column(mainAxisSize: MainAxisSize.min, children: children),
        ),
      ),
    ),
  );
}

class SettingsNavigationRow extends StatelessWidget {
  const SettingsNavigationRow({
    super.key,
    required this.icon,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.showDivider = true,
    this.destructive = false,
    this.trailing,
    this.iconColor,
    this.textColor,
    this.keyHint,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final bool showDivider;
  final bool destructive;
  final Widget? trailing;
  final Color? iconColor;
  final Color? textColor;
  final String? keyHint;

  @override
  Widget build(BuildContext context) {
    final available = onTap != null;
    final foreground =
        textColor ??
        (destructive
            ? AppColors.accent
            : available
            ? AppColors.textPrimary
            : AppColors.textSecondary);
    final tile = ListTile(
      key: keyHint == null ? null : ValueKey<String>(keyHint!),
      enabled: available,
      minVerticalPadding: 7,
      contentPadding: const EdgeInsetsDirectional.fromSTEB(14, 3, 14, 3),
      leading: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: destructive
              ? AppColors.accent.withValues(alpha: 0.10)
              : AppColors.surfaceElevated,
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        alignment: Alignment.center,
        child: Icon(
          icon,
          size: 18,
          color:
              iconColor ??
              (destructive
                  ? AppColors.accent
                  : available
                  ? AppColors.primaryMuted
                  : AppColors.textSecondary),
        ),
      ),
      title: Text(
        title,
        style: TextStyle(
          color: foreground,
          fontFamily: 'ThmanyahSans',
          fontSize: 14,
          height: 1.25,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle!,
              style: TextStyle(
                color: AppColors.textSecondary,
                fontFamily: 'ThmanyahSans',
                fontSize: 11.5,
                height: 1.35,
              ),
            ),
      trailing:
          trailing ??
          Icon(
            available ? CupertinoIcons.chevron_left : CupertinoIcons.lock_fill,
            size: available ? 15 : 12,
            color: AppColors.textSecondary,
          ),
      onTap: onTap,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        tile,
        if (showDivider)
          const Padding(
            padding: EdgeInsetsDirectional.only(start: 66, end: 14),
            child: Divider(height: 1, thickness: 1, color: AppColors.border),
          ),
      ],
    );
  }
}

class SettingsStatePill extends StatelessWidget {
  const SettingsStatePill({super.key, required this.label, this.icon});

  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsetsDirectional.fromSTEB(9, 5, 9, 5),
    decoration: BoxDecoration(
      color: AppColors.surfaceElevated,
      borderRadius: BorderRadius.circular(AppRadius.circular),
      border: Border.all(color: AppColors.border),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 12, color: AppColors.textSecondary),
          const SizedBox(width: 5),
        ],
        Text(
          label,
          style: const TextStyle(
            color: AppColors.textSecondary,
            fontFamily: 'ThmanyahSans',
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );
}
