import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/widgets/app_loader.dart';
import 'package:fasel_plus/features/home/home_page.dart';
import 'package:fasel_plus/features/profile/sign_up_page.dart';
import 'package:fasel_plus/features/profile/subscription_activation_page.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/services/cloud_account.dart';
import 'package:fasel_plus/services/subscription_access.dart';
import 'package:fasel_plus/core/widgets/tv_text_field.dart';
import 'package:fasel_plus/core/utils/top_notification.dart';
import 'package:fasel_plus/core/constants/app_constants.dart';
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

class _LoginPageState extends State<LoginPage> with TickerProviderStateMixin {
  static final FaselService _sharedService = FaselService();
  late final FaselService _service;

  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();

  int _loginLoadId = 0; // Async guard

  bool _isLoading = false;
  bool _isCheckingAutoLogin = true;
  bool _obscurePassword = true;
  late AnimationController _logoAnimationController;
  late AnimationController _formAnimationController;
  late Animation<double> _logoScaleAnimation;
  late Animation<double> _formFadeAnimation;
  late Animation<Offset> _formSlideAnimation;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? _sharedService;
    _setupAnimations();
    _checkAutoLogin();
  }

  void _setupAnimations() {
    _logoAnimationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    _formAnimationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    );

    _logoScaleAnimation = Tween<double>(begin: 0.5, end: 1.0).animate(
      CurvedAnimation(
        parent: _logoAnimationController,
        curve: Curves.elasticOut,
      ),
    );

    _formFadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _formAnimationController, curve: Curves.easeOut),
    );

    _formSlideAnimation =
        Tween<Offset>(begin: const Offset(0, 0.2), end: Offset.zero).animate(
          CurvedAnimation(
            parent: _formAnimationController,
            curve: Curves.easeOutCubic,
          ),
        );
  }

  @override
  void dispose() {
    _logoAnimationController.dispose();
    _formAnimationController.dispose();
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
      _logoAnimationController.forward();
      Future.delayed(const Duration(milliseconds: 400), () {
        if (mounted) _formAnimationController.forward();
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

    return Scaffold(
      backgroundColor: AppColors.background,
      body: Stack(
        children: [
          GestureDetector(
            onTap: () => FocusScope.of(context).unfocus(),
            child: SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 820;
                  return SingleChildScrollView(
                    padding: EdgeInsets.symmetric(
                      horizontal: wide ? 64 : 24,
                      vertical: wide ? 44 : 28,
                    ),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: constraints.maxHeight - 72,
                      ),
                      child: wide
                          ? Row(
                              textDirection: TextDirection.ltr,
                              children: [
                                Expanded(child: _buildBrandPanel()),
                                const SizedBox(width: 72),
                                SizedBox(width: 420, child: _buildLoginPanel()),
                              ],
                            )
                          : Column(
                              children: [
                                _buildCompactBrand(),
                                const SizedBox(height: 28),
                                _buildLoginPanel(),
                              ],
                            ),
                    ),
                  );
                },
              ),
            ),
          ),
          if (widget.allowBack && Navigator.of(context).canPop())
            PositionedDirectional(
              top: 8,
              start: 8,
              child: SafeArea(
                child: IconButton(
                  tooltip: 'رجوع',
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(CupertinoIcons.chevron_back),
                  color: AppColors.textPrimary,
                  style: IconButton.styleFrom(
                    backgroundColor: AppColors.surface.withValues(alpha: 0.9),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBrandPanel() => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ScaleTransition(scale: _logoScaleAnimation, child: _buildLogo()),
      const SizedBox(height: 36),
      const Text(
        'مكانك لمشاهدة ما تحب',
        style: TextStyle(
          color: AppColors.textPrimary,
          fontFamily: 'ThmanyahSans',
          fontSize: 34,
          fontWeight: FontWeight.w600,
          height: 1.18,
        ),
      ),
      const SizedBox(height: 12),
      const Text(
        'سجّل دخولك للوصول إلى ملفك وقائمة المشاهدة.',
        style: TextStyle(
          color: AppColors.textSecondary,
          fontFamily: 'ThmanyahSans',
          fontSize: 17,
          height: 1.45,
        ),
      ),
      const SizedBox(height: 44),
      Container(
        width: 260,
        height: 4,
        decoration: BoxDecoration(
          color: AppColors.primary,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    ],
  );

  Widget _buildCompactBrand() => Column(
    children: [
      ScaleTransition(scale: _logoScaleAnimation, child: _buildLogo()),
      const SizedBox(height: 14),
      const Text(
        'سجّل دخولك للمتابعة',
        style: TextStyle(
          color: AppColors.textSecondary,
          fontFamily: 'ThmanyahSans',
          fontSize: 16,
        ),
      ),
    ],
  );

  Widget _buildLoginPanel() => FadeTransition(
    opacity: _formFadeAnimation,
    child: SlideTransition(
      position: _formSlideAnimation,
      child: Container(
        padding: const EdgeInsets.all(28),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppColors.border),
        ),
        child: _buildForm(),
      ),
    ),
  );

  Widget _buildLoadingScreen() {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0.8, end: 1.05),
              duration: const Duration(milliseconds: 1500),
              curve: Curves.easeInOut,
              builder: (context, scale, child) {
                return Transform.scale(scale: scale, child: child);
              },
              child: _buildLogo(),
              onEnd: () {},
            ),
            const SizedBox(height: 48),
            const AppLoader(),
            const SizedBox(height: 20),
            const Text(
              'جارٍ التحميل...',
              style: TextStyle(
                color: Colors.white,
                fontSize: 15,
                letterSpacing: 0.5,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLogo() {
    final size = AppSizes.responsiveValue(context, 174, 200, 240);
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.2),
      child: Image.asset(
        'assets/images/icon.png',
        width: size,
        height: size,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.high,
      ),
    );
  }

  Widget _buildForm() {
    return Column(
      children: [
        Text(
          'سجّل دخولك للمتابعة',
          style: TextStyle(
            fontSize: 16,
            color: Colors.white.withValues(alpha: 0.6),
            letterSpacing: 0.5,
          ),
        ),
        const SizedBox(height: 36),

        // ── Manual sign-in (local account on this device) ──
        TVTextField(
          controller: _emailController,
          placeholder: 'البريد الإلكتروني',
          icon: CupertinoIcons.mail,
          keyboardType: TextInputType.emailAddress,
        ),
        const SizedBox(height: 16),
        TVTextField(
          controller: _passwordController,
          placeholder: 'كلمة المرور',
          icon: CupertinoIcons.lock,
          obscureText: _obscurePassword,
          suffixIcon: GestureDetector(
            onTap: () => setState(() => _obscurePassword = !_obscurePassword),
            child: Icon(
              _obscurePassword ? CupertinoIcons.eye : CupertinoIcons.eye_slash,
              color: CupertinoColors.systemGrey,
              size: 22,
            ),
          ),
        ),
        const SizedBox(height: 28),

        // Primary action: the local credentials typed above.
        SizedBox(
          width: double.infinity,
          height: 55,
          child: ElevatedButton(
            onPressed: _isLoading ? null : _doLogin,
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: Colors.black,
              disabledBackgroundColor: Colors.white.withValues(alpha: 0.1),
              disabledForegroundColor: Colors.white38,
              shape: const StadiumBorder(),
              elevation: 0,
            ),
            child: _isLoading
                ? const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AppLoader(size: 22, color: Colors.black),
                      SizedBox(width: 10),
                      Text(
                        'جارٍ الدخول…',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                          fontFamily: 'ThmanyahSans',
                          color: Colors.black,
                        ),
                      ),
                    ],
                  )
                : const Text(
                    'تسجيل الدخول',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      fontFamily: 'ThmanyahSans',
                      color: Colors.black,
                    ),
                  ),
          ),
        ),
        const SizedBox(height: 18),

        // Forgot password: Firebase can reset an account that was mirrored to the
        // cloud; a local-only account has no reset path, so the dialog explains
        // the delete-and-restart route.
        TextButton(
          onPressed: _isLoading ? null : _forgotPassword,
          child: Text(
            'نسيت كلمة المرور؟',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.6),
              fontSize: 13,
              fontFamily: 'ThmanyahSans',
            ),
          ),
        ),
        const SizedBox(height: 4),
        // Create account.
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
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'ليس لديك حساب؟',
                style: TextStyle(color: Colors.white54, fontSize: 14),
              ),
              SizedBox(width: 6),
              Text(
                'إنشاء حساب',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Support line. The mark is the emoji itself rather than an asset: it
        // matches the platform's own artwork and needs no image file. Thmanyah
        // has no emoji glyph, so the fallback list is explicit — without it the
        // character can render as a hollow box.
        //
        // Tapping it opens MJ TV support on Telegram.
        //
        // Two different roles on one line: the question is a muted caption, the
        // call to action is a white link like «إنشاء حساب» and is the only part
        // that responds to a tap.
        Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              'عندك مشكلة؟',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.55),
                fontSize: 13,
                fontFamily: 'ThmanyahSans',
              ),
            ),
            const SizedBox(width: 6),
            GestureDetector(
              onTap: _openSupportChat,
              behavior: HitTestBehavior.opaque,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: const [
                    Icon(
                      CupertinoIcons.chat_bubble_text,
                      color: AppColors.primary,
                      size: 16,
                    ),
                    SizedBox(width: 6),
                    Text(
                      'تواصل مع الدعم',
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        fontFamily: 'ThmanyahSans',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),

        // Footer
        Text(
          'بتسجيل الدخول، أنت توافق على شروط الاستخدام',
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.3),
            fontSize: 12,
          ),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}
