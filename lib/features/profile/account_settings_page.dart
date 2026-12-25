import 'package:cached_network_image/cached_network_image.dart';
import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/features/profile/account_information_page.dart';
import 'package:fasel_plus/features/profile/devices_management_page.dart';
import 'package:fasel_plus/features/profile/login_page.dart';
import 'package:fasel_plus/features/profile/subscription_management_page.dart';
import 'package:fasel_plus/core/utils/top_notification.dart';
import 'package:fasel_plus/services/local_account_store.dart';
import 'package:fasel_plus/services/subscription_status_service.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// Cloud/account settings index. Each row opens one focused management screen.
class AccountSettingsPage extends StatefulWidget {
  const AccountSettingsPage({super.key, this.serviceFactory});

  /// Optional service factory for deterministic page-route tests.
  final SubscriptionStatusService Function()? serviceFactory;

  @override
  State<AccountSettingsPage> createState() => _AccountSettingsPageState();
}

class _AccountSettingsPageState extends State<AccountSettingsPage> {
  late final Future<LocalAccount?> _accountFuture = LocalAccountStore.current();
  bool _deleting = false;

  Future<void> _deleteAccount() async {
    if (_deleting) return;
    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (dialogContext) => CupertinoAlertDialog(
        title: const Text('حذف الحساب نهائيًا؟'),
        content: const Text(
          'سيُحذف حساب Firebase واشتراك MJTV والأجهزة وبيانات التطبيق. '
          'الأكواد المستهلكة ستبقى مستهلكة، وملفات التنزيلات المُصدّرة تبقى. لا يمكن التراجع.',
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('إلغاء'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('متابعة الحذف'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final passwordController = TextEditingController();
    String? password;
    try {
      password = await showCupertinoDialog<String>(
        context: context,
        builder: (dialogContext) => CupertinoAlertDialog(
          title: const Text('تأكيد كلمة المرور'),
          content: Padding(
            padding: const EdgeInsets.only(top: 14),
            child: CupertinoTextField(
              controller: passwordController,
              obscureText: true,
              autofocus: true,
              placeholder: 'كلمة المرور الحالية',
              textDirection: TextDirection.ltr,
              textInputAction: TextInputAction.done,
              onSubmitted: (value) => Navigator.pop(dialogContext, value),
            ),
          ),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('إلغاء'),
            ),
            CupertinoDialogAction(
              onPressed: () =>
                  Navigator.pop(dialogContext, passwordController.text),
              child: const Text('تأكيد'),
            ),
          ],
        ),
      );
    } finally {
      passwordController.dispose();
    }
    if (password == null || !mounted) return;

    setState(() => _deleting = true);
    bool verified;
    try {
      verified = await LocalAccountStore.verifyPassword(password);
    } catch (_) {
      verified = false;
    }
    if (!mounted) return;
    if (!verified) {
      setState(() => _deleting = false);
      _notifyDeletion('كلمة المرور الحالية غير صحيحة.');
      return;
    }

    String? error;
    try {
      error = await LocalAccountStore.remove();
    } catch (_) {
      error = 'تعذّر إكمال حذف الحساب. أعد المحاولة.';
    }
    if (!mounted) return;
    if (error != null) {
      setState(() => _deleting = false);
      _notifyDeletion(error);
      return;
    }
    Navigator.of(context).pushAndRemoveUntil(
      CupertinoPageRoute<void>(builder: (_) => const LoginPage()),
      (_) => false,
    );
  }

  void _notifyDeletion(String message) => TopNotification.show(
    context,
    title: 'تعذّر حذف الحساب',
    message: message,
    type: NotificationType.error,
  );

  @override
  Widget build(BuildContext context) {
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
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(20, 8, 20, 12),
            child: TextButton.icon(
              key: const ValueKey('settings-delete-account'),
              onPressed: _deleting ? null : _deleteAccount,
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFFFF8A8A),
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              icon: const Icon(CupertinoIcons.trash, size: 18),
              label: const Text('حذف الحساب'),
            ),
          ),
        ),
        body: FutureBuilder<LocalAccount?>(
          future: _accountFuture,
          builder: (context, snapshot) {
            final account = snapshot.data;
            return ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 680),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _AccountIdentity(
                          account: account,
                          loading:
                              snapshot.connectionState ==
                              ConnectionState.waiting,
                          failed: snapshot.hasError,
                        ),
                        const SizedBox(height: 20),
                        Material(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            children: [
                              _SettingsRow(
                                key: const ValueKey('settings-subscription'),
                                icon: CupertinoIcons.creditcard,
                                title: 'إدارة الاشتراك',
                                subtitle: 'عرض حالة الاشتراك وتجديده',
                                onTap: () => _open(
                                  context,
                                  SubscriptionManagementPage(
                                    subscriptionService: widget.serviceFactory
                                        ?.call(),
                                  ),
                                ),
                              ),
                              const _SettingsDivider(),
                              _SettingsRow(
                                key: const ValueKey('settings-devices'),
                                icon: CupertinoIcons.device_phone_portrait,
                                title: 'الأجهزة',
                                subtitle: 'الأجهزة المسجلة في حسابك',
                                onTap: () => _open(
                                  context,
                                  DevicesManagementPage(
                                    subscriptionService: widget.serviceFactory
                                        ?.call(),
                                  ),
                                ),
                              ),
                              const _SettingsDivider(),
                              _SettingsRow(
                                key: const ValueKey('settings-account-info'),
                                icon: CupertinoIcons.person_crop_circle,
                                title: 'معلومات الحساب',
                                subtitle:
                                    'تغيير البريد الإلكتروني أو كلمة المرور',
                                onTap: () => _open(
                                  context,
                                  const AccountInformationPage(),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  static void _open(BuildContext context, Widget page) {
    Navigator.of(context).push(CupertinoPageRoute<void>(builder: (_) => page));
  }
}

class _AccountIdentity extends StatelessWidget {
  const _AccountIdentity({
    required this.account,
    required this.loading,
    required this.failed,
  });

  final LocalAccount? account;
  final bool loading;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final avatar = account?.avatarUrl ?? '';
    return Container(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 27,
            backgroundColor: AppColors.surfaceElevated,
            backgroundImage: avatar.isNotEmpty
                ? CachedNetworkImageProvider(avatar)
                : null,
            child: avatar.isEmpty
                ? const Icon(
                    CupertinoIcons.person_fill,
                    color: AppColors.primary,
                    size: 22,
                  )
                : null,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: account == null
                ? Text(
                    loading
                        ? 'جارٍ تحميل بيانات الحساب…'
                        : failed
                        ? 'تعذّر تحميل بيانات الحساب'
                        : 'لا يوجد حساب مسجّل الدخول',
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontFamily: 'ThmanyahSans',
                      fontSize: 13,
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        account!.name,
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
                        account!.email,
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
          const SizedBox(width: 12),
          const Icon(CupertinoIcons.cloud, size: 18, color: AppColors.primary),
        ],
      ),
    );
  }
}

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    minVerticalPadding: 14,
    contentPadding: const EdgeInsetsDirectional.fromSTEB(18, 4, 18, 4),
    leading: Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Icon(icon, color: AppColors.primary, size: 20),
    ),
    title: Text(
      title,
      style: const TextStyle(
        color: AppColors.textPrimary,
        fontSize: 15,
        fontWeight: FontWeight.w600,
        fontFamily: 'ThmanyahSans',
      ),
    ),
    subtitle: Text(
      subtitle,
      style: const TextStyle(
        color: AppColors.textSecondary,
        fontSize: 12,
        fontFamily: 'ThmanyahSans',
      ),
    ),
    trailing: const Icon(
      CupertinoIcons.chevron_left,
      color: AppColors.textMuted,
      size: 17,
    ),
    onTap: onTap,
  );
}

class _SettingsDivider extends StatelessWidget {
  const _SettingsDivider();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsetsDirectional.only(start: 74),
    child: Divider(height: 1, color: AppColors.border),
  );
}
