import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:fasel_plus/services/local_account_store.dart';
import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/core/utils/top_notification.dart';
import 'package:fasel_plus/features/profile/widgets/renew_subscription_sheet.dart';
import 'package:fasel_plus/features/profile/widgets/subscription_status_card.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/services/subscription_status_service.dart';

/// Viewer account controls, separate from the invisible content transport.
/// Profile data is local-first; credential changes and subscription status use
/// their existing account services.
class AccountSettingsPage extends StatefulWidget {
  const AccountSettingsPage({super.key, this.subscriptionService});

  /// Injectable for tests; production uses the default server-backed reader.
  final SubscriptionStatusService? subscriptionService;

  @override
  State<AccountSettingsPage> createState() => _AccountSettingsPageState();
}

class _AccountSettingsPageState extends State<AccountSettingsPage> {
  LocalAccount? _account;
  bool _busy = false;

  late final SubscriptionStatusService _subscriptionService =
      widget.subscriptionService ?? SubscriptionStatusService();
  SubscriptionSnapshot? _subscription;
  bool _loadingSubscription = true;

  final _email = TextEditingController();
  final _oldPassword = TextEditingController();
  final _newPassword = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
    _loadSubscription();
  }

  Future<void> _loadSubscription() async {
    if (mounted) setState(() => _loadingSubscription = true);
    final snapshot = await _subscriptionService.load();
    if (!mounted) return;
    setState(() {
      _subscription = snapshot;
      _loadingSubscription = false;
    });
  }

  Future<void> _openRenewDialog() async {
    final user = await _subscriptionService.user();
    if (!mounted) return;
    if (user == null) {
      _toast('سجّل الدخول أولًا لتجديد الاشتراك.', false);
      return;
    }
    final renewed = await showRenewSubscriptionSheet(
      context,
      onSubmit: (code) => _subscriptionService.redeem(user, code),
    );
    if (!mounted || renewed != true) return;
    await _loadSubscription();
    if (!mounted) return;
    _toast('تم تجديد الاشتراك بنجاح.', true);
  }

  @override
  void dispose() {
    _subscriptionService.close();
    _email.dispose();
    _oldPassword.dispose();
    _newPassword.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final account = await LocalAccountStore.current();
    if (!mounted) return;
    setState(() {
      _account = account;
      _email.text = account?.email ?? '';
    });
  }

  Future<bool> _verify(String password) async {
    // Cloud accounts reauthenticate with Firebase; no password is cached locally.
    return LocalAccountStore.verifyPassword(password);
  }

  Future<void> _changeEmail() async {
    if (_busy) return;
    setState(() => _busy = true);
    final error = await LocalAccountStore.changeEmail(
      newEmail: _email.text,
      password: _oldPassword.text,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (error == null) {
      _oldPassword.clear();
      final account = await LocalAccountStore.current();
      if (mounted && account != null) {
        setState(() {
          _account = account;
          _email.text = account.email;
        });
      }
    }
    _toast(error ?? 'تم تغيير البريد الإلكتروني', error == null);
  }

  Future<void> _changePassword() async {
    if (_busy) return;
    if (_newPassword.text.length < 8) {
      _toast('كلمة المرور الجديدة يجب ألا تقل عن 8 أحرف', false);
      return;
    }
    setState(() => _busy = true);
    final error = await LocalAccountStore.changePassword(
      newPassword: _newPassword.text,
      currentPassword: _oldPassword.text,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (error == null) {
      _oldPassword.clear();
      _newPassword.clear();
    }
    _toast(error ?? 'تم تغيير كلمة المرور', error == null);
  }

  void _toast(String message, bool ok) {
    TopNotification.show(
      context,
      title: ok ? 'تم' : 'تنبيه',
      message: message,
      type: ok ? NotificationType.success : NotificationType.error,
    );
  }

  /// Confirms the destructive action before removing this viewer's account.
  Future<void> _deleteAccount() async {
    if (_busy) return;
    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: const Text(
          'حذف الحساب',
          style: TextStyle(fontFamily: 'ThmanyahSans'),
        ),
        content: const Text(
          'سيُحذف الحساب وبياناته (قائمتي، متابعة المشاهدة) نهائياً. '
          'لا يمكن التراجع.',
          style: TextStyle(fontFamily: 'ThmanyahSans'),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('إلغاء'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(context, true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    if (!await _verify(_oldPassword.text)) {
      if (!mounted) return;
      setState(() => _busy = false);
      _toast('أدخل كلمة المرور الحالية للتأكيد', false);
      return;
    }
    await LocalAccountStore.remove();
    if (!mounted) return;
    setState(() => _busy = false);
    if (!mounted) return;
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final account = _account;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.background,
          elevation: 0,
          centerTitle: true,
          title: const Text(
            'إعدادات الحساب',
            style: TextStyle(fontFamily: 'ThmanyahSans', fontSize: 18),
          ),
        ),
        body: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            MediaQuery.sizeOf(context).width < 600 ? 20 : 32,
            16,
            MediaQuery.sizeOf(context).width < 600 ? 20 : 32,
            40,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 960),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final overview = Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (account != null) _profileHeader(account),
                      const SizedBox(height: 24),
                      SubscriptionStatusCard(
                        snapshot: _subscription,
                        loading: _loadingSubscription,
                        onRenew: _openRenewDialog,
                      ),
                    ],
                  );
                  final controls = account == null
                      ? const Padding(
                          padding: EdgeInsets.all(24),
                          child: Text(
                            'لا يوجد حساب مسجّل الدخول',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: AppColors.textSecondary),
                          ),
                        )
                      : _accountControls();
                  if (constraints.maxWidth >= 760) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 2, child: overview),
                        const SizedBox(width: 32),
                        Expanded(flex: 3, child: controls),
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [overview, const SizedBox(height: 32), controls],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _accountControls() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _sectionTitle('تأكيد الهوية'),
      _label('أدخل كلمة المرور الحالية لتأكيد أي تغيير في بيانات الحساب'),
      const SizedBox(height: 4),
      _field(
        controller: _oldPassword,
        label: 'كلمة المرور الحالية',
        icon: CupertinoIcons.lock,
        obscure: true,
      ),
      const SizedBox(height: 32),
      _formSection(
        icon: CupertinoIcons.mail,
        title: 'البريد الإلكتروني',
        description: 'عنوان البريد المستخدم لتسجيل الدخول إلى حسابك',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _field(
              controller: _email,
              label: 'البريد الإلكتروني الجديد',
              icon: CupertinoIcons.mail,
              keyboardType: TextInputType.emailAddress,
            ),
            const SizedBox(height: 16),
            _primary('حفظ البريد الإلكتروني', _changeEmail),
          ],
        ),
      ),
      const SizedBox(height: 24),
      _formSection(
        icon: CupertinoIcons.lock_shield,
        title: 'كلمة المرور',
        description: 'استخدم كلمة مرور لا تقل عن 8 أحرف',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _field(
              controller: _newPassword,
              label: 'كلمة المرور الجديدة',
              icon: CupertinoIcons.lock_rotation,
              obscure: true,
            ),
            const SizedBox(height: 16),
            _primary('حفظ كلمة المرور', _changePassword),
          ],
        ),
      ),
      const SizedBox(height: 32),
      const Divider(color: AppColors.border, height: 1),
      const SizedBox(height: 24),
      _sectionTitle('حذف الحساب'),
      _label(
        'يؤدي حذف الحساب إلى إزالة بياناته. يتطلب هذا الإجراء كلمة المرور الحالية.',
      ),
      const SizedBox(height: 8),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          onPressed: _busy ? null : _deleteAccount,
          style: TextButton.styleFrom(
            foregroundColor: const Color(0xFFFF8A8A),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          ),
          icon: const Icon(CupertinoIcons.trash, size: 18),
          label: const Text(
            'حذف الحساب',
            style: TextStyle(fontWeight: FontWeight.w500),
          ),
        ),
      ),
    ],
  );

  Widget _formSection({
    required IconData icon,
    required String title,
    required String description,
    required Widget child,
  }) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      border: Border.all(color: AppColors.border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(icon, size: 18, color: AppColors.textSecondary),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _label(description),
        const SizedBox(height: 12),
        child,
      ],
    ),
  );

  Widget _field({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    bool obscure = false,
    TextInputType? keyboardType,
  }) => TextField(
    controller: controller,
    obscureText: obscure,
    enabled: !_busy,
    keyboardType: keyboardType,
    textDirection: TextDirection.ltr,
    style: const TextStyle(color: AppColors.textPrimary, fontSize: 14),
    decoration: InputDecoration(
      labelText: label,
      labelStyle: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
      prefixIcon: Icon(icon, size: 18, color: AppColors.textSecondary),
      filled: true,
      fillColor: AppColors.background,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        borderSide: const BorderSide(color: AppColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        borderSide: const BorderSide(color: AppColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        borderSide: const BorderSide(color: AppColors.primary),
      ),
    ),
  );

  /// Identity is the page's visual anchor, separate from credential controls.
  Widget _profileHeader(LocalAccount account) {
    final avatar = account.avatarUrl;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Row(
        children: [
          CircleAvatar(
            radius: 36,
            backgroundColor: AppColors.surfaceElevated,
            backgroundImage: avatar.isNotEmpty
                ? CachedNetworkImageProvider(avatar)
                : null,
            child: avatar.isEmpty
                ? const Icon(
                    CupertinoIcons.person_fill,
                    color: AppColors.primary,
                  )
                : null,
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  account.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  account.email,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 12, top: 4),
    child: Text(
      text,
      style: const TextStyle(
        color: AppColors.textPrimary,
        fontSize: 15,
        fontWeight: FontWeight.w500,
        fontFamily: 'ThmanyahSans',
      ),
    ),
  );

  Widget _label(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text,
      style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
    ),
  );

  Widget _primary(String text, VoidCallback onTap) => SizedBox(
    height: 48,
    child: ElevatedButton(
      onPressed: _busy ? null : onTap,
      style: ElevatedButton.styleFrom(
        backgroundColor: AppColors.textPrimary,
        foregroundColor: AppColors.background,
        disabledBackgroundColor: AppColors.surfaceElevated,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
      ),
      child: Text(
        text,
        style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
      ),
    ),
  );
}
