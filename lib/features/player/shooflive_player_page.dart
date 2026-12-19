import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/core/widgets/app_back_button.dart';
import 'package:fasel_plus/features/profile/login_page.dart';
import 'package:fasel_plus/features/profile/sign_up_page.dart';
import 'package:fasel_plus/features/profile/subscription_activation_page.dart';
import 'package:fasel_plus/features/profile/widgets/streaming_blocked_view.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/services/streaming_access.dart';

/// Displays Shooflive's own episode/server player inside the app.
///
/// The source publishes a server-selection page with an embedded HTML player,
/// not a stable direct media URL. Keeping playback in its WebView preserves the
/// site's server selection and avoids feeding foreign URLs to Fasel's resolver.
class ShooflivePlayerPage extends StatefulWidget {
  const ShooflivePlayerPage({
    super.key,
    required this.service,
    required this.episodeUrl,
    required this.title,
    required this.episodeTitle,
  });

  /// URL policy for the source player. Allow only its first-party origins and
  /// the exact embedded provider hosts observed in the player flow.
  static bool allowsNavigation(
    Uri? target, {
    required Uri episodeUri,
    required bool isMainFrame,
  }) {
    if (target == null ||
        target.scheme != 'https' ||
        (target.hasPort && target.port != 443)) {
      return false;
    }
    final host = target.host.toLowerCase();
    if (isMainFrame) {
      return host == episodeUri.host.toLowerCase() ||
          ShoofliveService.isShoofliveUrl(target) ||
          host == 'shooof.online';
    }
    return ShoofliveService.isShoofliveUrl(target) ||
        host == 'shooof.online' ||
        host == 'cdnplus.sbs' ||
        host == 'cdnplus.org' ||
        host == 'voe.sx' ||
        host == 'anafast.cyou' ||
        host == 'mp4plus.cyou' ||
        host == 'vidspeeds.org' ||
        host == 'vk.com';
  }

  final FaselService service;
  final String episodeUrl;
  final String title;
  final String episodeTitle;

  @override
  State<ShooflivePlayerPage> createState() => _ShooflivePlayerPageState();
}

class _ShooflivePlayerPageState extends State<ShooflivePlayerPage>
    with WidgetsBindingObserver {
  bool _loading = true;
  bool _accessChecking = true;
  bool _authorized = false;
  bool _needsSignIn = false;
  bool _needsActivation = false;
  bool _checkingAgain = false;
  StreamingAccessKind? _accessKind;
  String? _loadError;
  InAppWebViewController? _controller;
  Timer? _accessTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(WakelockPlus.enable());
    unawaited(_checkAccess());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopAccessTimer();
    unawaited(WakelockPlus.disable());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _authorized) {
      unawaited(_checkAccess(silent: true));
    }
  }

  Future<void> _checkAccess({bool silent = false}) async {
    if (_checkingAgain) return;
    _checkingAgain = true;
    if (!silent && mounted) {
      setState(() {
        _accessChecking = true;
        _needsSignIn = false;
        _needsActivation = false;
        _accessKind = null;
      });
    }
    try {
      if (!await LocalAccountStore.isSignedIn()) {
        _stopAccessTimer();
        if (mounted) {
          setState(() {
            _accessChecking = false;
            _authorized = false;
            _needsSignIn = true;
            _needsActivation = false;
          });
        }
        return;
      }
      final account = await LocalAccountStore.current();
      if (account == null || !account.activated) {
        _stopAccessTimer();
        if (mounted) {
          setState(() {
            _accessChecking = false;
            _authorized = false;
            _needsSignIn = false;
            _needsActivation = true;
          });
        }
        return;
      }

      final access = StreamingAccess();
      late final StreamingAccessResult result;
      try {
        result = await access.check();
      } finally {
        access.close();
      }
      if (!await LocalAccountStore.isSignedIn()) {
        _stopAccessTimer();
        if (mounted) {
          setState(() {
            _accessChecking = false;
            _authorized = false;
            _needsSignIn = true;
            _needsActivation = false;
          });
        }
        return;
      }
      final currentAccount = await LocalAccountStore.current();
      if (currentAccount == null || !currentAccount.activated) {
        _stopAccessTimer();
        if (mounted) {
          setState(() {
            _accessChecking = false;
            _authorized = false;
            _needsSignIn = false;
            _needsActivation = true;
          });
        }
        return;
      }
      if (!mounted) return;
      setState(() {
        _accessChecking = false;
        _authorized = result.isAllowed;
        _accessKind = result.isAllowed ? null : result.kind;
      });
      if (result.isAllowed) {
        _accessTimer ??= Timer.periodic(
          const Duration(minutes: 1),
          (_) => unawaited(_checkAccess(silent: true)),
        );
      } else {
        _stopAccessTimer();
      }
    } catch (_) {
      _stopAccessTimer();
      if (mounted) {
        setState(() {
          _accessChecking = false;
          _authorized = false;
          _accessKind = StreamingAccessKind.unavailable;
        });
      }
    } finally {
      _checkingAgain = false;
    }
  }

  void _stopAccessTimer() {
    _accessTimer?.cancel();
    _accessTimer = null;
  }

  void _openGuestAuth({required bool signUp}) {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) =>
            signUp ? const SignUpPage() : LoginPage(service: widget.service),
      ),
    );
  }

  void _openActivation() {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => const SubscriptionActivationPage(),
      ),
    );
  }

  Future<void> _handleBack() async {
    final controller = _controller;
    if (controller != null && await controller.canGoBack()) {
      await controller.goBack();
      return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  Widget _authPrompt() => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        leading: IconButton(
          icon: const Icon(CupertinoIcons.chevron_back),
          tooltip: 'رجوع',
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(
                  CupertinoIcons.play_circle,
                  size: 64,
                  color: AppColors.primary,
                ),
                const SizedBox(height: 20),
                Text(
                  _needsActivation
                      ? 'فعّل اشتراكك لبدء المشاهدة'
                      : 'سجّل الدخول لبدء المشاهدة',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 21,
                    fontWeight: FontWeight.w700,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  _needsActivation
                      ? 'هذا الحساب لم يُفعّل بعد. أدخل كود الاشتراك للمتابعة.'
                      : 'يتطلب تشغيل الفيديو عبر الإنترنت حسابًا. يمكنك تصفح المحتوى دون تسجيل الدخول.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 14,
                    height: 1.6,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
                const SizedBox(height: 24),
                ElevatedButton(
                  onPressed: _needsActivation
                      ? _openActivation
                      : () => _openGuestAuth(signUp: false),
                  child: Text(
                    _needsActivation ? 'تفعيل الاشتراك' : 'تسجيل الدخول',
                  ),
                ),
                if (!_needsActivation)
                  TextButton(
                    onPressed: () => _openGuestAuth(signUp: true),
                    child: const Text('إنشاء حساب'),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Uri? get _episodeUri {
    final uri = Uri.tryParse(widget.episodeUrl);
    if (uri == null ||
        !ShoofliveService.isShoofliveUrl(uri) ||
        !uri.path.contains('/episode/') ||
        !uri.pathSegments.contains('servers')) {
      return null;
    }
    return uri;
  }

  Future<NavigationActionPolicy> _navigationPolicy(
    InAppWebViewController controller,
    NavigationAction action,
  ) async {
    final allowed = ShooflivePlayerPage.allowsNavigation(
      action.request.url,
      episodeUri: _episodeUri!,
      isMainFrame: action.isForMainFrame,
    );
    return allowed
        ? NavigationActionPolicy.ALLOW
        : NavigationActionPolicy.CANCEL;
  }

  @override
  Widget build(BuildContext context) {
    if (_needsSignIn || _needsActivation) return _authPrompt();
    if (_accessKind != null) {
      return StreamingBlockedView(
        kind: _accessKind!,
        onRetry: () => unawaited(_checkAccess()),
        onBack: () => Navigator.of(context).pop(),
      );
    }
    if (_accessChecking || !_authorized) {
      return const Scaffold(
        backgroundColor: AppColors.background,
        body: Center(
          child: CircularProgressIndicator(color: AppColors.primary),
        ),
      );
    }
    final episodeUri = _episodeUri;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_handleBack());
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF08090C),
        appBar: AppBar(
          backgroundColor: const Color(0xFF08090C),
          foregroundColor: Colors.white,
          elevation: 0,
          leading: AppBackButton(onPressed: _handleBack),
          titleSpacing: 4,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                widget.episodeTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: Colors.white60),
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'إعادة تحميل المشغل',
              onPressed: () {
                setState(() {
                  _loading = true;
                  _loadError = null;
                });
                _controller?.reload();
              },
              icon: const Icon(CupertinoIcons.refresh),
            ),
          ],
        ),
        body: episodeUri == null
            ? _errorView('رابط الحلقة غير صالح أو غير مدعوم.')
            : Stack(
                children: [
                  InAppWebView(
                    key: ValueKey(widget.episodeUrl),
                    initialUrlRequest: URLRequest(
                      url: WebUri(episodeUri.toString()),
                    ),
                    initialSettings: InAppWebViewSettings(
                      javaScriptEnabled: true,
                      userAgent: BaseService.userAgent,
                      supportZoom: false,
                      mediaPlaybackRequiresUserGesture: true,
                      allowsInlineMediaPlayback: true,
                      javaScriptCanOpenWindowsAutomatically: false,
                      supportMultipleWindows: false,
                      useShouldOverrideUrlLoading: true,
                      isInspectable: false,
                    ),
                    shouldOverrideUrlLoading: _navigationPolicy,
                    onWebViewCreated: (controller) {
                      _controller = controller;
                    },
                    onLoadStart: (_, _) {
                      if (mounted) {
                        setState(() {
                          _loading = true;
                          _loadError = null;
                        });
                      }
                    },
                    onLoadStop: (_, _) {
                      if (mounted) setState(() => _loading = false);
                    },
                    onReceivedError: (_, request, error) {
                      if ((request.isForMainFrame ?? false) && mounted) {
                        setState(() {
                          _loading = false;
                          _loadError =
                              'تعذر تحميل صفحة التشغيل. تحقق من الاتصال.';
                        });
                      }
                    },
                    onCreateWindow: (_, _) async => false,
                  ),
                  if (_loading)
                    const Center(
                      child: CircularProgressIndicator(color: Colors.white),
                    ),
                  if (_loadError != null)
                    Positioned.fill(child: _errorView(_loadError!)),
                ],
              ),
      ),
    );
  }

  Widget _errorView(String message) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            CupertinoIcons.exclamationmark_triangle,
            color: Colors.white54,
            size: 38,
          ),
          const SizedBox(height: 14),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70),
          ),
          const SizedBox(height: 18),
          TextButton.icon(
            onPressed: () {
              setState(() {
                _loading = true;
                _loadError = null;
              });
              _controller?.reload();
            },
            icon: const Icon(CupertinoIcons.refresh),
            label: const Text('إعادة المحاولة'),
          ),
        ],
      ),
    ),
  );
}
