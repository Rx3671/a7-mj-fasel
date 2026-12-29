import 'package:cached_network_image/cached_network_image.dart';
import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/core/utils/top_notification.dart';
import 'package:fasel_plus/features/profile/login_page.dart';
import 'package:fasel_plus/features/profile/widgets/settings_primitives.dart';
import 'package:fasel_plus/services/local_account_store.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// Credentials and identity controls, separated from cloud/device management.
class AccountInformationPage extends StatefulWidget {
  const AccountInformationPage({super.key});

  @override
  State<AccountInformationPage> createState() => _AccountInformationPageState();
}

class _AccountInformationPageState extends State<AccountInformationPage> {
  LocalAccount? _account;
  bool _loading = true;
  bool _busy = false;

  final _email = TextEditingController();
  final _oldPassword = TextEditingController();
  final _newPassword = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final account = await LocalAccountStore.current();
    if (!mounted) return;
    setState(() {
      _account = account;
      _email.text = account?.email ?? '';
      _loading = false;
    });
  }

  Future<bool> _verify(String password) =>
      LocalAccountStore.verifyPassword(password);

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
      await _load();
    }
    if (mounted) _notify(error ?? 'تم تغيير بريدك الإلكتروني.', error == null);
  }

  Future<void> _changePassword() async {
    if (_busy) return;
    if (_newPassword.text.length < 8) {
      _notify('خلّ كلمة المرور الجديدة 8 أحرف أو أكثر.', false);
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
    _notify(error ?? 'تم تغيير كلمة مرورك.', error == null);
  }

  Future<void> _deleteAccount() async {
    if (_busy) return;
    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (dialogContext) => CupertinoAlertDialog(
        title: const Text('حذف الحساب'),
        content: const Text(
          'بيحذف هذا الإجراء حساب Firebase واشتراك MJTV والأجهزة وبيانات التطبيق. الأكواد اللي استخدمتها ما تقدر تستخدمها مرة ثانية، وملفات التنزيل اللي صدّرتها بتبقى. ما تقدر تتراجع عن الحذف.',
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('إلغاء'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('حذف الحساب'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    if (!await _verify(_oldPassword.text)) {
      if (!mounted) return;
      setState(() => _busy = false);
      _notify('أدخل كلمة مرورك الحالية عشان نكمل.', false);
      return;
    }
    final error = await LocalAccountStore.remove();
    if (!mounted) return;
    if (error != null) {
      setState(() => _busy = false);
      _notify(error, false);
      return;
    }
    Navigator.of(context).pushAndRemoveUntil(
      CupertinoPageRoute<void>(builder: (_) => const LoginPage()),
      (_) => false,
    );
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
    _email.dispose();
    _oldPassword.dispose();
    _newPassword.dispose();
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
          'معلومات الحساب',
          style: TextStyle(fontFamily: 'ThmanyahSans', fontSize: 18),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _account == null
          ? const Center(
              child: Text(
                'سجّل الدخول أولًا عشان تعرض بيانات حسابك.',
                style: TextStyle(color: AppColors.textSecondary),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _AccountInfoHeader(account: _account!),
                        const SettingsSectionHeading(
                          padding: EdgeInsetsDirectional.only(
                            top: 22,
                            bottom: 10,
                          ),
                          title: 'بيانات الدخول',
                          description: 'تقدر تغيّر بريدك وكلمة مرورك من هنا.',
                        ),
                        _section(
                          title: 'تأكيد الحساب',
                          description: 'اكتب كلمة مرورك عشان نتحقق من حسابك.',
                          child: _field(
                            controller: _oldPassword,
                            label: 'كلمة المرور الحالية',
                            icon: CupertinoIcons.lock,
                            obscure: true,
                          ),
                        ),
                        const SizedBox(height: 16),
                        _section(
                          title: 'البريد الإلكتروني',
                          description: 'هذا البريد تستخدمه للدخول إلى حسابك.',
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _field(
                                controller: _email,
                                label: 'البريد الإلكتروني الجديد',
                                icon: CupertinoIcons.mail,
                                keyboardType: TextInputType.emailAddress,
                              ),
                              const SizedBox(height: 14),
                              _primary('حفظ البريد الإلكتروني', _changeEmail),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        _section(
                          title: 'كلمة المرور',
                          description: 'خلّ كلمة المرور 8 أحرف أو أكثر.',
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _field(
                                controller: _newPassword,
                                label: 'كلمة المرور الجديدة',
                                icon: CupertinoIcons.lock_rotation,
                                obscure: true,
                              ),
                              const SizedBox(height: 14),
                              _primary('حفظ كلمة المرور', _changePassword),
                            ],
                          ),
                        ),
                        const SizedBox(height: 30),
                        const Divider(color: AppColors.border, height: 1),
                        const SizedBox(height: 18),
                        const Text(
                          'حذف الحساب',
                          style: TextStyle(
                            color: AppColors.textPrimary,
                            fontFamily: 'ThmanyahSans',
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'قبل الحذف، بنطلب كلمة مرورك الحالية. وما تقدر تتراجع عن هالخطوة.',
                          style: TextStyle(
                            color: AppColors.textSecondary,
                            fontFamily: 'ThmanyahSans',
                            fontSize: 12,
                          ),
                        ),
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton.icon(
                            onPressed: _busy ? null : _deleteAccount,
                            style: TextButton.styleFrom(
                              foregroundColor: const Color(0xFFFF8A8A),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 12,
                              ),
                            ),
                            icon: const Icon(CupertinoIcons.trash, size: 17),
                            label: const Text('حذف الحساب'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    ),
  );

  Widget _section({
    required String title,
    required String description,
    required Widget child,
  }) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadius.md),
      border: Border.all(color: AppColors.border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontFamily: 'ThmanyahSans',
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          description,
          style: const TextStyle(
            color: AppColors.textSecondary,
            fontFamily: 'ThmanyahSans',
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 14),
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

  Widget _primary(String label, VoidCallback onTap) => SizedBox(
    height: 46,
    child: ElevatedButton(
      onPressed: _busy ? null : onTap,
      style: ElevatedButton.styleFrom(
        backgroundColor: AppColors.primary,
        foregroundColor: AppColors.background,
        disabledBackgroundColor: AppColors.surfaceElevated,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
      ),
      child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
    ),
  );
}

class _AccountInfoHeader extends StatelessWidget {
  const _AccountInfoHeader({required this.account});

  final LocalAccount account;

  @override
  Widget build(BuildContext context) {
    final avatar = account.avatarUrl;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 25,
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
          const SizedBox(width: 12),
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
                    fontFamily: 'ThmanyahSans',
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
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
}
