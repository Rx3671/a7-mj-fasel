import 'dart:io' show Platform;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:fasel_plus/features/profile/widgets/auth_screen_shell.dart';
import 'package:fasel_plus/core/theme/design_system.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final appFont = FontLoader('ThmanyahSans')
      ..addFont(
        rootBundle.load('assets/fonts/thmanyah_sans/thmanyahsans-Regular.otf'),
      );
    await appFont.load();
    final cupertinoFont = FontLoader('packages/cupertino_icons/CupertinoIcons')
      ..addFont(
        rootBundle.load('packages/cupertino_icons/assets/CupertinoIcons.ttf'),
      );
    await cupertinoFont.load();
  });

  Future<void> setPhoneViewport(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('login auth shell renders brand, accessible fields and CTA', (
    tester,
  ) async {
    await setPhoneViewport(tester);
    final email = TextEditingController();
    final password = TextEditingController();
    addTearDown(email.dispose);
    addTearDown(password.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark().copyWith(
          textTheme: ThemeData.dark().textTheme.apply(
            fontFamily: 'ThmanyahSans',
          ),
        ),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: AuthScreenShell(
            allowBack: true,
            title: 'مرحبًا بعودتك',
            subtitle: 'سجّل الدخول لمتابعة ما تحب.',
            child: _LoginFixture(email: email, password: password),
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => precacheImage(
        const AssetImage('assets/images/icon.png'),
        tester.element(find.byType(AuthScreenShell)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('مرحبًا بعودتك'), findsOneWidget);
    expect(find.bySemanticsLabel('شعار MJ TV'), findsOneWidget);
    expect(find.text('البريد الإلكتروني'), findsOneWidget);
    expect(find.text('كلمة المرور'), findsOneWidget);
    expect(find.text('تسجيل الدخول'), findsOneWidget);
    expect(find.byTooltip('رجوع'), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.chevron_forward), findsOneWidget);
    expect(find.textContaining('Google'), findsNothing);
    expect(find.textContaining('Apple'), findsNothing);
    // Pixel baselines are generated on Windows; exact blur/font rasterization
    // is not stable across the macOS Codemagic runner. Keep semantic checks on
    // every host and perform the pixel comparison where its baseline matches.
    if (!Platform.isMacOS) {
      await expectLater(
        find.byType(AuthScreenShell),
        matchesGoldenFile('goldens/auth_login_shell.png'),
      );
    }
  });

  testWidgets('sign-up auth shell keeps account fields inside the mint panel', (
    tester,
  ) async {
    await setPhoneViewport(tester);
    final email = TextEditingController();
    final name = TextEditingController();
    final password = TextEditingController();
    addTearDown(email.dispose);
    addTearDown(name.dispose);
    addTearDown(password.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark().copyWith(
          textTheme: ThemeData.dark().textTheme.apply(
            fontFamily: 'ThmanyahSans',
          ),
        ),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: AuthScreenShell(
            allowBack: true,
            title: 'انضم إلى MJ TV',
            subtitle: 'أنشئ حسابًا لمتابعة ما تحب.',
            child: _SignUpFixture(email: email, name: name, password: password),
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => precacheImage(
        const AssetImage('assets/images/icon.png'),
        tester.element(find.byType(AuthScreenShell)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel('شعار MJ TV'), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.chevron_forward), findsOneWidget);
    expect(find.text('انضم إلى MJ TV'), findsOneWidget);
    expect(find.text('اسم الملف الشخصي'), findsOneWidget);
    expect(find.text('إنشاء الحساب'), findsOneWidget);
    if (!Platform.isMacOS) {
      await expectLater(
        find.byType(AuthScreenShell),
        matchesGoldenFile('goldens/auth_signup_shell.png'),
      );
    }
  });
}

class _LoginFixture extends StatelessWidget {
  const _LoginFixture({required this.email, required this.password});

  final TextEditingController email;
  final TextEditingController password;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        AuthTextField(
          controller: email,
          placeholder: 'البريد الإلكتروني',
          icon: CupertinoIcons.mail,
          keyboardType: TextInputType.emailAddress,
          textDirection: TextDirection.ltr,
        ),
        const SizedBox(height: 12),
        AuthTextField(
          controller: password,
          placeholder: 'كلمة المرور',
          icon: CupertinoIcons.lock,
          obscureText: true,
          textDirection: TextDirection.ltr,
        ),
        const SizedBox(height: 16),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: TextButton(
            onPressed: () {},
            style: TextButton.styleFrom(foregroundColor: AppColors.primary),
            child: const Text('نسيت كلمة المرور؟'),
          ),
        ),
        AuthPrimaryButton(label: 'تسجيل الدخول', onPressed: () {}),
        TextButton(
          onPressed: () {},
          style: TextButton.styleFrom(foregroundColor: AppColors.primary),
          child: const Text('ليس لديك حساب؟ إنشاء حساب'),
        ),
        const Divider(color: AppColors.border, height: 12),
        const Text(
          'تحتاج مساعدة؟ تواصل مع الدعم',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
        ),
        const SizedBox(height: 4),
        const Text(
          'بتسجيل الدخول، أنت توافق على شروط الاستخدام',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.textMuted, fontSize: 11),
        ),
      ],
    );
  }
}

class _SignUpFixture extends StatelessWidget {
  const _SignUpFixture({
    required this.email,
    required this.name,
    required this.password,
  });

  final TextEditingController email;
  final TextEditingController name;
  final TextEditingController password;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        AuthTextField(
          controller: email,
          placeholder: 'البريد الإلكتروني',
          icon: CupertinoIcons.mail,
          keyboardType: TextInputType.emailAddress,
          textDirection: TextDirection.ltr,
        ),
        const SizedBox(height: 12),
        AuthTextField(
          controller: name,
          placeholder: 'اسم الملف الشخصي',
          icon: CupertinoIcons.person,
        ),
        const SizedBox(height: 12),
        AuthTextField(
          controller: password,
          placeholder: 'كلمة المرور',
          icon: CupertinoIcons.lock,
          obscureText: true,
          textDirection: TextDirection.ltr,
        ),
        const SizedBox(height: 18),
        AuthPrimaryButton(label: 'إنشاء الحساب', onPressed: () {}),
        TextButton(
          onPressed: () {},
          style: TextButton.styleFrom(foregroundColor: AppColors.primary),
          child: const Text('لديك حساب؟ تسجيل الدخول'),
        ),
      ],
    );
  }
}
