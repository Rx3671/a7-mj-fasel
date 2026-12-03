import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/services/cloud_account.dart';
import 'package:fasel_plus/services/local_account_store.dart';
import 'package:fasel_plus/services/subscription_access.dart';
import 'package:fasel_plus/core/utils/top_notification.dart';

/// Account reads used by the subscription gate; never changes provider login.
abstract class SubscriptionGateAccount {
  Future<bool> initialize();
  User? get currentUser;
  Stream<User?> get changes;
  Future<bool> matchesLocalAccount(User user);
}

class _CloudSubscriptionGateAccount implements SubscriptionGateAccount {
  @override
  Future<bool> initialize() => CloudAccount.instance.init();

  @override
  User? get currentUser => CloudAccount.instance.enabled
      ? CloudAccount.instance.auth.currentUser
      : null;

  @override
  Stream<User?> get changes => CloudAccount.instance.auth.authStateChanges();

  @override
  Future<bool> matchesLocalAccount(User user) async {
    final account = await LocalAccountStore.current();
    return account != null &&
        user.email?.trim().toLowerCase() == account.email.trim().toLowerCase();
  }
}

class SubscriptionGate extends StatefulWidget {
  const SubscriptionGate({
    super.key,
    required this.content,
    required this.onSignOut,
    this.access,
    this.account,
  });

  /// True while the gate is blocking. Playback owners pause without tearing the
  /// page down, so the viewer keeps the exact position and route.
  static final ValueNotifier<bool> playbackBlocked = ValueNotifier<bool>(false);

  final WidgetBuilder content;
  final Future<void> Function(BuildContext context) onSignOut;

  // Injectable boundaries keep lifecycle checks testable without Firebase/native
  // storage. The gate owns and closes its access instance.
  final SubscriptionAccess? access;
  final SubscriptionGateAccount? account;

  @override
  State<SubscriptionGate> createState() => _SubscriptionGateState();
}

class _SubscriptionGateState extends State<SubscriptionGate>
    with WidgetsBindingObserver {
  late final SubscriptionAccess _access;
  late final SubscriptionGateAccount _account;
  final _code = TextEditingController();
  SubscriptionStatus? _status;
  bool _trial = false;
  Timer? _deadline;
  Widget? _content;
  DialogRoute<void>? _blocker;
  StateSetter? _refreshBlocker;
  bool _blockerScheduled = false;
  bool _wasBackgrounded = false;
  StreamSubscription<User?>? _authChanges;
  bool _checking = false;
  bool _active = false;
  bool _needsSession = false;
  bool _otherDeviceHandled = false;
  String? _error;
  String? _notice;

  /// Last admitted remaining time is tracked by [_deadline]; resuming always
  /// asks the server once (coalesced by [_checking]), as requested.

  /// One delayed retry after a transient network/429 failure that arrived while
  /// the subscription was still locally valid. No periodic polling.
  Timer? _retryTimer;
  static const Duration _transientRetryDelay = Duration(seconds: 20);

  /// A failed code attempt waits briefly before another server request, so
  /// rapid taps cannot spend the server's per-email rate limit.
  DateTime? _nextCodeAttemptAt;

  /// Same formats the subscription server mints: the classic `MJ-XXXXX-XXXXX`
  /// and the three-day trial `MJ-TRAIL-XXXXX`; rejecting a malformed code
  /// locally avoids pointless network calls, the server stays the authority.
  static final RegExp _codePattern = RegExp(
    r'^MJ-(?:TRAIL-[A-Z0-9]{5}|[A-Z0-9]{5}-[A-Z0-9]{5})$',
  );

  @override
  void initState() {
    super.initState();
    _access = widget.access ?? SubscriptionAccess();
    _account = widget.account ?? _CloudSubscriptionGateAccount();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_observeAccount());
  }

  Future<void> _observeAccount() async {
    try {
      if (!await _account.initialize().timeout(const Duration(seconds: 10)) ||
          !mounted) {
        if (mounted) _lock(SubscriptionStatus.unavailable);
        return;
      }
      _authChanges = _account.changes.listen((user) {
        if (user == null) {
          _lock(SubscriptionStatus.unavailable);
        } else {
          unawaited(_verify());
        }
      }, onError: (Object _) => _lock(SubscriptionStatus.unavailable));
    } on Exception {
      _lock(SubscriptionStatus.unavailable);
    }
  }

  void _update(VoidCallback change) {
    if (!mounted) return;
    setState(change);
    _refreshBlocker?.call(() {});
  }

  void _lock(SubscriptionStatus status) {
    _deadline?.cancel();
    if (!mounted) return;
    _update(() {
      _active = false;
      _status = status;
    });
    SubscriptionGate.playbackBlocked.value = true;
    // Never pop the viewer's detail/player routes to expose this home gate.
    // A separate blocker preserves the Navigator stack and all loaded children.
    if (_content != null) _showBlocker();
  }

  void _showBlocker() {
    if (_blocker != null || _blockerScheduled || !mounted) return;
    _blockerScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _blockerScheduled = false;
      if (!mounted || _active || _blocker != null) return;
      final navigator = Navigator.of(context, rootNavigator: true);
      final route = DialogRoute<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => StatefulBuilder(
          builder: (context, refresh) {
            _refreshBlocker = refresh;
            return _buildLock(context);
          },
        ),
      );
      _blocker = route;
      unawaited(
        navigator.push(route).whenComplete(() {
          if (identical(_blocker, route)) {
            _blocker = null;
            _refreshBlocker = null;
          }
        }),
      );
    });
  }

  void _removeBlocker() {
    final route = _blocker;
    _blocker = null;
    _refreshBlocker = null;
    if (route?.isActive == true) route!.navigator?.removeRoute(route);
  }

  Future<void> _verify({String? code}) async {
    if (_checking || !mounted) return;
    final user = _account.currentUser;
    if (user == null) {
      _lock(SubscriptionStatus.unavailable);
      return;
    }
    final elapsed = Stopwatch()..start();
    _update(() {
      _checking = true;
      _error = null;
      if (code != null) _needsSession = false;
    });

    var hasSession = false;
    SubscriptionCheck check;
    try {
      final sameAccount = await _account
          .matchesLocalAccount(user)
          .timeout(const Duration(seconds: 3));
      if (!mounted) return;
      hasSession =
          sameAccount &&
          await _access.hasSession(user).timeout(const Duration(seconds: 3));
      if (!mounted) return;
      if (!sameAccount || _account.currentUser?.uid != user.uid) {
        check = const SubscriptionCheck(SubscriptionStatus.unavailable);
      } else {
        final request = code != null
            ? _access.redeem(user, code)
            : !hasSession
            ? _access.startSession(user)
            : _access.status(user);
        check = await request.timeout(const Duration(seconds: 10));
      }
    } on Exception {
      check = const SubscriptionCheck(SubscriptionStatus.unavailable);
    }
    if (!mounted) return;
    _trial = check.isTrial;
    _update(() => _checking = false);
    if (_account.currentUser?.uid != user.uid) {
      _lock(SubscriptionStatus.unavailable);
      unawaited(_verify());
      return;
    }
    // A transient failure on resume must not throw an admitted viewer out: the
    // server already enforced the subscription when it was granted, and the
    // local deadline still bounds it. Retry once, quietly, while it is valid.
    final locallyValid = _active && (_deadline?.isActive ?? false);
    if (check.status == SubscriptionStatus.unavailable && locallyValid) {
      _update(
        () => _notice = 'تعذّر تحديث الاشتراك مؤقتًا؛ ستتم المحاولة تلقائيًا.',
      );
      _scheduleTransientRetry();
      return;
    }
    final remaining = check.validFor - elapsed.elapsed;
    if (check.status == SubscriptionStatus.required ||
        check.status == SubscriptionStatus.invalidCode ||
        check.status == SubscriptionStatus.active) {
      _update(() => _needsSession = false);
    } else if (!hasSession) {
      _update(() => _needsSession = true);
    }
    if (check.status == SubscriptionStatus.otherDevice) {
      _lock(SubscriptionStatus.otherDevice);
      if (!_otherDeviceHandled) {
        _otherDeviceHandled = true;
        await _access.forgetSession(user);
        if (mounted) {
          TopNotification.show(
            context,
            title: 'تم تسجيل خروجك',
            message: 'تم تسجيل الدخول إلى الحساب من جهاز آخر.',
            type: NotificationType.warning,
          );
          await widget.onSignOut(context);
        }
      }
      return;
    }
    if (check.status == SubscriptionStatus.active &&
        remaining > Duration.zero) {
      if (code != null && check.otherDeviceSignedOut) {
        TopNotification.show(
          context,
          title: 'تم نقل الجلسة',
          message: 'تم تسجيل خروج الجهاز الآخر ودخولك على هذا الجهاز.',
          type: NotificationType.success,
        );
      }
      _code.clear();
      _update(() {
        _active = true;
        _status = SubscriptionStatus.active;
      });
      _deadline?.cancel();
      _deadline = Timer(remaining, () => _lock(SubscriptionStatus.expired));
      _retryTimer?.cancel();
      _nextCodeAttemptAt = null;
      _removeBlocker();
      SubscriptionGate.playbackBlocked.value = false;
      return;
    }
    if (check.status == SubscriptionStatus.invalidCode) {
      _nextCodeAttemptAt = DateTime.now().add(const Duration(seconds: 3));
      _update(() => _error = 'كود الاشتراك غير صالح أو سبق استخدامه.');
      return;
    }
    if (code != null && check.status == SubscriptionStatus.unavailable) {
      _nextCodeAttemptAt = DateTime.now().add(const Duration(seconds: 3));
      _update(
        () => _error = 'تعذّر التحقق من الكود. تحقق من الاتصال وحاول مرة أخرى.',
      );
      return;
    }
    _lock(
      check.status == SubscriptionStatus.active
          ? SubscriptionStatus.expired
          : check.status,
    );
  }

  /// One delayed retry, only while the admitted subscription is still locally
  /// valid. This is not a heartbeat: it disappears after success or expiry.
  void _scheduleTransientRetry() {
    _retryTimer?.cancel();
    _retryTimer = Timer(_transientRetryDelay, () {
      if (!mounted || !_active) return;
      if (!(_deadline?.isActive ?? false)) return;
      unawaited(_verify());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _wasBackgrounded = true;
    } else if (state == AppLifecycleState.resumed && _wasBackgrounded) {
      _wasBackgrounded = false;
      unawaited(_verify());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _deadline?.cancel();
    _retryTimer?.cancel();
    _removeBlocker();
    unawaited(_authChanges?.cancel());
    _code.dispose();
    _access.close();
    // The gate is the only writer; a stale block must not outlive it.
    SubscriptionGate.playbackBlocked.value = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Once admitted, keep the exact child element alive through checks/denials.
    // Building it again after a transient check used to refetch the home data.
    if (_active) _content ??= widget.content(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        if (_content != null) Offstage(offstage: !_active, child: _content!),
        if (!_active && _content == null) _buildLock(context),
      ],
    );
  }

  Widget _buildLock(BuildContext context) {
    final expired = _status == SubscriptionStatus.expired;
    final needsCode =
        expired ||
        _status == SubscriptionStatus.required ||
        _status == SubscriptionStatus.invalidCode;
    final title = expired
        ? (_trial ? 'انتهت فترة التجربة' : 'انتهى الاشتراك')
        : _status == SubscriptionStatus.invalidCode
        ? 'كود الاشتراك غير صالح'
        : 'تفعيل الاشتراك';
    final subtitle = switch (_status) {
      null => 'جارٍ التحقق من اشتراكك…',
      SubscriptionStatus.expired => _trial
          ? 'انتهت الأيام الثلاثة التجريبية. أدخل كود اشتراك للمتابعة.'
          : 'انتهى اشتراكك. أدخل كود تجديد لاستعادة الوصول.',
      SubscriptionStatus.required =>
        'هذا الحساب بلا اشتراك. أدخل كود الاشتراك للمتابعة.',
      SubscriptionStatus.invalidCode => 'أدخل كود اشتراك صحيحًا للمتابعة.',
      SubscriptionStatus.otherDevice =>
        'تم تفعيل هذا الحساب على جهاز آخر، لذا أُغلق هنا.',
      _ => 'تعذّر التحقق من اشتراكك. تحقق من الاتصال وحاول مجددًا.',
    };
    final actionLabel = _needsSession
        ? 'بدء جلسة آمنة'
        : expired
        ? 'تجديد الاشتراك'
        : needsCode
        ? 'تفعيل الاشتراك'
        : 'إعادة التحقق';
    final action = _checking
        ? null
        : _needsSession
        ? _startSession
        : needsCode
        ? _redeem
        : () => _verify();

    return PopScope(
      canPop: false,
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          backgroundColor: AppColors.background,
          body: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 32,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            shape: BoxShape.circle,
                            border: Border.all(color: AppColors.border),
                          ),
                          child: Icon(
                            expired
                                ? CupertinoIcons.time
                                : CupertinoIcons.lock_shield,
                            color: AppColors.primary,
                            size: 28,
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          fontFamily: 'ThmanyahSans',
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        subtitle,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 13.5,
                          height: 1.6,
                          fontFamily: 'ThmanyahSans',
                        ),
                      ),
                      if (_notice != null) ...[
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            borderRadius: BorderRadius.circular(AppRadius.md),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: Text(
                            _notice!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 12,
                              height: 1.5,
                              fontFamily: 'ThmanyahSans',
                            ),
                          ),
                        ),
                      ],
                      if (needsCode) ...[
                        const SizedBox(height: 26),
                        const Text(
                          'كود الاشتراك',
                          style: TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 13,
                            fontFamily: 'ThmanyahSans',
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _code,
                          enabled: !_checking,
                          textDirection: TextDirection.ltr,
                          autocorrect: false,
                          enableSuggestions: false,
                          maxLength: 15,
                          textCapitalization: TextCapitalization.characters,
                          decoration: InputDecoration(
                            hintText: 'أدخل كود الاشتراك',
                            helperText:
                                'مثال: MJ-ABCDE-12345 أو MJ-TRAIL-ABCDE',
                            helperMaxLines: 1,
                            filled: true,
                            fillColor: AppColors.surface,
                            counterText: '',
                            errorText: _error,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(AppRadius.md),
                              borderSide: BorderSide(color: AppColors.border),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(AppRadius.md),
                              borderSide: BorderSide(color: AppColors.border),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(AppRadius.md),
                              borderSide: const BorderSide(
                                color: AppColors.primary,
                              ),
                            ),
                          ),
                          onSubmitted: (_) => _redeem(),
                        ),
                      ],
                      const SizedBox(height: 22),
                      SizedBox(
                        height: 52,
                        child: ElevatedButton(
                          onPressed: action,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.primary,
                            foregroundColor: Colors.black,
                            disabledBackgroundColor: AppColors.surface,
                            shape: const StadiumBorder(),
                          ),
                          child: _checking
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.4,
                                  ),
                                )
                              : Text(
                                  actionLabel,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 15,
                                    fontFamily: 'ThmanyahSans',
                                  ),
                                ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextButton(
                        onPressed: _checking
                            ? null
                            : () => widget.onSignOut(context),
                        child: const Text(
                          'تسجيل الخروج',
                          style: TextStyle(
                            color: AppColors.textSecondary,
                            fontFamily: 'ThmanyahSans',
                          ),
                        ),
                      ),
                      if (_error != null && !needsCode) ...[
                        const SizedBox(height: 10),
                        Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Color(0xFFFF6B6B),
                            fontSize: 12.5,
                            height: 1.5,
                            fontFamily: 'ThmanyahSans',
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _startSession() async {
    if (_checking || !mounted) return;
    final user = _account.currentUser;
    if (user == null) {
      _lock(SubscriptionStatus.unavailable);
      return;
    }
    _update(() {
      _checking = true;
      _error = null;
    });
    final result = await _access.startSession(user);
    if (!mounted) return;
    _update(() {
      _checking = false;
      _needsSession = result.status == SubscriptionStatus.unavailable;
      _notice = result.otherDeviceSignedOut
          ? 'تم تسجيل الدخول على هذا الجهاز، وتم إخراج الجهاز الآخر من الحساب.'
          : null;
      _status = result.status;
    });
    if (result.status == SubscriptionStatus.unavailable) {
      _update(
        () => _error = 'تعذّر إنشاء جلسة آمنة. تحقق من الاتصال وحاول مجددًا.',
      );
      return;
    }
    await _verify();
  }

  void _redeem() {
    final code = _code.text.trim().toUpperCase();
    if (code.isEmpty) {
      _update(() => _error = 'أدخل كود الاشتراك.');
      return;
    }
    // Reject malformed codes locally: the server only accepts MJ-XXXXX-XXXXX,
    // and a client-side check saves a request (and part of its rate limit).
    if (!_codePattern.hasMatch(code)) {
      _update(() => _error = 'صيغة الكود غير صحيحة. المثال: MJ-ABCDE-12345.');
      return;
    }
    final next = _nextCodeAttemptAt;
    if (next != null && DateTime.now().isBefore(next)) {
      _update(() => _error = 'انتظر لحظات قبل إعادة المحاولة.');
      return;
    }
    _update(() => _error = null);
    unawaited(_verify(code: code));
  }
}

