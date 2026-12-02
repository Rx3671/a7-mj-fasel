import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/services/cloud_account.dart';
import 'package:fasel_plus/services/local_account_store.dart';
import 'package:fasel_plus/services/subscription_access.dart';
import 'package:fasel_plus/core/utils/top_notification.dart';

class SubscriptionGate extends StatefulWidget {
  const SubscriptionGate({
    super.key,
    required this.content,
    required this.onSignOut,
  });

  final WidgetBuilder content;
  final Future<void> Function(BuildContext context) onSignOut;

  @override
  State<SubscriptionGate> createState() => _SubscriptionGateState();
}

class _SubscriptionGateState extends State<SubscriptionGate>
    with WidgetsBindingObserver {
  final _access = SubscriptionAccess();
  final _code = TextEditingController();
  SubscriptionStatus? _status;
  Timer? _heartbeat;
  Timer? _deadline;
  StreamSubscription<User?>? _authChanges;
  bool _checking = false;
  bool _active = false;
  bool _needsSession = false;
  bool _otherDeviceHandled = false;
  String? _error;
  String? _notice;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_observeAccount());
  }

  Future<void> _observeAccount() async {
    final cloud = CloudAccount.instance;
    if (!await cloud.init() || !mounted) {
      if (mounted) _lock(SubscriptionStatus.unavailable);
      return;
    }
    _authChanges = cloud.auth.authStateChanges().listen((user) {
      if (user == null) {
        _lock(SubscriptionStatus.unavailable);
      } else {
        unawaited(_verify());
      }
    });
  }

  void _lock(SubscriptionStatus status) {
    _heartbeat?.cancel();
    _deadline?.cancel();
    if (!mounted) return;
    final wasActive = _active;
    final route = ModalRoute.of(context);
    setState(() {
      _active = false;
      _status = status;
    });
    if (wasActive && route != null && !route.isCurrent && route.isActive) {
      Navigator.of(
        context,
      ).popUntil((candidate) => identical(candidate, route));
    }
  }

  Future<void> _verify({String? code}) async {
    if (_checking || !mounted) return;
    final cloud = CloudAccount.instance;
    final user = cloud.enabled ? cloud.auth.currentUser : null;
    if (user == null) {
      _lock(SubscriptionStatus.unavailable);
      return;
    }
    final elapsed = Stopwatch()..start();
    setState(() {
      _checking = true;
      _error = null;
      if (code != null) _needsSession = false;
    });

    final account = await LocalAccountStore.current();
    final sameAccount =
        account != null &&
        user.email?.trim().toLowerCase() == account.email.trim().toLowerCase();
    final hasSession = sameAccount && await _access.hasSession(user);
    final SubscriptionCheck check;
    if (!sameAccount) {
      check = const SubscriptionCheck(SubscriptionStatus.unavailable);
    } else if (code != null) {
      check = await _access.redeem(user, code);
    } else if (!hasSession) {
      check = await _access.startSession(user);
    } else {
      check = await _access.status(user);
    }
    if (!mounted) return;
    setState(() => _checking = false);
    if (cloud.auth.currentUser?.uid != user.uid) {
      _lock(SubscriptionStatus.unavailable);
      unawaited(_verify());
      return;
    }
    final remaining = check.validFor - elapsed.elapsed;
    if (check.status == SubscriptionStatus.required ||
        check.status == SubscriptionStatus.invalidCode ||
        check.status == SubscriptionStatus.active) {
      setState(() => _needsSession = false);
    } else if (!hasSession) {
      setState(() => _needsSession = true);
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
      setState(() {
        _active = true;
        _status = SubscriptionStatus.active;
      });
      _deadline?.cancel();
      _deadline = Timer(remaining, () {
        _lock(SubscriptionStatus.expired);
        unawaited(_verify());
      });
      _heartbeat?.cancel();
      if (remaining > const Duration(seconds: 15)) {
        _heartbeat = Timer.periodic(
          const Duration(seconds: 15),
          (_) => unawaited(_verify()),
        );
      }
      return;
    }
    if (check.status == SubscriptionStatus.invalidCode) {
      setState(() => _error = 'كود الاشتراك غير صالح أو سبق استخدامه.');
      return;
    }
    if (code != null && check.status == SubscriptionStatus.unavailable) {
      setState(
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

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_verify());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _heartbeat?.cancel();
    _deadline?.cancel();
    unawaited(_authChanges?.cancel());
    _code.dispose();
    _access.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_active) return widget.content(context);
    final expired = _status == SubscriptionStatus.expired;
    final needsCode =
        expired ||
        _status == SubscriptionStatus.required ||
        _status == SubscriptionStatus.invalidCode;
    return PopScope(
      canPop: false,
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: AlertDialog(
                    title: Text(
                      expired
                          ? 'انتهى الاشتراك'
                          : _status == SubscriptionStatus.invalidCode
                          ? 'كود الاشتراك غير صالح'
                          : 'تفعيل الاشتراك',
                    ),
                    content: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_notice != null) Text(_notice!),
                        Text(switch (_status) {
                          null => 'جارٍ التحقق من الاشتراك…',
                          SubscriptionStatus.expired =>
                            'أدخل كود التجديد لاستعادة الوصول إلى التطبيق.',
                          SubscriptionStatus.required =>
                            'هذا الحساب بلا اشتراك. أدخل كود الاشتراك للمتابعة.',
                          SubscriptionStatus.invalidCode =>
                            'أدخل كود اشتراك صحيحًا للمتابعة.',
                          SubscriptionStatus.otherDevice =>
                            'تم تسجيل خروج هذا الجهاز لأن الحساب فُعّل على جهاز آخر.',
                          _ =>
                            'تعذّر التحقق من الاشتراك. حاول مجددًا بعد التحقق من تسجيل الدخول والاتصال.',
                        }),
                        if (needsCode) ...[
                          const SizedBox(height: 16),
                          TextField(
                            controller: _code,
                            enabled: !_checking,
                            textDirection: TextDirection.ltr,
                            autocorrect: false,
                            enableSuggestions: false,
                            maxLength: 15,
                            decoration: InputDecoration(
                              hintText: 'MJ-XXXXX-XXXXX',
                              labelText: expired
                                  ? 'كود التجديد'
                                  : 'كود الاشتراك',
                              errorText: _error,
                              counterText: '',
                            ),
                            onSubmitted: (_) => _redeem(),
                          ),
                        ],
                        if (_error != null && !needsCode)
                          Text(
                            _error!,
                            style: const TextStyle(color: Colors.red),
                          ),
                        if (_checking) const LinearProgressIndicator(),
                      ],
                    ),
                    actions: [
                      TextButton(
                        onPressed: _checking
                            ? null
                            : () => widget.onSignOut(context),
                        child: const Text('تسجيل الخروج'),
                      ),
                      FilledButton(
                        onPressed: _checking
                            ? null
                            : _needsSession
                            ? _startSession
                            : needsCode
                            ? _redeem
                            : () => _verify(),
                        child: Text(
                          _needsSession
                              ? 'بدء جلسة آمنة'
                              : expired
                              ? 'جدّد الاشتراك'
                              : needsCode
                              ? 'تفعيل الاشتراك'
                              : _needsSession
                              ? 'بدء جلسة آمنة'
                              : 'إعادة التحقق',
                        ),
                      ),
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
    final cloud = CloudAccount.instance;
    final user = cloud.enabled ? cloud.auth.currentUser : null;
    if (user == null) {
      _lock(SubscriptionStatus.unavailable);
      return;
    }
    setState(() {
      _checking = true;
      _error = null;
    });
    final result = await _access.startSession(user);
    if (!mounted) return;
    setState(() {
      _checking = false;
      _needsSession = result.status == SubscriptionStatus.unavailable;
      _notice = result.otherDeviceSignedOut
          ? 'تم تسجيل الدخول على هذا الجهاز، وتم إخراج الجهاز الآخر من الحساب.'
          : null;
      _status = result.status;
    });
    if (result.status == SubscriptionStatus.unavailable) {
      setState(
        () => _error = 'تعذّر إنشاء جلسة آمنة. تحقق من الاتصال وحاول مجددًا.',
      );
      return;
    }
    await _verify();
  }

  void _redeem() {
    final code = _code.text.trim();
    if (code.isEmpty) {
      setState(() => _error = 'أدخل كود الاشتراك.');
      return;
    }
    unawaited(_verify(code: code));
  }
}
