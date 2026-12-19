import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/features/profile/widgets/auth_screen_shell.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/features/home/home_page.dart';
import 'package:fasel_plus/features/profile/avatar_picker_page.dart';
import 'package:fasel_plus/services/subscription_access.dart';
import 'package:fasel_plus/features/profile/subscription_activation_page.dart';
import 'package:fasel_plus/services/services.dart';

/// Creates the app's local viewer account and then follows the existing
/// subscription activation flow when that service is configured.
class SignUpPage extends StatefulWidget {
  const SignUpPage({super.key});

  @override
  State<SignUpPage> createState() => _SignUpPageState();
}

class _SignUpPageState extends State<SignUpPage> {
  static final RegExp _emailPattern = RegExp(
    r'^[a-zA-Z0-9_\-.]+@[a-zA-Z0-9\-]+\.[a-zA-Z0-9\-.]+$',
  );

  final _email = TextEditingController();
  final _name = TextEditingController();
  final _password = TextEditingController();

  /// 0 is the form, 4 is the success screen.
  int _step = 0;
  bool _busy = false;
  bool _obscurePassword = true;
  String? _error;

  @override
  void dispose() {
    for (final controller in [_email, _name, _password]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _goTo(int step) {
    setState(() {
      _step = step;
      _error = null;
    });
  }

  void _validateAccountStep() async {
    if (_busy) return;
    final email = _email.text.trim();

    if (!_emailPattern.hasMatch(email)) {
      setState(() => _error = 'أدخل بريداً إلكترونياً صحيحاً');
      return;
    }
    if (_password.text.length < 8) {
      setState(() => _error = 'كلمة المرور يجب ألا تقل عن 8 أحرف');
      return;
    }
    if (_name.text.trim().length < 2) {
      setState(
        () => _error = 'أدخل اسم الملف الشخصي المكوّن من حرفين على الأقل',
      );
      return;
    }

    // Taken before the avatar sheet: the sheet is an async hop too, and without
    // the lock a second tap during it queued a second create and a second push.
    setState(() {
      _busy = true;
      _error = null;
    });

    // Avatar + name step, then create the account with that choice.
    final choice = await Navigator.push<AvatarChoice>(
      context,
      MaterialPageRoute(
        builder: (_) => AvatarPickerPage(
          suggestedName: _name.text.trim().isEmpty
              ? LocalAccountStore.suggestedName(email)
              : _name.text.trim(),
        ),
      ),
    );
    if (!mounted) return;
    if (choice == null) {
      setState(() => _busy = false);
      return;
    }

    final error = await LocalAuthPath.signUp(
      email: email,
      password: _password.text,
      name: choice.name,
      avatarUrl: choice.avatarUrl,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
    if (error != null || !mounted) return;
    if (SubscriptionAccess.configured) {
      // Final sequential step: a dedicated activation page, not a dialog over
      // the home screen. The account is already created; this only activates it.
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const SubscriptionActivationPage()),
      );
    } else {
      _goTo(4);
    }
  }

  // ── UI ───────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final success = _step == 4;
    return AuthScreenShell(
      title: success ? 'تم إنشاء حسابك' : 'انضم إلى MJ TV',
      subtitle: success
          ? 'أصبح حسابك جاهزًا. ابدأ متابعة ما تحب.'
          : 'أنشئ حسابًا لمتابعة أفلامك ومسلسلاتك المفضلة.',
      allowBack: !success,
      onBack: () => Navigator.of(context).maybePop(_email.text.trim()),
      child: GestureDetector(
        onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (success)
              _buildSuccess()
            else ...[
              if (_error != null) _buildError(),
              ..._buildNamesStep(),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildError() {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.accent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: AppColors.accent.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          const Icon(
            CupertinoIcons.exclamationmark_circle,
            color: AppColors.accent,
            size: 18,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _error!,
              style: const TextStyle(color: Color(0xFF5A2930), fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  /// Single step: the local account is only e-mail, profile name and password.
  List<Widget> _buildNamesStep() {
    return [
      AuthTextField(
        controller: _email,
        placeholder: 'البريد الإلكتروني',
        icon: CupertinoIcons.mail,
        keyboardType: TextInputType.emailAddress,
        textDirection: TextDirection.ltr,
        autofillHints: const [AutofillHints.email, AutofillHints.username],
      ),
      const SizedBox(height: 12),
      AuthTextField(
        controller: _name,
        placeholder: 'اسم الملف الشخصي',
        icon: CupertinoIcons.person,
        textDirection: TextDirection.rtl,
        autofillHints: const [AutofillHints.name],
      ),
      const SizedBox(height: 12),
      AuthTextField(
        controller: _password,
        placeholder: 'كلمة المرور (8 أحرف على الأقل)',
        icon: CupertinoIcons.lock,
        obscureText: _obscurePassword,
        textDirection: TextDirection.ltr,
        textInputAction: TextInputAction.done,
        autofillHints: const [AutofillHints.newPassword],
        suffix: IconButton(
          tooltip: _obscurePassword ? 'إظهار كلمة المرور' : 'إخفاء كلمة المرور',
          onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
          icon: Icon(
            _obscurePassword ? CupertinoIcons.eye : CupertinoIcons.eye_slash,
            color: AppColors.textSecondary,
            size: 19,
          ),
        ),
      ),
      const SizedBox(height: 22),
      _buildPrimaryButton(
        'إنشاء الحساب',
        _busy ? null : () => _validateAccountStep(),
      ),
      const SizedBox(height: 8),
      TextButton(
        onPressed: _busy
            ? null
            : () => Navigator.of(context).maybePop(_email.text.trim()),
        style: TextButton.styleFrom(foregroundColor: AppColors.primary),
        child: const Text(
          'لديك حساب؟ تسجيل الدخول',
          style: TextStyle(
            fontFamily: 'ThmanyahSans',
            color: AppColors.primary,
          ),
        ),
      ),
    ];
  }

  Widget _buildSuccess() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              CupertinoIcons.checkmark_seal_fill,
              color: Color(0xFF298471),
              size: 56,
            ),
            const SizedBox(height: 16),
            Text(
              'اكتمل إعداد حسابك بنجاح.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 28),
            _buildPrimaryButton('بدء المشاهدة', _openHome),
          ],
        ),
      ),
    );
  }

  Future<void> _openHome() async {
    if (_busy) return;
    setState(() => _busy = true);
    final account = await LocalAccountStore.current();
    if (!mounted) return;
    if (account == null) {
      setState(() => _busy = false);
      return;
    }
    // Content requests must not race the transport login/profile selection.
    final bridgeReady = await SilentSessionService.instance.run();
    if (!mounted) return;
    if (!bridgeReady) {
      setState(() {
        _busy = false;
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

  Widget _buildPrimaryButton(String label, VoidCallback? onTap) =>
      AuthPrimaryButton(label: label, onPressed: onTap, busy: _busy);
}

/// Embedded reCAPTCHA solver: loads the website's signup page, lets the user
/// tick the checkbox, and returns the resulting `g-recaptcha-response` token.
