import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fasel_plus/core/theme/design_system.dart';

/// First-run introduction.
///
/// Shown once, before the auth gate, so a new install learns two things the app
/// never stated: what it does, and that everything is stored on this device
/// while the backend is still local.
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

  static const List<({IconData icon, String title, String body})> _features = [
    (
      icon: CupertinoIcons.play_rectangle,
      title: 'مكتبتك في مكان واحد',
      body: 'أفلام ومسلسلات وأنمي وبرامج، بجودات تختار منها ما يناسب اتصالك.',
    ),
    (
      icon: CupertinoIcons.search,
      title: 'ابحث باسم العمل',
      body: 'اكتب الاسم كما تعرفه؛ يدعم الفواصل مثل النقطتين والشرطة.',
    ),
    (
      icon: CupertinoIcons.gobackward,
      title: 'أكمل من حيث توقفت',
      body: 'زر «أكمل الحلقة» يعيدك إلى الحلقة نفسها والثانية التي توقفت عندها.',
    ),
    (
      icon: CupertinoIcons.bookmark,
      title: 'قائمتي',
      body: 'احفظ ما تريد مشاهدته لاحقًا وارجع إليه بسرعة.',
    ),
    (
      icon: CupertinoIcons.device_phone_portrait,
      title: 'حسابك واشتراكك',
      body: 'حساب واحد يفعّل التطبيق ويحفظ قائمتك ومتابعتك؛ فتجده كما تركته.',
    ),
    (
      icon: CupertinoIcons.lock_shield,
      title: 'نسخة احتياطية على جهازك',
      body: 'بياناتك محفوظة على جهازك، ويمكنك إنشاء نسخة مشفّرة واستعادتها متى شئت.',
    ),
    (
      icon: CupertinoIcons.cloud_download,
      title: 'التحميلات قيد التطوير',
      body: 'نعمل على تنزيل الحلقات والأفلام للمشاهدة دون اتصال.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(24, 32, 24, 12),
                  physics: const BouncingScrollPhysics(),
                  children: [
                    // Masthead
                    Center(
                      child: Container(
                        width: 64,
                        height: 64,
                        decoration: BoxDecoration(
                          color: AppColors.primary.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(AppRadius.lg),
                          border: Border.all(
                            color: AppColors.primary.withValues(alpha: 0.40),
                          ),
                        ),
                        child: const Icon(
                          CupertinoIcons.tv,
                          color: AppColors.primary,
                          size: 30,
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    const Text(
                      'أهلاً بك في MJ FASEL',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        fontFamily: 'ThmanyahSans',
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'مكتبتك الشخصية لمشاهدة الأفلام والمسلسلات والأنمي، '
                      'بحساب واحد ومتابعة دقيقة من حيث توقفت.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 13.5,
                        fontFamily: 'ThmanyahSans',
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            CupertinoIcons.link,
                            size: 13,
                            color: AppColors.primary,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'مصدر المحتوى: فاصل (Fasel)',
                              style: TextStyle(
                                color: AppColors.textSecondary,
                                fontSize: 11.5,
                                fontFamily: 'ThmanyahSans',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 28),

                    // Features
                    ..._features.map(_buildFeature),
                    const SizedBox(height: 8),

                    // Storage notice — the point the brief asked for.
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                CupertinoIcons.lock_shield,
                                size: 16,
                                color: AppColors.primary,
                              ),
                              const SizedBox(width: 8),
                              const Expanded(
                                child: Text(
                                  'بياناتك معك دائمًا',
                                  style: TextStyle(
                                    color: AppColors.textPrimary,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    fontFamily: 'ThmanyahSans',
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'قائمتك ومتابعة المشاهدة محفوظة على جهازك، ويمكنك '
                            'إنشاء نسخة احتياطية مشفّرة واستعادتها متى شئت.',
                            style: TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 12.5,
                              height: 1.6,
                              fontFamily: 'ThmanyahSans',
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'وعند تسجيل الدخول تبقى بياناتك مرتبطة بحسابك نفسه.',
                            style: TextStyle(
                              color: AppColors.primaryMuted.withValues(
                                alpha: 0.95,
                              ),
                              fontSize: 12.5,
                              height: 1.6,
                              fontFamily: 'ThmanyahSans',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              // Action
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
                child: SizedBox(
                  height: 50,
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () async {
                      await markSeen();
                      if (context.mounted) Navigator.of(context).pop();
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.black,
                      elevation: 0,
                      shape: const StadiumBorder(),
                    ),
                    child: const Text(
                      'ابدأ المشاهدة',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.bold,
                        fontFamily: 'ThmanyahSans',
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFeature(
    ({IconData icon, String title, String body}) feature,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: AppColors.surfaceElevated,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(feature.icon, size: 17, color: AppColors.textPrimary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  feature.title,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  feature.body,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12.5,
                    height: 1.55,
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


