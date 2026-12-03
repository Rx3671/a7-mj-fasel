import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:fasel_plus/services/local_account_store.dart';
import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/core/utils/top_notification.dart';
import 'package:fasel_plus/core/widgets/tv_text_field.dart';
import 'package:fasel_plus/features/profile/widgets/renew_subscription_dialog.dart';
import 'package:fasel_plus/features/profile/widgets/subscription_status_card.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/services/subscription_status_service.dart';

/// Account settings, entirely local.
///
/// Nothing here talks to faselplus.ac: the e-mail, the profile name, the avatar
/// and the password all live on the device. The transport account is invisible
/// and is never shown. The subscription card reports the server-enforced
/// subscription and is the only network-backed part of this screen.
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
    final renewed = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (_) => RenewSubscriptionDialog(
        onSubmit: (code) => _subscriptionService.redeem(user, code),
      ),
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
    // Local-only check: the cloud is not asked just to confirm a local action.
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

  /// Deletes the account so a different one can be created.
  ///
  /// Registration is limited to one account per device, so without this a user
  /// who signed out could never create another. Requires the password, since it
  /// destroys the profile and the local lists.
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
          'سيُحذف الحساب وبياناته السحابية (قائمتي، متابعة المشاهدة) نهائياً. '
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
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 36),
          children: [
            if (account != null) ...[
              _profileHeader(account),
              const SizedBox(height: 18),
            ],
            _sectionTitle('حالة الاشتراك'),
            SubscriptionStatusCard(
              snapshot: _subscription,
              loading: _loadingSubscription,
              onRenew: _openRenewDialog,
            ),
            const SizedBox(height: 26),
            if (account == null)
              const Padding(
                padding: EdgeInsets.only(top: 24),
                child: Text(
                  'لا يوجد حساب',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white54),
                ),
              )
            else ...[
              _sectionTitle('بيانات الحساب'),
              _label('البريد الإلكتروني'),
              TVTextField(
                controller: _email,
                placeholder: 'البريد الإلكتروني',
                icon: CupertinoIcons.mail,
                keyboardType: TextInputType.emailAddress,
              ),
              const SizedBox(height: 12),
              _label(
                'كلمة المرور الحالية — مطلوبة لتغيير البريد أو كلمة المرور '
                'أو حذف الحساب',
              ),
              TVTextField(
                controller: _oldPassword,
                placeholder: 'كلمة المرور الحالية',
                icon: CupertinoIcons.lock,
                obscureText: true,
              ),
              const SizedBox(height: 20),
              _primary('تغيير البريد الإلكتروني', _changeEmail),
              const SizedBox(height: 32),
              _sectionTitle('الأمان'),
              _label('تغيير كلمة المرور'),
              TVTextField(
                controller: _newPassword,
                placeholder: 'كلمة المرور الجديدة (8+)',
                icon: CupertinoIcons.lock_rotation,
                obscureText: true,
              ),
              const SizedBox(height: 20),
              _primary('تغيير كلمة المرور', _changePassword),
              const SizedBox(height: 36),
              _sectionTitle('إدارة الحساب'),
              _label(
                'حذف الحساب يسمح بإنشاء حساب آخر على هذا الجهاز. '
                'يتطلب كلمة المرور الحالية.',
              ),
              SizedBox(
                height: 50,
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : _deleteAccount,
                  icon: const Icon(
                    CupertinoIcons.trash,
                    size: 17,
                    color: Color(0xFFFF6B6B),
                  ),
                  label: const Text(
                    'حذف الحساب',
                    style: TextStyle(
                      color: Color(0xFFFF6B6B),
                      fontWeight: FontWeight.w600,
                      fontSize: 15,
                      fontFamily: 'ThmanyahSans',
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0x55FF6B6B)),
                    shape: const StadiumBorder(),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Compact identity header: the page starts with who the account is before
  /// any editable field or subscription status.
  Widget _profileHeader(LocalAccount account) {
    final avatar = account.avatarUrl;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 28,
            backgroundColor: AppColors.surfaceElevated,
            backgroundImage:
                avatar.isNotEmpty ? CachedNetworkImageProvider(avatar) : null,
            child: avatar.isEmpty
                ? const Icon(
                    CupertinoIcons.person_fill,
                    color: AppColors.primary,
                  )
                : null,
          ),
          const SizedBox(width: 14),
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
                    fontWeight: FontWeight.w700,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  account.email,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(
                    color: AppColors.textMuted,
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
    padding: const EdgeInsets.only(bottom: 10, top: 4),
    child: Text(
      text,
      style: const TextStyle(
        color: AppColors.textPrimary,
        fontSize: 15,
        fontWeight: FontWeight.w700,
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
    height: 50,
    child: ElevatedButton(
      onPressed: _busy ? null : onTap,
      style: ElevatedButton.styleFrom(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.black,
        disabledBackgroundColor: AppColors.surface,
        shape: const StadiumBorder(),
      ),
      child: Text(
        text,
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
      ),
    ),
  );
}


