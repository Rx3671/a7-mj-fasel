import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/core/utils/top_notification.dart';
import 'package:fasel_plus/features/profile/widgets/settings_primitives.dart';
import 'package:fasel_plus/services/admin_sync_mode.dart';
import 'package:fasel_plus/services/cloud_account.dart';
import 'package:fasel_plus/services/local_account_store.dart';
import 'package:fasel_plus/services/local_backup_service.dart';
import 'package:fasel_plus/services/resume_store.dart';
import 'package:fasel_plus/services/subscription_access.dart';

enum _PlaybackClearKind { history, continueWatching, both }

enum _PlaybackClearLocation { local, cloud }

/// Dedicated screen for the protected backup: it no longer lives as two buttons
/// inside Settings.
class LocalBackupPage extends StatefulWidget {
  const LocalBackupPage({super.key});

  @override
  State<LocalBackupPage> createState() => _LocalBackupPageState();
}

class _LocalBackupPageState extends State<LocalBackupPage> {
  bool _busy = false;
  bool _accountAvailable = false;
  bool _serverUp = false;
  bool _checkingServer = true;
  bool _syncAllowed = true;
  bool _hasChanges = true;
  bool _checkingChanges = true;
  DateTime? _lastSuccessfulSync;

  @override
  void initState() {
    super.initState();
    AdminSyncMode.instance.accountSync.addListener(_onSyncPermissionChanged);
    AdminSyncMode.instance.enabled.addListener(_onSyncPermissionChanged);
    _loadAccountAvailability();
  }

  Future<void> _loadAccountAvailability() async {
    final signedIn = await LocalAccountStore.isSignedIn();
    final account = signedIn ? await LocalAccountStore.current() : null;
    if (!mounted) return;
    final available = account?.activated == true;
    setState(() => _accountAvailable = available);
    if (available) {
      _probeServer();
      _loadLastSuccessfulSync();
    }
  }

  Future<void> _loadLastSuccessfulSync() async {
    final value = await CloudAccount.instance.lastSuccessfulSyncAt();
    if (mounted) setState(() => _lastSuccessfulSync = value);
  }

  void _onSyncPermissionChanged() {
    if (!mounted) return;
    setState(() => _syncAllowed = _syncCurrentlyAllowed);
  }

  /// Manual sync needs both operator switches: the account-sync permission and
  /// the app not being in local-only mode (which stops every Firebase write).
  bool get _syncCurrentlyAllowed =>
      AdminSyncMode.instance.accountSync.value &&
      !AdminSyncMode.instance.enabled.value;

  /// The cloud-sync action is only allowed while the subscription service (the
  /// authority for accounts) answers; otherwise it stays disabled instead of
  /// failing halfway through a merge.
  Future<void> _probeServer() async {
    var up = false;
    try {
      final endpoint = Uri.tryParse(SubscriptionAccess.endpoint);
      if (endpoint != null && endpoint.host.isNotEmpty) {
        final settings = endpoint.replace(
          path: endpoint.path.replaceFirst(
            RegExp(r'/subscription$'),
            '/settings',
          ),
        );
        final response = await http
            .get(settings, headers: const {'Accept': 'application/json'})
            .timeout(const Duration(seconds: 6));
        up = response.statusCode == 200 && jsonDecode(response.body) is Map;
      }
    } catch (_) {
      up = false;
    }
    // The admin command decides whether the manual sync action is offered at
    // all; the same response above is re-read through the shared service so the
    // switch stays in one place.
    await AdminSyncMode.instance.refresh(force: true);
    final changes = up
        ? await CloudAccount.instance.hasUnsyncedLocalChanges()
        : false;
    if (!mounted) return;
    setState(() {
      _serverUp = up;
      _checkingServer = false;
      _syncAllowed = _syncCurrentlyAllowed;
      _hasChanges = changes;
      _checkingChanges = false;
    });
  }

  @override
  void dispose() {
    AdminSyncMode.instance.accountSync.removeListener(_onSyncPermissionChanged);
    AdminSyncMode.instance.enabled.removeListener(_onSyncPermissionChanged);
    super.dispose();
  }

  Future<void> _syncCloud() async {
    if (_busy || !_serverUp || !_accountAvailable) return;
    if (!_syncCurrentlyAllowed) {
      _notify(
        AdminSyncMode.instance.enabled.value
            ? 'المزامنة متوقفة لأن التطبيق يعمل بوضع الحفظ المحلي.'
            : 'المزامنة متوقفة من لوحة المطور.',
        NotificationType.warning,
      );
      return;
    }
    // One press per change set: without new local data the same document would
    // be uploaded again for nothing.
    if (!await CloudAccount.instance.hasUnsyncedLocalChanges()) {
      if (!mounted) return;
      setState(() => _hasChanges = false);
      _notify('ما عندك تغييرات جديدة للمزامنة.', NotificationType.success);
      return;
    }
    setState(() => _busy = true);
    try {
      await CloudAccount.instance.reconcileLocalToCloud();
      // `syncNow` swallows a failed write (it retries in the background), so the
      // result is read from the fingerprint instead of assumed.
      final pending = await CloudAccount.instance.hasUnsyncedLocalChanges();
      await _loadLastSuccessfulSync();
      if (!mounted) return;
      setState(() => _hasChanges = pending);
      _notify(
        pending
            ? 'ما اكتملت المزامنة. بنحاول مرة ثانية تلقائيًا.'
            : 'تمت مزامنة تغييراتك مع حسابك.',
        pending ? NotificationType.warning : NotificationType.success,
      );
    } catch (_) {
      if (!mounted) return;
      _notify(
        'ما قدرنا نزامن بياناتك. جرّب مرة ثانية لاحقًا.',
        NotificationType.error,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _run(Future<Object?> Function() task, String success) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await task();
      if (!mounted) return;
      if (result == null || result == false) {
        _notify('ما تمت العملية. جرّب مرة ثانية.', NotificationType.error);
        return;
      }
      _notify(success, NotificationType.success);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _notify(String message, NotificationType type) {
    TopNotification.show(
      context,
      title: 'النسخة الاحتياطية',
      message: message,
      type: type,
    );
  }

  Future<String?> _exportAndShare() async {
    final path = await LocalBackupService.instance.exportToFile();
    if (path == null || !mounted) return null;
    await LocalBackupService.instance.shareFile(path);
    return path;
  }

  Future<void> _pickAndRestore() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.any,
      allowMultiple: false,
    );
    final path = picked?.files.single.path;
    if (path == null || !mounted) return;
    final restored = await LocalBackupService.instance.importFromFile(path);
    if (!mounted) return;
    _notify(
      restored
          ? 'تمت استعادة بياناتك من الملف.'
          : 'الملف غير صالح أو ما يخص هذا الحساب.',
      restored ? NotificationType.success : NotificationType.error,
    );
  }

  Future<_PlaybackClearKind?> _pickClearKind() =>
      showDialog<_PlaybackClearKind>(
        context: context,
        builder: (dialogContext) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('مسح السجلات'),
            content: const Text('اختر السجلات اللي تبي تمسحها.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('إلغاء'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(
                  dialogContext,
                  _PlaybackClearKind.continueWatching,
                ),
                child: const Text('متابعة المشاهدة'),
              ),
              TextButton(
                onPressed: () =>
                    Navigator.pop(dialogContext, _PlaybackClearKind.history),
                child: const Text('سجل المشاهدة'),
              ),
              FilledButton(
                onPressed: () =>
                    Navigator.pop(dialogContext, _PlaybackClearKind.both),
                child: const Text('السجلان معًا'),
              ),
            ],
          ),
        ),
      );

  Future<_PlaybackClearLocation?> _pickClearLocation() {
    final cloudAvailable =
        _accountAvailable &&
        CloudAccount.instance.enabled &&
        CloudAccount.instance.auth.currentUser != null;
    return showDialog<_PlaybackClearLocation>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('مكان الحذف'),
          content: Text(
            cloudAvailable
                ? 'تحذف السجلات من الجهاز ولا من السحابة؟'
                : 'خدمة السحابة غير مفعّلة. تقدر تحذف السجلات من الجهاز فقط.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('إلغاء'),
            ),
            TextButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, _PlaybackClearLocation.local),
              child: const Text('من الجهاز'),
            ),
            if (cloudAvailable)
              FilledButton(
                onPressed: () =>
                    Navigator.pop(dialogContext, _PlaybackClearLocation.cloud),
                child: const Text('من السحابة'),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _clearPlaybackRecords() async {
    if (_busy || !_accountAvailable) return;
    final kind = await _pickClearKind();
    if (!mounted || kind == null) return;
    final location = await _pickClearLocation();
    if (!mounted || location == null) return;

    setState(() => _busy = true);
    try {
      final resume =
          kind == _PlaybackClearKind.continueWatching ||
          kind == _PlaybackClearKind.both;
      final finished =
          kind == _PlaybackClearKind.history || kind == _PlaybackClearKind.both;
      if (location == _PlaybackClearLocation.local) {
        if (resume) await ResumeStore.clear();
        if (finished) await ResumeStore.clearFinished();
      } else {
        await CloudAccount.instance.clearPlayback(
          resume: resume,
          finished: finished,
        );
      }
      if (!mounted) return;
      _notify(
        location == _PlaybackClearLocation.cloud
            ? 'انحذفت السجلات من السحابة.'
            : 'انحذفت السجلات من الجهاز.',
        NotificationType.success,
      );
    } catch (error) {
      if (!mounted) return;
      _notify(
        location == _PlaybackClearLocation.cloud
            ? 'ما قدرنا نحذف السجلات من السحابة.'
            : 'ما قدرنا نحذف السجلات من الجهاز.',
        NotificationType.error,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        elevation: 0,
        centerTitle: true,
        title: const Text(
          'النسخة الاحتياطية',
          style: TextStyle(fontFamily: 'ThmanyahSans', fontSize: 18),
        ),
      ),
      body: Directionality(
        textDirection: TextDirection.rtl,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            SettingsPageIntro(
              title: 'نسختك الاحتياطية',
              description: _accountAvailable
                  ? 'احفظ نسخة مشفّرة واستعدها على الجهاز نفسه. وتقدر تزامن بيانات حسابك إذا كانت الخدمة متاحة.'
                  : 'سجّل الدخول عشان تستخدم النسخة الاحتياطية.',
              icon: CupertinoIcons.archivebox,
              padding: const EdgeInsets.only(bottom: 16),
            ),
            const SettingsSectionHeading(
              padding: EdgeInsets.only(bottom: 10),
              title: 'إدارة النسخ والبيانات',
            ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Center(child: CircularProgressIndicator()),
              ),
            _actionTile(
              icon: CupertinoIcons.archivebox,
              title: 'إنشاء نسخة احتياطية',
              subtitle: _accountAvailable
                  ? 'صدّر ملفًا مشفّرًا وشاركه أو احتفظ به لاستعادته على هذا الجهاز.'
                  : 'سجّل الدخول عشان تستخدم النسخة الاحتياطية',
              onTap: (_busy || !_accountAvailable)
                  ? null
                  : () => _run(
                      _exportAndShare,
                      'تم تجهيز ملف النسخة الاحتياطية.',
                    ),
            ),
            _actionTile(
              icon: CupertinoIcons.folder,
              title: 'استعادة من ملف',
              subtitle: _accountAvailable
                  ? 'اختر ملف النسخة الاحتياطية لاستعادة بياناتك.'
                  : 'سجّل الدخول عشان تستخدم النسخة الاحتياطية',
              onTap: (_busy || !_accountAvailable) ? null : _pickAndRestore,
            ),
            _actionTile(
              icon: CupertinoIcons.trash,
              title: 'مسح السجلات',
              subtitle: 'حدّد السجلات اللي تبي تمسحها، ثم اختر مكانها.',
              onTap: (_busy || !_accountAvailable)
                  ? null
                  : _clearPlaybackRecords,
            ),
            if (_accountAvailable) ...[
              _actionTile(
                icon: CupertinoIcons.cloud,
                title: _checkingServer
                    ? 'نتأكد من اتصال الخدمة…'
                    : 'مزامنة بياناتك',
                subtitle: _checkingServer
                    ? 'نتأكد من اتصال الخدمة…'
                    : !_serverUp
                    ? 'ما قدرنا نوصل لخدمة الحساب الآن.'
                    : !_syncAllowed
                    ? (AdminSyncMode.instance.enabled.value
                          ? 'المزامنة متوقفة لأن التطبيق على وضع الحفظ المحلي.'
                          : 'المزامنة متوقفة من لوحة المطور.')
                    : _checkingChanges
                    ? 'نتأكد من التغييرات…'
                    : !_hasChanges
                    ? 'ما عندك تغييرات جديدة للمزامنة.'
                    : 'يرسل التغييرات الجديدة ويحافظ على أحدث نسخة من بياناتك.',
                onTap:
                    (_busy ||
                        !_serverUp ||
                        !_syncAllowed ||
                        _checkingChanges ||
                        !_hasChanges)
                    ? null
                    : _syncCloud,
              ),
              const SizedBox(height: 8),
              _lastSyncSummary(),
            ],
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Widget _lastSyncSummary() {
    final time = _lastSuccessfulSync?.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    final label = time == null
        ? 'ما تمت مزامنة بيانات هذا الحساب بنجاح للحين.'
        : '${time.year}/${two(time.month)}/${two(time.day)} '
              '${two(time.hour)}:${two(time.minute)}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'آخر مزامنة ناجحة',
          style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
        ),
        const SizedBox(height: 4),
        Text(
          label,
          key: const ValueKey('last-successful-sync'),
          textDirection: time == null ? TextDirection.rtl : TextDirection.ltr,
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
        ),
      ],
    );
  }

  Widget _actionTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback? onTap,
  }) {
    final enabled = onTap != null;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.border),
      ),
      child: ListTile(
        onTap: onTap,
        leading: Icon(
          icon,
          color: enabled ? AppColors.primary : AppColors.textMuted,
          size: 22,
        ),
        title: Text(
          title,
          style: TextStyle(
            color: enabled ? AppColors.textPrimary : AppColors.textMuted,
            fontSize: 14,
            fontWeight: FontWeight.w600,
            fontFamily: 'ThmanyahSans',
          ),
        ),
        subtitle: Text(
          subtitle,
          style: TextStyle(
            color: enabled
                ? AppColors.textMuted
                : AppColors.textMuted.withValues(alpha: 0.55),
            fontSize: 11.5,
            fontFamily: 'ThmanyahSans',
          ),
        ),
        trailing: const Icon(
          CupertinoIcons.chevron_forward,
          color: Colors.white24,
          size: 16,
        ),
      ),
    );
  }
}
