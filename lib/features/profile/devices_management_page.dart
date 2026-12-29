import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/core/utils/top_notification.dart';
import 'package:fasel_plus/features/profile/widgets/settings_primitives.dart';
import 'package:fasel_plus/services/subscription_access.dart';
import 'package:fasel_plus/services/subscription_status_service.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// Focused management screen for registered devices and stream authorization.
class DevicesManagementPage extends StatefulWidget {
  const DevicesManagementPage({super.key, this.subscriptionService});

  final SubscriptionStatusService? subscriptionService;

  @override
  State<DevicesManagementPage> createState() => _DevicesManagementPageState();
}

class _DevicesManagementPageState extends State<DevicesManagementPage> {
  late final SubscriptionStatusService _service =
      widget.subscriptionService ?? SubscriptionStatusService();
  DeviceListResult? _result;
  bool _loading = true;
  String? _busyDeviceId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    final result = await _service.devices();
    if (!mounted) return;
    setState(() {
      _result = result;
      _loading = false;
    });
  }

  Future<void> _select(String id) async {
    if (_busyDeviceId != null) return;
    setState(() => _busyDeviceId = id);
    final ok = await _service.selectStreamingDevice(id);
    if (!mounted) return;
    setState(() => _busyDeviceId = null);
    if (!ok) {
      _notify(
        'ما قدرنا نغيّر جهاز البث. أوقف البث الحالي وجرّب مرة ثانية.',
        false,
      );
      return;
    }
    await _load();
    if (mounted) _notify('تم تغيير الجهاز المسموح له بالبث.', true);
  }

  Future<void> _remove(SubscriptionDevice device) async {
    if (_busyDeviceId != null) return;
    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (dialogContext) => CupertinoAlertDialog(
        title: const Text('إزالة الجهاز'),
        content: Text(
          'متأكد إنك تبي تزيل «${device.name}» من الأجهزة المسجلة؟',
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('إلغاء'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('إزالة'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busyDeviceId = device.id);
    final ok = await _service.removeDevice(device.id);
    if (!mounted) return;
    setState(() => _busyDeviceId = null);
    if (!ok) {
      _notify(
        'ما قدرنا نزيل الجهاز. إذا كان البث شغال عليه، أوقفه وجرّب مرة ثانية.',
        false,
      );
      return;
    }
    await _load();
  }

  void _notify(String message, bool success) {
    TopNotification.show(
      context,
      title: success ? 'تم' : 'تنبيه',
      message: message,
      type: success ? NotificationType.success : NotificationType.error,
    );
  }

  @override
  void dispose() {
    _service.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        centerTitle: true,
        title: const Text(
          'الأجهزة',
          style: TextStyle(fontFamily: 'ThmanyahSans', fontSize: 18),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 36),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SettingsPageIntro(
                    title: 'أجهزتك',
                    description:
                        'تقدر تسجّل دخولك على 3 أجهزة، لكن البث يشتغل على جهاز واحد كل مرة.',
                    icon: CupertinoIcons.device_phone_portrait,
                    padding: EdgeInsets.only(bottom: 18),
                  ),
                  if (_loading)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 34),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (_result == null || !_result!.ok)
                    _DeviceLoadFailure(onRetry: _load)
                  else if (_result!.devices.isEmpty)
                    const _EmptyDevices()
                  else ...[
                    SettingsSectionHeading(
                      padding: const EdgeInsets.only(bottom: 12),
                      title: 'الأجهزة المسجلة',
                      trailing: SettingsStatePill(
                        label: '${_result!.devices.length} من 3',
                      ),
                    ),
                    RadioGroup<String>(
                      groupValue: _result!.devices
                          .where((device) => device.isStreamingDevice)
                          .firstOrNull
                          ?.id,
                      onChanged: (id) {
                        if (id != null && _busyDeviceId == null) _select(id);
                      },
                      child: Column(
                        children: [
                          for (final device in _result!.devices)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: _DeviceTile(
                                device: device,
                                currentDeviceId: _result!.currentDeviceId,
                                busy: _busyDeviceId == device.id,
                                actionsEnabled: _busyDeviceId == null,
                                onSelect: () => _select(device.id),
                                onRemove: () => _remove(device),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _DeviceTile extends StatelessWidget {
  const _DeviceTile({
    required this.device,
    required this.currentDeviceId,
    required this.busy,
    required this.actionsEnabled,
    required this.onSelect,
    required this.onRemove,
  });

  final SubscriptionDevice device;
  final String? currentDeviceId;
  final bool busy;
  final bool actionsEnabled;
  final VoidCallback onSelect;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final isCurrent = device.id == currentDeviceId;
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: actionsEnabled ? onSelect : null,
        child: Container(
          padding: const EdgeInsetsDirectional.fromSTEB(14, 10, 16, 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(
              color: device.isStreamingDevice
                  ? AppColors.primary.withValues(alpha: 0.65)
                  : AppColors.border,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: AppColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Icon(
                  _platformIcon(device.platform),
                  color: device.isStreamingDevice
                      ? AppColors.primary
                      : AppColors.textSecondary,
                  size: 20,
                ),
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
                            device.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppColors.textPrimary,
                              fontFamily: 'ThmanyahSans',
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (isCurrent) ...[
                          const SizedBox(width: 7),
                          const _DeviceBadge(label: 'هذا الجهاز'),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      device.isStreamingDevice
                          ? '${device.platform} · مسموح بالبث'
                          : device.platform,
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 11,
                      ),
                    ),
                    if (busy) ...[
                      const SizedBox(height: 8),
                      const LinearProgressIndicator(minHeight: 2),
                    ],
                  ],
                ),
              ),
              IconButton(
                tooltip: 'إزالة ${device.name}',
                onPressed: actionsEnabled ? onRemove : null,
                icon: const Icon(CupertinoIcons.trash, size: 17),
                color: AppColors.textSecondary,
                constraints: const BoxConstraints.tightFor(
                  width: 36,
                  height: 40,
                ),
                padding: EdgeInsets.zero,
              ),
              Radio<String>(
                key: ValueKey('device-radio-${device.id}'),
                value: device.id,
              ),
            ],
          ),
        ),
      ),
    );
  }

  IconData _platformIcon(String platform) => switch (platform.toLowerCase()) {
    'ios' || 'iphone' || 'ipad' => CupertinoIcons.device_phone_portrait,
    'android' => CupertinoIcons.device_phone_portrait,
    'windows' || 'macos' || 'linux' => CupertinoIcons.desktopcomputer,
    'web' => CupertinoIcons.globe,
    _ => CupertinoIcons.device_desktop,
  };
}

class _DeviceBadge extends StatelessWidget {
  const _DeviceBadge({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
    decoration: BoxDecoration(
      color: AppColors.surfaceElevated,
      borderRadius: BorderRadius.circular(AppRadius.circular),
    ),
    child: Text(
      label,
      style: const TextStyle(
        color: AppColors.textSecondary,
        fontSize: 10,
        fontFamily: 'ThmanyahSans',
      ),
    ),
  );
}

class _DeviceLoadFailure extends StatelessWidget {
  const _DeviceLoadFailure({required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(22),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadius.md),
      border: Border.all(color: AppColors.border),
    ),
    child: Column(
      children: [
        const Icon(
          CupertinoIcons.wifi_exclamationmark,
          color: AppColors.textSecondary,
        ),
        const SizedBox(height: 10),
        const Text(
          'ما قدرنا نحمّل أجهزتك.',
          style: TextStyle(
            color: AppColors.textPrimary,
            fontFamily: 'ThmanyahSans',
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'تأكد من اتصال الإنترنت وجرّب مرة ثانية.',
          style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: onRetry,
          icon: const Icon(CupertinoIcons.refresh, size: 15),
          label: const Text('حاول مرة ثانية'),
        ),
      ],
    ),
  );
}

class _EmptyDevices extends StatelessWidget {
  const _EmptyDevices();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.symmetric(vertical: 28),
    child: Column(
      children: [
        Icon(
          CupertinoIcons.device_phone_portrait,
          color: AppColors.textMuted,
          size: 28,
        ),
        SizedBox(height: 10),
        Text(
          'ما فيه أجهزة مسجّلة بحسابك للحين.',
          style: TextStyle(
            color: AppColors.textSecondary,
            fontFamily: 'ThmanyahSans',
          ),
        ),
      ],
    ),
  );
}
