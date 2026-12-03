import 'dart:async';
import 'dart:ui';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/widgets/app_loader.dart';
import 'package:flutter_svg/svg.dart';
import 'package:fasel_plus/features/home/home_page.dart';
import 'package:fasel_plus/features/profile/sign_up_page.dart';
import 'package:fasel_plus/features/profile/subscription_activation_page.dart';
import 'package:fasel_plus/features/profile/avatar_picker_page.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/local_account_store.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/services/google_auth.dart';
import 'package:fasel_plus/services/cloud_account.dart';
import 'package:fasel_plus/services/subscription_access.dart';
import 'package:fasel_plus/core/widgets/tv_text_field.dart';
import 'package:fasel_plus/core/utils/top_notification.dart';
import 'package:fasel_plus/core/constants/app_constants.dart';
import 'package:url_launcher/url_launcher.dart';

class LoginPage extends StatefulWidget {
  final FaselService? service;
  const LoginPage({super.key, this.service});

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

  /// WhatsApp support chat for the store.
  static const String supportChatUrl = 'https://wa.me/966563888398';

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
      message: 'تعذّر فتح واتساب على هذا الجهاز',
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
        if (mounted && currentLoadId == _loginLoadId) {
          setState(() => _isLoading = false);
        }
        if (!mounted || currentLoadId != _loginLoadId) return;
        if (sessionError != null) {
          _showErrorDialog(title: 'تعذّر بدء الجلسة', message: sessionError);
          return;
        }
        // The transport bridge is independent; make sure it is running so the
        // content requests have a session underneath.
        unawaited(SilentSessionService.instance.run());
        if (mounted) _openHome();
      } else {
        setState(() => _isLoading = false);
        _showErrorDialog(title: 'فشل تسجيل الدخول', message: error);
      }
    }
  }

  /// Google sign-in: Firebase Auth holds the session, the profile lands in the
  /// same local store so the rest of the app cannot tell the two paths apart.
  void _signInWithGoogle() async {
    final int currentLoadId = ++_loginLoadId;
    if (mounted) setState(() => _isLoading = true);

    final result = await GoogleAuth.instance.signIn(
      chooseProfile: _chooseGoogleProfile,
    );

    if (!mounted || currentLoadId != _loginLoadId) return;
    setState(() => _isLoading = false);

    switch (result.status) {
      case GoogleAuthStatus.success:
        setState(() => _isLoading = true);
        // A Google identity bound for the first time is a sign-up: it picked a
        // name and avatar, and still needs the subscription code before the app
        // opens. A returning Google account goes straight through.
        final pending = await LocalAccountStore.needsActivation();
        if (!mounted || currentLoadId != _loginLoadId) return;
        if (pending) {
          setState(() => _isLoading = false);
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (_) => const SubscriptionActivationPage(),
            ),
          );
          return;
        }
        final sessionError = await _startSubscriptionSession();
        if (!mounted || currentLoadId != _loginLoadId) return;
        setState(() => _isLoading = false);
        if (sessionError != null) {
          _showErrorDialog(title: 'تعذّر بدء الجلسة', message: sessionError);
          return;
        }
        unawaited(SilentSessionService.instance.run());
        if (mounted) _openHome();
      case GoogleAuthStatus.cancelled:
        // Consent sheet closed, or the profile step was dismissed.
        break;
      case GoogleAuthStatus.failed:
        _showErrorDialog(
          title: 'فشل تسجيل الدخول',
          message: result.message ?? 'تعذّر تسجيل الدخول عبر Google',
        );
    }
  }

  /// Profile step for a new Google account: the same name + avatar screen a
  /// manual sign-up uses, seeded with the Google display name.
  Future<GoogleProfileChoice?> _chooseGoogleProfile({
    required String email,
    required String suggestedName,
    required String googleName,
    required String googleAvatar,
  }) async {
    if (!mounted) return null;
    final seed = googleName.isNotEmpty ? googleName : suggestedName;
    final choice = await Navigator.push<AvatarChoice>(
      context,
      MaterialPageRoute(
        builder: (_) => AvatarPickerPage(
          suggestedName: seed.length > 20 ? seed.substring(0, 20) : seed,
        ),
      ),
    );
    if (choice == null) return null;
    return (name: choice.name, avatarUrl: choice.avatarUrl);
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
      if (result.status == SubscriptionStatus.unavailable) {
        // Signing in only means "you may browse". The player re-checks the
        // subscription server before any stream, so an unreachable server must
        // not keep the viewer out of the app.
        if (mounted) {
          TopNotification.show(
            context,
            title: 'التحقق من الاشتراك',
            message:
                'تعذّر الاتصال بخادم الاشتراك. يمكنك التصفح، والتشغيل يتطلب التحقق.',
            type: NotificationType.warning,
          );
        }
        return null;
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
    if (_isCheckingAutoLogin) {
      return _buildLoadingScreen();
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTap: () => FocusScope.of(context).unfocus(),
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 500),
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                  horizontal: AppSizes.responsiveValue(context, 24, 40, 48),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // Logo with Animation
                    ScaleTransition(
                      scale: _logoScaleAnimation,
                      child: _buildLogo(),
                    ),
                    const SizedBox(height: 36),

                    // Form with Animation
                    FadeTransition(
                      opacity: _formFadeAnimation,
                      child: SlideTransition(
                        position: _formSlideAnimation,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(24),
                          child: BackdropFilter(
                            filter: ImageFilter.blur(
                              sigmaX: 16.0,
                              sigmaY: 16.0,
                            ),
                            child: Container(
                              padding: EdgeInsets.all(
                                AppSizes.responsiveValue(context, 24, 32, 36),
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.4),
                                borderRadius: BorderRadius.circular(24),
                              ),
                              child: _buildForm(),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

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
              'جاري التحميل...',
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
    // Responsive logo size — 3-tier
    final double logoWidth = AppSizes.responsiveValue(context, 150, 200, 240);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: logoWidth,
          child: Center(
            child: SvgPicture.asset(
              'assets/images/intro_logo.svg',
              width: logoWidth,
              fit: BoxFit.contain,
            ),
          ),
        ),

        // Store mark sits under the logo, centred on it and clearly smaller than
        // the wordmark so it reads as a caption rather than a second logo.
        const SizedBox(height: 8),
        _AnimatedBrandMark(size: (logoWidth * 0.13).clamp(18.0, 30.0)),
      ],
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

        // Separator between the two ways in.
        Row(
          children: [
            Expanded(
              child: Divider(color: Colors.white.withValues(alpha: 0.15)),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                'أو',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.45),
                  fontSize: 12.5,
                  fontFamily: 'ThmanyahSans',
                ),
              ),
            ),
            Expanded(
              child: Divider(color: Colors.white.withValues(alpha: 0.15)),
            ),
          ],
        ),
        const SizedBox(height: 18),

        // Secondary action: Google through Firebase Auth. Same destination,
        // cloud-synced session.
        SizedBox(
          width: double.infinity,
          height: 52,
          child: OutlinedButton(
            onPressed: _isLoading ? null : _signInWithGoogle,
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white,
              side: BorderSide(color: Colors.white.withValues(alpha: 0.28)),
              shape: const StadiumBorder(),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const _GoogleMark(size: 20),
                const SizedBox(width: 10),
                Text(
                  'المتابعة عبر Google',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    fontFamily: 'ThmanyahSans',
                    color: Colors.white.withValues(alpha: 0.92),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),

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
        // Create account — still the local path, separate from Google.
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
        // Tapping it opens the store's WhatsApp support chat.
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
                child: Text(
                  'دق علينا 🤙',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    fontFamily: 'ThmanyahSans',
                    fontFamilyFallback: [
                      'Apple Color Emoji',
                      'Segoe UI Emoji',
                      'Noto Color Emoji',
                    ],
                  ),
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

// ==============================================================
// ANIMATED BRAND MARK
// ==============================================================

/// Large store mark shown above the wordmark.
///
/// The fill is a gradient that sweeps across the glyph continuously, so the mark
/// reads as alive without moving or scaling — a transform on the logo would
/// fight the entrance animation already running on the login header.
class _AnimatedBrandMark extends StatefulWidget {
  const _AnimatedBrandMark({required this.size});

  final double size;

  @override
  State<_AnimatedBrandMark> createState() => _AnimatedBrandMarkState();
}

class _AnimatedBrandMarkState extends State<_AnimatedBrandMark>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  // Brand gold and brand red, sweeping past the glyph.
  static const List<Color> _colors = [
    Color(0xFFFFC107),
    Color(0xFFFFE082),
    Color(0xFFE50914),
    Color(0xFFFFC107),
  ];

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 5),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        // -2 → +2 keeps the band fully off both edges at the extremes.
        final shift = (_controller.value * 4) - 2;
        final child = Text(
          'A7 Store',
          textDirection: TextDirection.ltr,
          style: TextStyle(
            fontSize: widget.size,
            fontWeight: FontWeight.w900,
            fontFamily: 'ThmanyahSans',
            letterSpacing: 0.5,
            height: 1.0,
            color: Colors.white,
          ),
        );

        return ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: (rect) => LinearGradient(
            begin: Alignment(shift - 1, -1),
            end: Alignment(shift + 1, 1),
            colors: _colors,
          ).createShader(rect),
          child: child,
        );
      },
    );
  }
}

/// The Google "G" drawn with the brand colours, so the button needs no asset.
class _GoogleMark extends StatelessWidget {
  const _GoogleMark({this.size = 20});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: const _GoogleMarkPainter()),
    );
  }
}

class _GoogleMarkPainter extends CustomPainter {
  const _GoogleMarkPainter();

  static const Color _blue = Color(0xFF4285F4);
  static const Color _red = Color(0xFFEA4335);
  static const Color _yellow = Color(0xFFFBBC05);
  static const Color _green = Color(0xFF34A853);

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.22;
    final rect = Rect.fromLTWH(
      stroke / 2,
      stroke / 2,
      size.width - stroke,
      size.height - stroke,
    );
    final arcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.butt;

    // Four coloured arcs, then the horizontal bar of the G.
    canvas.drawArc(rect, -0.35, 1.05, false, arcPaint..color = _red);
    canvas.drawArc(rect, 0.70, 1.15, false, arcPaint..color = _yellow);
    canvas.drawArc(rect, 1.85, 1.15, false, arcPaint..color = _green);
    canvas.drawArc(rect, 3.00, 1.00, false, arcPaint..color = _blue);

    final barPaint = Paint()
      ..color = _blue
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.butt;
    canvas.drawLine(
      Offset(size.width * 0.52, size.height * 0.55),
      Offset(size.width - stroke / 2, size.height * 0.55),
      barPaint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
