import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/core/widgets/mj_fasel_logo.dart';

/// First-run introduction to the app's features and storage behavior.
class WelcomePage extends StatelessWidget {
  const WelcomePage({super.key});

  static const String seenKey = 'welcome_seen';

  static Future<bool> hasBeenSeen() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(seenKey) ?? false;
    } catch (_) {
      // A broken preference store must not trap the person on this screen.
      return true;
    }
  }

  static Future<void> markSeen() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(seenKey, true);
    } catch (_) {
      // Ignore: worst case the introduction shows once more.
    }
  }

  static const List<({IconData icon, String title, String body})> _features = [
    (
      icon: CupertinoIcons.bookmark,
      title: 'قائمتي',
      body: 'كل ما تحفظه لمشاهدته لاحقًا في مكان واحد.',
    ),
    (
      icon: CupertinoIcons.play_circle,
      title: 'متابعة المشاهدة',
      body: 'الحلقات التي بدأتها، مع الموضع الذي توقفت عنده.',
    ),
    (
      icon: CupertinoIcons.clock,
      title: 'سجل المشاهدة',
      body: 'يعرض ما شاهدته مؤخرًا ووقت كل مشاهدة.',
    ),
    (
      icon: CupertinoIcons.cloud_download,
      title: 'التنزيلات',
      body: 'نزّل الحلقات والأفلام لمشاهدتها دون اتصال بالإنترنت.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AppColors.background,
        bottomNavigationBar: const _WelcomeAction(),
        body: SafeArea(
          bottom: false,
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              padding: EdgeInsets.symmetric(
                horizontal: constraints.maxWidth < 400 ? 20 : 32,
                vertical: 24,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const MjFaselLogo(width: 128, markRadius: 8),
                      const SizedBox(height: 32),
                      const _WelcomeText(
                        'مميزات MJ TV',
                        size: 32,
                        emphasis: true,
                      ),
                      const SizedBox(height: 12),
                      const _WelcomeText(
                        'احفظ ما تريد مشاهدته، وتابع حلقاتك من حيث توقّفت.',
                        size: 15,
                        color: AppColors.textSecondary,
                      ),
                      const SizedBox(height: 32),
                      ..._features.map(
                        (feature) => _FeatureRow(
                          icon: feature.icon,
                          title: feature.title,
                          body: feature.body,
                        ),
                      ),
                      const SizedBox(height: 12),
                      const _WelcomeText(
                        'حفظ بياناتك',
                        size: 18,
                        emphasis: true,
                      ),
                      const SizedBox(height: 12),
                      const _StorageCard(),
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
}

class _WelcomeAction extends StatelessWidget {
  const _WelcomeAction();

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: AppColors.background,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: const _WelcomeText(
                  'بعد هذه الشاشة: تسجيل الدخول أو إنشاء حساب. '
                  'تتطلب المشاهدة اشتراكًا ساريًا.',
                  size: 12,
                  color: AppColors.textSecondary,
                  align: TextAlign.center,
                ),
              ),
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () async {
                      await WelcomePage.markSeen();
                      if (context.mounted) {
                        Navigator.of(context).pop();
                      }
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: AppColors.background,
                      elevation: 0,
                      minimumSize: const Size(0, 52),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const _WelcomeText(
                      'متابعة',
                      size: 16,
                      emphasis: true,
                      color: AppColors.background,
                      align: TextAlign.center,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              const _WelcomeText(
                'المحتوى من MJ TV',
                size: 12,
                color: AppColors.textSecondary,
                align: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StorageCard extends StatelessWidget {
  const _StorageCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _DataRow(
            title: 'على جهازك',
            body: 'تبقى قائمتك ومتابعتك على جهازك بعد إغلاق التطبيق.',
          ),
          Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Divider(height: 1, color: AppColors.border),
          ),
          _DataRow(
            title: 'في حسابك',
            body:
                'عند المزامنة، تُحفظ نسخة من بياناتك في حسابك لتتمكّن من استعادتها لاحقًا.',
          ),
          SizedBox(height: 16),
          _WelcomeText(
            'تظل بياناتك محفوظة محليًا عند انقطاع الاتصال. '
            'تتطلب المزامنة اتصالًا بالخدمة وتفعيلها.',
            size: 12,
            color: AppColors.textSecondary,
          ),
        ],
      ),
    );
  }
}

class _FeatureRow extends StatelessWidget {
  const _FeatureRow({
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Icon(icon, size: 18, color: AppColors.primary),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: _DataRow(title: title, body: body),
          ),
        ],
      ),
    );
  }
}

class _DataRow extends StatelessWidget {
  const _DataRow({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _WelcomeText(title, size: 15, emphasis: true),
        const SizedBox(height: 4),
        _WelcomeText(body, size: 14, color: AppColors.textSecondary),
      ],
    );
  }
}

class _WelcomeText extends StatelessWidget {
  const _WelcomeText(
    this.text, {
    required this.size,
    this.color = AppColors.textPrimary,
    this.emphasis = false,
    this.align,
  });

  final String text;
  final double size;
  final Color color;
  final bool emphasis;
  final TextAlign? align;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      textAlign: align,
      style: TextStyle(
        fontFamily: 'ThmanyahSans',
        fontSize: size,
        fontWeight: emphasis ? FontWeight.w500 : FontWeight.w400,
        height: 1.65,
        color: color,
      ),
    );
  }
}
