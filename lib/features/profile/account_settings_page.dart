import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/core/utils/top_notification.dart';
import 'package:fasel_plus/core/widgets/tv_text_field.dart';
import 'package:fasel_plus/services/services.dart';

/// Account settings, entirely local.
///
/// Nothing here talks to faselplus.ac: the e-mail, the profile name, the avatar
/// and the password all live on the device. The transport account is invisible
/// and is never shown.
class AccountSettingsPage extends StatefulWidget {
  const AccountSettingsPage({super.key});

  @override
  State<AccountSettingsPage> createState() => _AccountSettingsPageState();
}

class _AccountSettingsPageState extends State<AccountSettingsPage> {
  LocalAccount? _account;
  bool _busy = false;

  final _email = TextEditingController();
  final _oldPassword = TextEditingController();
  final _newPassword = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _email.dispose();
    _oldPassword.dispose();
    _newPassword.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final account = await LocalAccountStore.current();
    if (!mounted) return;
    setState(() {
      _account = account;
      _email.text = account?.email ?? '';
    });
  }

  Future<bool> _verify(String password) async {
    final account = _account;
    if (account == null) return false;
    final error = await LocalAccountStore.signIn(
      email: account.email,
      password: password,
    );
    return error == null;
  }

  Future<void> _changePassword() async {
    if (_busy) return;
    if (_newPassword.text.length < 8) {
      _toast('كلمة المرور الجديدة يجب ألا تقل عن 8 أحرف', false);
      return;
    }
    setState(() => _busy = true);
    if (!await _verify(_oldPassword.text)) {
      if (!mounted) return;
      setState(() => _busy = false);
      _toast('كلمة المرور الحالية غير صحيحة', false);
      return;
    }
    final error = await LocalAccountStore.changePassword(_newPassword.text);
    if (!mounted) return;
    setState(() => _busy = false);
    if (error == null) {
      _oldPassword.clear();
      _newPassword.clear();
    }
    _toast(error ?? 'تم تغيير كلمة المرور', error == null);
  }

  void _toast(String message, bool ok) {
    TopNotification.show(
      context,
      title: ok ? 'تم' : 'تنبيه',
      message: message,
      type: ok ? NotificationType.success : NotificationType.error,
    );
  }

  @override
  Widget build(BuildContext context) {
    final account = _account;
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
        body: account == null
            ? const Center(
                child: Text(
                  'لا يوجد حساب محلي',
                  style: TextStyle(color: Colors.white54),
                ),
              )
            : ListView(
                padding: const EdgeInsets.all(24),
                children: [
                  _label('البريد الإلكتروني'),
                  TVTextField(
                    controller: _email,
                    placeholder: 'البريد الإلكتروني (ثابت)',
                    icon: CupertinoIcons.mail,
                    keyboardType: TextInputType.emailAddress,
                  ),
                  const SizedBox(height: 32),
                  _label('تغيير كلمة المرور'),
                  TVTextField(
                    controller: _oldPassword,
                    placeholder: 'كلمة المرور الحالية',
                    icon: CupertinoIcons.lock,
                    obscureText: true,
                  ),
                  const SizedBox(height: 12),
                  TVTextField(
                    controller: _newPassword,
                    placeholder: 'كلمة المرور الجديدة (8+)',
                    icon: CupertinoIcons.lock_rotation,
                    obscureText: true,
                  ),
                  const SizedBox(height: 20),
                  _primary('تغيير كلمة المرور', _changePassword),
                ],
              ),
      ),
    );
  }

  Widget _label(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text,
      style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
    ),
  );

  Widget _primary(String text, VoidCallback onTap) => SizedBox(
    height: 50,
    child: ElevatedButton(
      onPressed: _busy ? null : onTap,
      style: ElevatedButton.styleFrom(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.black,
        disabledBackgroundColor: AppColors.surface,
        shape: const StadiumBorder(),
      ),
      child: Text(
        text,
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
      ),
    ),
  );
}
