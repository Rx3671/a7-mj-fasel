import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/core/widgets/app_loader.dart';
import 'package:fasel_plus/core/widgets/tv_text_field.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/features/home/home_page.dart';
import 'package:fasel_plus/features/profile/avatar_picker_page.dart';
import 'package:fasel_plus/services/subscription_access.dart';
import 'package:fasel_plus/features/profile/subscription_activation_page.dart';
import 'package:fasel_plus/services/services.dart';

/// Native port of `faselplus.ac/signup`, matching its five wizard steps:
///
/// 1. name + last name + optional phone
/// 2. e-mail + password + optional parental PIN
/// 3. e-mail verification code (two API calls)
/// 4. license key + subscription confirmation + reCAPTCHA → `POST /api/register`
/// 5. done
///
/// reCAPTCHA is the only step plain HTTP cannot do, so it is solved inside a
/// small embedded WebView that loads the same page; the token it produces is
/// submitted with the native registration request.
class SignUpPage extends StatefulWidget {
  const SignUpPage({super.key});

  @override
  State<SignUpPage> createState() => _SignUpPageState();
}

class _SignUpPageState extends State<SignUpPage> {
  static final RegExp _emailPattern = RegExp(
    r'^[a-zA-Z0-9_\-.]+@[a-zA-Z0-9\-]+\.[a-zA-Z0-9\-.]+$',
  );

  /// One local step; the transport account is never part of sign-up.
  List<String> get _stepLabels => const ['البيانات'];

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

  // ── Step 3: OTP ──────────────────────────────────────────────────────────
  // ── Step 4: subscription ─────────────────────────────────────────────────
  // ── UI ───────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(CupertinoIcons.back, color: AppColors.textPrimary),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text(
          'إنشاء حساب',
          style: TextStyle(
            color: AppColors.textPrimary,
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
        centerTitle: true,
      ),
      body: SafeArea(
        child: GestureDetector(
          onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
          child: _step == 4
              ? _buildSuccess()
              : ListView(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
                  children: [
                    _buildProgress(),
                    const SizedBox(height: 24),
                    if (_error != null) _buildError(),
                    ...switch (_step) {
                      0 => _buildNamesStep(),
                      _ => _buildNamesStep(),
                    },
                  ],
                ),
        ),
      ),
    );
  }

  /// Wraps every field so Arabic input is always right-to-left.
  Widget _field(Widget child) {
    return Directionality(textDirection: TextDirection.rtl, child: child);
  }

  Widget _buildProgress() {
    return Column(
      children: [
        Row(
          children: [
            for (var i = 0; i < _stepLabels.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(
                child: Container(
                  height: 3,
                  decoration: BoxDecoration(
                    color: i <= _step ? AppColors.primary : AppColors.border,
                    borderRadius: BorderRadius.circular(AppRadius.xs),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (var i = 0; i < _stepLabels.length; i++)
              Text(
                _stepLabels[i],
                style: TextStyle(
                  color: i <= _step
                      ? AppColors.textSecondary
                      : AppColors.textMuted,
                  fontSize: 12,
                  fontWeight: i == _step ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
          ],
        ),
      ],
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
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Single step: the local account is only e-mail, profile name and password.
  List<Widget> _buildNamesStep() {
    return [
      const Text(
        'بياناتك',
        style: TextStyle(color: AppColors.textSecondary, fontSize: 14),
      ),
      const SizedBox(height: 20),
      _field(
        TVTextField(
          controller: _email,
          placeholder: 'البريد الإلكتروني',
          icon: CupertinoIcons.mail,
          keyboardType: TextInputType.emailAddress,
        ),
      ),
      const SizedBox(height: 12),
      _field(
        TVTextField(
          controller: _name,
          placeholder: 'اسم الملف الشخصي',
          icon: CupertinoIcons.person,
        ),
      ),
      const SizedBox(height: 12),
      _field(
        TVTextField(
          controller: _password,
          placeholder: 'كلمة المرور (8 أحرف على الأقل)',
          icon: CupertinoIcons.lock,
          obscureText: _obscurePassword,
          suffixIcon: GestureDetector(
            onTap: () => setState(() => _obscurePassword = !_obscurePassword),
            child: Icon(
              _obscurePassword ? CupertinoIcons.eye : CupertinoIcons.eye_slash,
              color: AppColors.textMuted,
              size: 20,
            ),
          ),
        ),
      ),
      const SizedBox(height: 28),
      _buildPrimaryButton(
        'إنشاء الحساب',
        _busy ? null : () => _validateAccountStep(),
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
              color: AppColors.primary,
              size: 56,
            ),
            const SizedBox(height: 16),
            const Text(
              'تم إنشاء الحساب',
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 18,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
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

  Widget _buildPrimaryButton(String label, VoidCallback? onTap) {
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: ElevatedButton(
        onPressed: onTap,
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.white,
          foregroundColor: Colors.black,
          disabledBackgroundColor: Colors.white.withValues(alpha: 0.08),
          disabledForegroundColor: AppColors.textMuted,
          shape: const StadiumBorder(),
          elevation: 0,
        ),
        child: _busy
            ? const AppLoader(size: 24, color: Colors.black)
            : Text(
                label,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  fontFamily: 'ThmanyahSans',
                  color: Colors.black,
                ),
              ),
      ),
    );
  }
}

/// Embedded reCAPTCHA solver: loads the website's signup page, lets the user
/// tick the checkbox, and returns the resulting `g-recaptcha-response` token.
