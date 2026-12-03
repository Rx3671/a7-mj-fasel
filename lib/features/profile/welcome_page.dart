import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fasel_plus/core/theme/design_system.dart';

/// First-run introduction.
///
/// Shown once, before the auth gate. It states what the app holds, where that
/// data lives (device and account), and the four lists a viewer actually uses.
/// The wording stays plain and matches what the code does.
class WelcomePage extends StatelessWidget {
  const WelcomePage({super.key});

  /// Shared-preferences key recording that the introduction was completed.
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

  /// The four local lists, with the icon that represents each one elsewhere in
  /// the app (settings uses the same symbols).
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
      title: 'التحميلات',
      body: 'نزّل الحلقة أو الفيلم وشاهده بدون إنترنت.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              Expanded(
                child: Stack(
                  children: [
                    ListView(
                      padding: const EdgeInsets.fromLTRB(22, 14, 22, 64),
                      physics: const BouncingScrollPhysics(),
                      children: [
                        // Brand row
                        Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(9),
                              child: Image.asset(
                                'assets/images/icon.png',
                                width: 34,
                                height: 34,
                                fit: BoxFit.cover,
                              ),
                            ),
                            const SizedBox(width: 11),
                            const Text(
                              'MJ FASEL',
                              style: TextStyle(
                                color: Color(0xFFC7C7CC),
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.9,
                                fontFamily: 'ThmanyahSans',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 26),

                        // Title
                        Text.rich(
                          TextSpan(
                            children: [
                              const TextSpan(text: 'مكتبتك في مكانين:\n'),
                              TextSpan(
                                text: 'جهازك وحسابك.',
                                style: TextStyle(color: AppColors.primary),
                              ),
                            ],
                          ),
                          style: const TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 30,
                            fontWeight: FontWeight.w900,
                            height: 1.45,
                            fontFamily: 'ThmanyahSans',
                          ),
                        ),
                        const SizedBox(height: 12),

                        // Lead
                        const Text(
                          'كل ما تحفظه وتشاهده محفوظ على جهازك، ومحفوظ في حسابك '
                          'أيضًا. غيّر الجوال أو أعد تثبيت التطبيق، وتجد قائمتك '
                          'وموضع توقفك كما تركتها.',
                          style: TextStyle(
                            color: Color(0xFF9A9AA3),
                            fontSize: 13.8,
                            height: 1.95,
                            fontFamily: 'ThmanyahSans',
                          ),
                        ),
                        const SizedBox(height: 24),

                        // Where the data lives
                        Container(
                          padding: const EdgeInsets.fromLTRB(15, 15, 15, 14),
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: AppColors.border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const _DataRow(
                                title: 'على جهازك',
                                body:
                                    'تبقى قائمتك ومتابعتك على جهازك بعد إغلاق '
                                    'التطبيق.',
                              ),
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 14),
                                child: Divider(
                                  height: 1,
                                  thickness: 1,
                                  color: Color(0xFF23232B),
                                ),
                              ),
                              const _DataRow(
                                title: 'في حسابك',
                                body:
                                    'وتُحفظ نسخة في حسابك، فتعود إليها بعد إعادة '
                                    'التثبيت أو من جهاز آخر.',
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'إن انقطع الاتصال يبقى كل شيء على جهازك، ويتحدّث '
                                'الحساب لاحقًا.',
                                style: TextStyle(
                                  color: AppColors.textMuted,
                                  fontSize: 11,
                                  height: 1.75,
                                  fontFamily: 'ThmanyahSans',
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 30),

                        const Text(
                          'مميزات',
                          style: TextStyle(
                            color: Color(0xFF6B6B73),
                            fontSize: 11,
                            fontFamily: 'ThmanyahSans',
                          ),
                        ),
                        const SizedBox(height: 14),

                        // The four lists
                        ..._features.map(_buildFeature),
                      ],
                    ),
                    // Softens the last visible row into the fixed action bar.
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: IgnorePointer(
                        child: Container(
                          height: 56,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                AppColors.background.withValues(alpha: 0),
                                AppColors.background,
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Fixed bottom action
              Container(
                color: AppColors.background,
                padding: const EdgeInsets.fromLTRB(22, 10, 22, 0),
                child: SafeArea(
                  top: false,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'بعد هذه الشاشة: تسجيل الدخول أو إنشاء حساب. '
                        'المشاهدة المباشرة تحتاج اشتراكًا ساريًا.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Color(0xFF7C7C84),
                          fontSize: 11.5,
                          height: 1.65,
                          fontFamily: 'ThmanyahSans',
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        height: 52,
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed: () async {
                            await markSeen();
                            if (context.mounted) Navigator.of(context).pop();
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.primary,
                            foregroundColor: const Color(0xFF0B0B0C),
                            elevation: 0,
                            shape: const StadiumBorder(),
                          ),
                          child: const Text(
                            'متابعة',
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              fontFamily: 'ThmanyahSans',
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'المحتوى من فاصل',
                        style: TextStyle(
                          color: AppColors.textMuted.withValues(alpha: 0.9),
                          fontSize: 10.5,
                          fontFamily: 'ThmanyahSans',
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFeature(({IconData icon, String title, String body}) feature) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: const Color(0xFF17171C),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: const Color(0xFF262630)),
            ),
            child: Icon(feature.icon, size: 17, color: const Color(0xFFDCDCE1)),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  feature.title,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 13.2,
                    fontWeight: FontWeight.w700,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  feature.body,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12.3,
                    height: 1.8,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One line inside the "device / account" card.
class _DataRow extends StatelessWidget {
  const _DataRow({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontSize: 13.2,
            fontWeight: FontWeight.w700,
            fontFamily: 'ThmanyahSans',
          ),
        ),
        const SizedBox(height: 5),
        Text(
          body,
          style: const TextStyle(
            color: AppColors.textSecondary,
            fontSize: 12.3,
            height: 1.85,
            fontFamily: 'ThmanyahSans',
          ),
        ),
      ],
    );
  }
}
