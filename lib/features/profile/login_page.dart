import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/features/home/home_page.dart';
import 'package:fasel_plus/features/profile/sign_up_page.dart';
import 'package:fasel_plus/features/profile/subscription_activation_page.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/services/cloud_account.dart';
import 'package:fasel_plus/services/subscription_access.dart';
import 'package:fasel_plus/features/profile/widgets/auth_screen_shell.dart';
import 'package:fasel_plus/core/utils/top_notification.dart';
import 'package:fasel_plus/core/config/fixed_account.dart';
import 'package:url_launcher/url_launcher.dart';

class LoginPage extends StatefulWidget {
  final FaselService? service;

  /// Settings can open login above the guest home; keep that route as the
  /// return destination instead of clearing it from the navigator stack.
  final bool allowBack;
  const LoginPage({super.key, this.service, this.allowBack = false});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  static final FaselService _sharedService = FaselService();
  late final FaselService _service;

  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();

  int _loginLoadId = 0; // Async guard

  bool _isLoading = false;
  bool _isCheckingAutoLogin = true;
  bool _obscurePassword = true;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? _sharedService;
    _checkAutoLogin();
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  /// MJ TV support team on Telegram.
  static const String supportChatUrl = 'https://t.me/pzll0';

  Future<void> _openSupportChat() async {
    final uri = Uri.parse(supportChatUrl);
    try {
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
        return;
      }
    } catch (_) {
      // Fall through to the notice below.
    }
    if (!mounted) return;
    TopNotification.show(
      context,
      title: 'الدعم',
      message: 'تعذّر فتح تلغرام على هذا الجهاز',
      type: NotificationType.error,
    );
  }

  Future<void> _checkAutoLogin() async {
    // Local only: prefill the stored account's e-mail if there is one.
    final account = await LocalAccountStore.current();

    if (mounted) {
      setState(() {
        _isCheckingAutoLogin = false;
        if (account != null) _emailController.text = account.email;
      });
    }
  }

  void _doLogin() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text.trim();

    if (email.isEmpty && password.isEmpty) {
      _showErrorDialog(
        title: 'حقول مطلوبة',
        message: 'أدخل البريد الإلكتروني وكلمة المرور للمتابعة',
      );
      return;
    }

    if (email.isEmpty || password.isEmpty) {
      _showErrorDialog(
        title: 'حقول مطلوبة',
        message: email.isEmpty
            ? 'الرجاء إدخال البريد الإلكتروني للمتابعة'
            : 'الرجاء إدخال كلمة المرور للمتابعة',
      );
      return;
    }

    final int currentLoadId = ++_loginLoadId;
    if (mounted) setState(() => _isLoading = true);

    final error = await LocalAuthPath.signIn(email: email, password: password);

    if (mounted && currentLoadId == _loginLoadId) {
      if (error == null) {
        final sessionError = await _startSubscriptionSession();
        if (!mounted || currentLoadId != _loginLoadId) return;
        if (sessionError != null) {
          setState(() => _isLoading = false);
          _showErrorDialog(title: 'تعذّر بدء الجلسة', message: sessionError);
          return;
        }
        // Content APIs share the transport cookie/profile context; do not open
        // the home route until the fixed transport profile is selected.
        final bridgeReady = await SilentSessionService.instance.run();
        if (!mounted || currentLoadId != _loginLoadId) return;
        setState(() => _isLoading = false);
        if (!bridgeReady) {
          final configured =
              FixedAccount.email.trim().isNotEmpty &&
              FixedAccount.password.isNotEmpty;
          _showErrorDialog(
            title: configured
                ? 'تعذّر الاتصال بخدمة المحتوى'
                : 'خدمة المحتوى غير مهيّأة',
            message: configured
                ? 'تحقق من اتصال الإنترنت ثم أعد المحاولة.'
                : 'حساب خدمة المحتوى غير متاح حاليًا. تحقق من الاتصال ثم أعد المحاولة.',
          );
          return;
        }
        _openHome();
      } else {
        setState(() => _isLoading = false);
        _showErrorDialog(title: 'فشل تسجيل الدخول', message: error);
      }
    }
  }

  /// Password recovery.
  ///
  /// Firebase owns the cloud credential, so recovery uses its reset e-mail flow.
  Future<void> _forgotPassword() async {
    final controller = TextEditingController(
      text: _emailController.text.trim(),
    );
    final action = await showCupertinoDialog<String>(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: const Text(
          'نسيت كلمة المرور',
          style: TextStyle(fontFamily: 'ThmanyahSans'),
        ),
        content: Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'أدخل بريدك لإرسال رابط استعادة كلمة المرور.',
                style: TextStyle(fontFamily: 'ThmanyahSans', fontSize: 13),
              ),
              const SizedBox(height: 10),
              CupertinoTextField(
                controller: controller,
                placeholder: 'البريد الإلكتروني',
                keyboardType: TextInputType.emailAddress,
                textDirection: TextDirection.ltr,
              ),
            ],
          ),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(context, 'reset'),
            child: const Text('إرسال الرابط'),
          ),
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(context),
            child: const Text('إلغاء'),
          ),
        ],
      ),
    );
    if (!mounted || action == null) return;

    final email = controller.text.trim();
    if (email.isEmpty) return;
    final sent = await CloudAccount.instance.sendPasswordReset(email);
    if (!mounted) return;
    _showErrorDialog(
      title: sent ? 'تم الإرسال' : 'تعذّر الإرسال',
      message: sent
          ? 'أرسلنا رابط استعادة كلمة المرور إلى .'
          : 'لا يوجد حساب بهذا البريد. تأكد من العنوان أو أنشئ حسابًا جديدًا.',
    );
  }

  Future<String?> _startSubscriptionSession() async {
    if (!SubscriptionAccess.configured) return null;
    final user = CloudAccount.instance.auth.currentUser;
    if (user == null) return 'تعذّر تأكيد هوية الحساب مع الخدمة.';
    final access = SubscriptionAccess();
    try {
      final result = await access.startSession(user);
      if (result.status == SubscriptionStatus.unavailable ||
          result.status == SubscriptionStatus.invalidCode ||
          result.status == SubscriptionStatus.otherDevice) {
        await LocalAccountStore.signOut(releaseSession: false);
        return switch (result.status) {
          SubscriptionStatus.invalidCode =>
            'كود الاشتراك المرتبط بالحساب غير صالح. أعد تفعيل الاشتراك ثم حاول تسجيل الدخول.',
          SubscriptionStatus.otherDevice =>
            'هذا الحساب مرتبط بجهاز آخر. سجّل الخروج من الجهاز الآخر ثم حاول مجددًا.',
          _ =>
            'تعذّر الاتصال بخادم الاشتراك أو كانت استجابته غير صالحة. تحقق من الإنترنت وحاول مرة أخرى.',
        };
      }
      if (result.otherDeviceSignedOut && mounted) {
        TopNotification.show(
          context,
          title: 'تم نقل الجلسة',
          message: 'تم تسجيل خروج الجهاز الآخر ودخولك على هذا الجهاز.',
          type: NotificationType.success,
        );
      }
      return null;
    } finally {
      access.close();
    }
  }

  Future<void> _openHome() async {
    final account = await LocalAccountStore.current();
    if (!mounted || account == null) return;
    // Signing in never asks for a code, but an account that was never activated
    // (a sign-up left mid-way) still has to finish that step before the app
    // opens.
    if (!account.activated) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const SubscriptionActivationPage()),
      );
      return;
    }
    final profile = UserProfile(
      uuid: 'local',
      name: account.name,
      avatarUrl: account.avatarUrl,
    );
    _service.auth.setCurrentProfile(profile);
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => HomePage(service: _service, profile: profile),
      ),
    );
  }

  void _showErrorDialog({required String title, required String message}) {
    TopNotification.show(
      context,
      title: title,
      message: message,
      type: NotificationType.error,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isCheckingAutoLogin) return _buildLoadingScreen();

    return AuthScreenShell(
      allowBack: widget.allowBack,
      title: 'مرحبًا بعودتك',
      subtitle: 'سجّل الدخول لمتابعة أفلامك ومسلسلاتك المفضلة.',
      child: GestureDetector(
        onTap: () => FocusScope.of(context).unfocus(),
        child: _buildForm(),
      ),
    );
  }

  Widget _buildLoadingScreen() => AuthScreenShell(
    allowBack: widget.allowBack,
    title: 'جارٍ تجهيز حسابك',
    subtitle: 'لحظات ونفتح لك صفحة الدخول.',
    child: const Padding(
      padding: EdgeInsets.symmetric(vertical: 26),
      child: Center(child: CircularProgressIndicator(color: AppColors.primary)),
    ),
  );

  Widget _buildForm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AuthTextField(
          controller: _emailController,
          placeholder: 'البريد الإلكتروني',
          icon: CupertinoIcons.mail,
          keyboardType: TextInputType.emailAddress,
          textDirection: TextDirection.ltr,
          textInputAction: TextInputAction.next,
          autofillHints: const [AutofillHints.username, AutofillHints.email],
        ),
        const SizedBox(height: 12),
        AuthTextField(
          controller: _passwordController,
          placeholder: 'كلمة المرور',
          icon: CupertinoIcons.lock,
          obscureText: _obscurePassword,
          textDirection: TextDirection.ltr,
          textInputAction: TextInputAction.done,
          autofillHints: const [AutofillHints.password],
          suffix: IconButton(
            tooltip: _obscurePassword
                ? 'إظهار كلمة المرور'
                : 'إخفاء كلمة المرور',
            onPressed: () =>
                setState(() => _obscurePassword = !_obscurePassword),
            icon: Icon(
              _obscurePassword ? CupertinoIcons.eye : CupertinoIcons.eye_slash,
              color: AppColors.textSecondary,
              size: 19,
            ),
          ),
        ),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: TextButton(
            onPressed: _isLoading ? null : _forgotPassword,
            style: TextButton.styleFrom(
              foregroundColor: AppColors.primary,
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              minimumSize: const Size(0, 38),
            ),
            child: const Text('نسيت كلمة المرور؟'),
          ),
        ),
        const SizedBox(height: 8),
        AuthPrimaryButton(
          label: 'تسجيل الدخول',
          busy: _isLoading,
          onPressed: _isLoading ? null : _doLogin,
        ),
        const SizedBox(height: 12),
        TextButton(
          onPressed: _isLoading
              ? null
              : () async {
                  final email = await Navigator.push<String>(
                    context,
                    MaterialPageRoute(builder: (_) => const SignUpPage()),
                  );
                  if (!mounted) return;
                  if (email != null && email.isNotEmpty) {
                    _emailController.text = email;
                    setState(() {});
                  }
                },
          style: TextButton.styleFrom(foregroundColor: AppColors.primary),
          child: const Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: 'ليس لديك حساب؟ ',
                  style: TextStyle(color: AppColors.textSecondary),
                ),
                TextSpan(
                  text: 'إنشاء حساب',
                  style: TextStyle(
                    color: AppColors.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
        const Divider(color: AppColors.border, height: 16),
        Center(
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 5,
            children: [
              const Text(
                'تحتاج مساعدة؟',
                style: TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 13,
                  fontFamily: 'ThmanyahSans',
                ),
              ),
              TextButton.icon(
                onPressed: _openSupportChat,
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.primary,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  minimumSize: const Size(0, 34),
                ),
                icon: const Icon(CupertinoIcons.chat_bubble_text, size: 16),
                label: const Text('تواصل مع الدعم'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'بتسجيل الدخول، أنت توافق على شروط الاستخدام',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: AppColors.textMuted,
            fontSize: 11,
            fontFamily: 'ThmanyahSans',
          ),
        ),
      ],
    );
  }
}
