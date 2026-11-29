import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:fasel_plus/core/theme/design_system.dart';

/// Shown when the device has no working network.
///
/// Written to answer three questions in order: what happened, what to check, and
/// what to do next. The retry action is always available — the previous version
/// swapped between a button and a spinner depending on the caller, so a person
/// could be left with no way forward.
class OfflinePage extends StatelessWidget {
  const OfflinePage({super.key, this.onRetry});

  /// Manual retry. When the caller has no retry path the button is hidden and
  /// the page explains that it will reconnect on its own.
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final title = MediaQuery.sizeOf(context).width < 380 ? 20.0 : 23.0;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Icon plate
                  Container(
                    width: 96,
                    height: 96,
                    decoration: BoxDecoration(
                      color: AppColors.surfaceElevated,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: AppColors.primary.withValues(alpha: 0.35),
                      ),
                    ),
                    child: const Icon(
                      CupertinoIcons.wifi_slash,
                      size: 42,
                      color: AppColors.primary,
                    ),
                  ),
                  const SizedBox(height: 26),

                  Text(
                    'لا يوجد اتصال بالإنترنت',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: title,
                      fontWeight: FontWeight.w700,
                      fontFamily: 'ThmanyahSans',
                      height: 1.3,
                    ),
                  ),
                  const SizedBox(height: 10),

                  Text(
                    'افصل وضع الطيران، ثم تحقّق من شبكة Wi-Fi أو بيانات الجوال '
                    'وأعد المحاولة.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 14.5,
                      fontFamily: 'ThmanyahSans',
                      height: 1.6,
                    ),
                  ),
                  const SizedBox(height: 28),

                  // Steps to restore the connection. Deliberately no "works
                  // offline" promises: playback and browsing both need the
                  // network, so claiming otherwise only misleads.
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 16,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: const [
                        _OfflineHint(
                          icon: CupertinoIcons.wifi,
                          text: 'تأكّد أن Wi-Fi أو بيانات الجوال مفعّلة',
                        ),
                        SizedBox(height: 12),
                        _OfflineHint(
                          icon: CupertinoIcons.arrow_clockwise,
                          text: 'أعد تشغيل الراوتر إذا استمر الانقطاع',
                        ),
                        SizedBox(height: 12),
                        _OfflineHint(
                          icon: CupertinoIcons.antenna_radiowaves_left_right,
                          text: 'بعض الشبكات تحجب الموقع — جرّب شبكة أخرى',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 28),

                  if (onRetry != null)
                    SizedBox(
                      height: 50,
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: onRetry,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.black,
                          elevation: 0,
                          shape: const StadiumBorder(),
                        ),
                        child: const Text(
                          'إعادة المحاولة',
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.bold,
                            fontFamily: 'ThmanyahSans',
                          ),
                        ),
                      ),
                    )
                  else
                    const Text(
                      'سيتم الاتصال تلقائياً عند عودة الشبكة',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 13,
                        fontFamily: 'ThmanyahSans',
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OfflineHint extends StatelessWidget {
  const _OfflineHint({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 17, color: AppColors.primaryMuted),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 13,
              fontFamily: 'ThmanyahSans',
              height: 1.4,
            ),
          ),
        ),
      ],
    );
  }
}
