import 'package:cached_network_image/cached_network_image.dart';
import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/features/profile/account_information_page.dart';
import 'package:fasel_plus/features/profile/devices_management_page.dart';
import 'package:fasel_plus/features/profile/login_page.dart';
import 'package:fasel_plus/features/profile/subscription_management_page.dart';
import 'package:fasel_plus/features/profile/widgets/settings_primitives.dart';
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
          'بيحذف هذا الإجراء حساب Firebase واشتراك MJTV والأجهزة وبيانات التطبيق. '
          'الأكواد اللي استخدمتها ما تقدر تستخدمها مرة ثانية، وملفات التنزيل اللي صدّرتها بتبقى. ما تقدر تتراجع عن الحذف.',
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
      error = 'ما قدرنا نحذف الحساب. جرّب مرة ثانية.';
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
    title: 'ما قدرنا نحذف الحساب',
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
              padding: const EdgeInsets.only(top: 4, bottom: 36),
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SettingsPageIntro(
                          title: 'حسابك في فاصل+',
                          description:
                              'من هنا تقدر تدير اشتراكك وأجهزتك وتغيّر بيانات الدخول.',
                          icon: CupertinoIcons.person_crop_circle,
                        ),
                        Padding(
                          padding: const EdgeInsetsDirectional.fromSTEB(
                            20,
                            0,
                            20,
                            0,
                          ),
                          child: _AccountIdentity(
                            account: account,
                            loading:
                                snapshot.connectionState ==
                                ConnectionState.waiting,
                            failed: snapshot.hasError,
                          ),
                        ),
                        const SettingsSectionHeading(
                          title: 'إدارة الحساب',
                          description: 'حدّث البيانات اللي تحتاجها.',
                        ),
                        SettingsPanel(
                          children: [
                            SettingsNavigationRow(
                              keyHint: 'settings-subscription',
                              icon: CupertinoIcons.creditcard,
                              title: 'إدارة الاشتراك',
                              subtitle: 'تابع اشتراكك وجدّده إذا احتجت.',
                              onTap: () => _open(
                                context,
                                SubscriptionManagementPage(
                                  subscriptionService: widget.serviceFactory
                                      ?.call(),
                                ),
                              ),
                            ),
                            SettingsNavigationRow(
                              keyHint: 'settings-devices',
                              icon: CupertinoIcons.device_phone_portrait,
                              title: 'الأجهزة',
                              subtitle:
                                  'راجع أجهزتك وحدد الجهاز اللي تبي تشاهد عليه.',
                              onTap: () => _open(
                                context,
                                DevicesManagementPage(
                                  subscriptionService: widget.serviceFactory
                                      ?.call(),
                                ),
                              ),
                            ),
                            SettingsNavigationRow(
                              keyHint: 'settings-account-info',
                              icon: CupertinoIcons.person_crop_circle,
                              title: 'معلومات الحساب',
                              subtitle: 'غيّر بريدك الإلكتروني أو كلمة المرور.',
                              showDivider: false,
                              onTap: () => _open(
                                context,
                                const AccountInformationPage(),
                              ),
                            ),
                          ],
                        ),
                        const Padding(
                          padding: EdgeInsetsDirectional.fromSTEB(
                            20,
                            17,
                            20,
                            0,
                          ),
                          child: Text(
                            'قبل تغيير بيانات حسابك، نطلب كلمة المرور الحالية.',
                            style: TextStyle(
                              color: AppColors.textMuted,
                              fontFamily: 'ThmanyahSans',
                              fontSize: 11.5,
                              height: 1.4,
                            ),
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
      padding: const EdgeInsetsDirectional.fromSTEB(16, 14, 14, 14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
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
                        ? 'نحمّل بيانات الحساب…'
                        : failed
                        ? 'ما قدرنا نحمّل بيانات الحساب'
                        : 'سجّل الدخول عشان تعرض بيانات حسابك.',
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
          const SizedBox(width: 10),
          SettingsStatePill(
            label: failed
                ? 'غير متاح'
                : loading
                ? 'نحمّل الحساب'
                : account?.activated == true
                ? 'مفعّل'
                : 'غير مفعّل',
            icon: CupertinoIcons.cloud,
          ),
        ],
      ),
    );
  }
}
