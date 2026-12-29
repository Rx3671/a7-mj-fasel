import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/features/home/home_page.dart';
import 'package:fasel_plus/features/profile/login_page.dart';
import 'package:fasel_plus/services/cloud_account.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/services/subscription_access.dart';

/// Final sign-up step: activate the subscription.
///
/// Sign-up data is held as a pending local registration when this screen opens.
/// No Firebase identity is created until the viewer submits a subscription code;
/// the pending account stays locked until the server accepts the code.
class SubscriptionActivationPage extends StatefulWidget {
  const SubscriptionActivationPage({super.key});

  @override
  State<SubscriptionActivationPage> createState() =>
      _SubscriptionActivationPageState();
}

@visibleForTesting
bool isValidSubscriptionPurchaseUrl(String value) {
  final uri = Uri.tryParse(value.trim());
  return uri != null &&
      uri.scheme.toLowerCase() == 'https' &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty;
}

class _SubscriptionActivationPageState
    extends State<SubscriptionActivationPage> {
  static const String _purchaseUrl = String.fromEnvironment(
    'MJ_TV_SUBSCRIPTION_PURCHASE_URL',
  );
  final _code = TextEditingController();
  bool _busy = false;
  bool _bridgeRetryRequired = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _activate() async {
    if (_busy) return;
    final code = _code.text.trim().toUpperCase();
    if (code.isEmpty) {
      setState(() => _error = 'أدخل رمز الاشتراك للمتابعة.');
      return;
    }
    if (!SubscriptionAccess.validCodeFormat(code)) {
      setState(() => _error = 'صيغة الرمز غير صحيحة. تأكد من إدخاله كما وصلك.');
      return;
    }
    if (!SubscriptionAccess.configured) {
      await _openHome();
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });

    // Deferred cloud registration: the pending local account gets its
    // Firebase identity (and its Firestore document) only when a real
    // redemption is about to happen.
    final cloudReady =
        await LocalAccountStore.ensureCloudIdentityForPendingAccount();
    if (!cloudReady) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'تعذّر تجهيز الحساب. تحقق من الاتصال وحاول مجددًا.';
      });
      return;
    }
    final user = CloudAccount.instance.auth.currentUser;
    if (user == null) {
      setState(() {
        _busy = false;
        _error = 'تعذّر تأكيد الحساب. سجّل الدخول ثم أعد المحاولة.';
      });
      return;
    }

    SubscriptionCheck check;
    final access = SubscriptionAccess();
    try {
      check = await access
          .redeem(user, code)
          .timeout(const Duration(seconds: 12));
    } on Exception {
      check = const SubscriptionCheck(SubscriptionStatus.unavailable);
    } finally {
      access.close();
    }
    if (!mounted) return;
    setState(() => _busy = false);

    switch (check.status) {
      case SubscriptionStatus.active:
        await _openHome();
      case SubscriptionStatus.invalidCode:
        setState(() => _error = 'الرمز غير صالح أو سبق استخدامه.');
      case SubscriptionStatus.otherDevice:
        await _signOut(releaseSession: false);
      case SubscriptionStatus.expired:
        setState(() => _error = 'انتهت صلاحية هذا الرمز. استخدم رمزًا جديدًا.');
      default:
        setState(
          () => _error =
              'تعذّر التحقق من الرمز الآن. تحقّق من الاتصال وحاول مجددًا.',
        );
    }
  }

  Future<void> _openHome() async {
    if (_busy) return;
    setState(() => _busy = true);
    // The account becomes usable only after the server accepted the code.
    await LocalAccountStore.markActivated();
    // Registration succeeded earlier in _activate: the deferred password
    // holder is no longer needed once the account is activated.
    await LocalAccountStore.discardPendingAccountPassword();
    final account = await LocalAccountStore.current();
    if (!mounted) return;
    if (account == null) {
      setState(() => _busy = false);
      return;
    }
    // Complete the transport/profile bootstrap before content requests begin.
    final bridgeReady = await SilentSessionService.instance.run();
    if (!mounted) return;
    if (!bridgeReady) {
      setState(() {
        _busy = false;
        _bridgeRetryRequired = true;
        _error =
            'تعذّر الاتصال بخدمة المحتوى. يُرجى التحقق من اتصال الإنترنت ثم إعادة المحاولة.';
      });
      return;
    }
    setState(() => _busy = false);
    final service = FaselService();
    final profile = UserProfile(
      uuid: 'local',
      name: account.name,
      avatarUrl: account.avatarUrl,
    );
    service.auth.setCurrentProfile(profile);
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(
        builder: (_) => HomePage(service: service, profile: profile),
      ),
      (_) => false,
    );
  }

  Future<void> _purchaseSubscription() async {
    final rawUrl = _purchaseUrl.trim();
    if (!isValidSubscriptionPurchaseUrl(rawUrl)) {
      await _showPurchaseFailure(
        'رابط الشراء غير متاح حاليًا. يرجى التواصل مع المطور.',
      );
      return;
    }

    final uri = Uri.parse(rawUrl);
    try {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened) {
        await _showPurchaseFailure(
          'تعذّر فتح رابط الشراء. يرجى المحاولة مجددًا لاحقًا.',
        );
      }
    } catch (_) {
      await _showPurchaseFailure(
        'تعذّر فتح رابط الشراء. يرجى المحاولة مجددًا لاحقًا.',
      );
    }
  }

  Future<void> _showPurchaseFailure(String message) async {
    if (!mounted) return;
    await showCupertinoDialog<void>(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: const Text('تعذّر فتح صفحة الشراء'),
        content: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(message),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('حسنًا'),
          ),
        ],
      ),
    );
  }

  Future<void> _signOut({bool releaseSession = true}) async {
    await LocalAccountStore.signOut(releaseSession: releaseSession);
    if (!mounted) return;
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const LoginPage()),
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        elevation: 0,
        centerTitle: true,
        title: const Text(
          'تفعيل الاشتراك',
          style: TextStyle(
            fontFamily: 'ThmanyahSans',
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      body: Directionality(
        textDirection: TextDirection.rtl,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
          children: [
            _buildSteps(),
            const SizedBox(height: 28),
            const Text(
              'أكمل تفعيل حسابك',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 22,
                fontWeight: FontWeight.w800,
                fontFamily: 'ThmanyahSans',
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'أدخل رمز اشتراك صالحًا لتفعيل حسابك. '
              'لن تتمكن من استخدام التطبيق قبل التحقق من الرمز.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppColors.textSecondary,
                fontSize: 13.5,
                height: 1.6,
                fontFamily: 'ThmanyahSans',
              ),
            ),
            const SizedBox(height: 28),
            Text(
              'رمز الاشتراك',
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 13,
                fontFamily: 'ThmanyahSans',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _code,
              enabled: !_busy,
              textDirection: TextDirection.ltr,
              autocorrect: false,
              enableSuggestions: false,
              textCapitalization: TextCapitalization.characters,
              // New MJTV trial codes are 21 characters; legacy MJ codes are shorter.
              maxLength: 21,
              onSubmitted: (_) => _activate(),
              decoration: InputDecoration(
                hintText: 'أدخل رمز الاشتراك',
                filled: true,
                fillColor: AppColors.surface,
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
                  borderSide: const BorderSide(color: AppColors.primary),
                ),
                counterText: '',
              ),
            ),
            const SizedBox(height: 20),
            if (_error != null) ...[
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
              const SizedBox(height: 14),
            ],
            SizedBox(
              height: 52,
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _busy
                    ? null
                    : _bridgeRetryRequired
                    ? _openHome
                    : _activate,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.black,
                  disabledBackgroundColor: AppColors.surface,
                  shape: const StadiumBorder(),
                ),
                child: _busy
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.4),
                      )
                    : Text(
                        _bridgeRetryRequired
                            ? 'إعادة المحاولة'
                            : 'تفعيل الاشتراك',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                          fontFamily: 'ThmanyahSans',
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: _busy ? null : _purchaseSubscription,
              style: TextButton.styleFrom(foregroundColor: AppColors.primary),
              icon: const Icon(CupertinoIcons.cart, size: 18),
              label: const Text(
                'شراء اشتراك',
                style: TextStyle(fontFamily: 'ThmanyahSans'),
              ),
            ),
            const SizedBox(height: 4),
            TextButton(
              onPressed: _busy ? null : _signOut,
              child: const Text(
                'تسجيل الخروج',
                style: TextStyle(
                  color: AppColors.textSecondary,
                  fontFamily: 'ThmanyahSans',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSteps() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _stepDot('البيانات', done: true),
        _stepLine(),
        _stepDot('الملف الشخصي', done: true),
        _stepLine(),
        _stepDot('الاشتراك', active: true),
      ],
    );
  }

  Widget _stepDot(String label, {bool done = false, bool active = false}) {
    final color = active || done ? AppColors.primary : AppColors.border;
    return Column(
      children: [
        Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: done ? color : Colors.transparent,
            shape: BoxShape.circle,
            border: Border.all(color: color, width: 2),
          ),
          child: done
              ? const Icon(
                  CupertinoIcons.checkmark_alt,
                  size: 15,
                  color: Colors.black,
                )
              : active
              ? const Icon(
                  CupertinoIcons.chevron_forward,
                  size: 13,
                  color: AppColors.primary,
                )
              : null,
        ),
        const SizedBox(height: 6),
        Text(
          label,
          style: TextStyle(
            color: active ? AppColors.textPrimary : AppColors.textMuted,
            fontSize: 10.5,
            fontFamily: 'ThmanyahSans',
          ),
        ),
      ],
    );
  }

  Widget _stepLine() => Container(
    width: 34,
    height: 2,
    margin: const EdgeInsets.only(bottom: 18),
    color: AppColors.border,
  );
}
