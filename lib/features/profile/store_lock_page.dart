import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/services/store_license_guard.dart';

/// Blocking notice shown when the A7 store app is not installed.
///
/// Deliberately an alert, not a full marketing page: the only two things a
/// person can do here are read the reason and open the store.
class StoreLockPage extends StatefulWidget {
  const StoreLockPage({super.key, this.onRetry});

  /// Re-runs the licence check, for someone who installed the store app while
  /// this screen was open.
  final Future<void> Function()? onRetry;

  @override
  State<StoreLockPage> createState() => _StoreLockPageState();
}

class _StoreLockPageState extends State<StoreLockPage> {
  bool _busy = false;

  Future<void> _openStore() async {
    if (_busy) return;
    setState(() => _busy = true);
    final opened = await StoreLicenseGuard.openStore();
    if (!mounted) return;
    setState(() => _busy = false);
    if (!opened) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text(
            'تعذّر فتح المتجر — افتح الرابط يدوياً',
            style: TextStyle(fontFamily: 'ThmanyahSans'),
          ),
        ),
      );
    }
  }

  Future<void> _retry() async {
    if (_busy || widget.onRetry == null) return;
    setState(() => _busy = true);
    await widget.onRetry!();
    if (!mounted) return;
    setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                  border: Border.all(color: AppColors.border),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Seal
                    Container(
                      width: 58,
                      height: 58,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: AppColors.primary.withValues(alpha: 0.14),
                        border: Border.all(
                          color: AppColors.primary.withValues(alpha: 0.45),
                        ),
                      ),
                      child: const Icon(
                        CupertinoIcons.lock_shield_fill,
                        color: AppColors.primary,
                        size: 26,
                      ),
                    ),
                    const SizedBox(height: 18),

                    const Text(
                      'أنت غير مشترك بمتجر A7',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        fontFamily: 'ThmanyahSans',
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 10),

                    const Text(
                      'اشترك في المتجر ثم راجع التطبيق مرة أخرى.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 13.5,
                        height: 1.6,
                        fontFamily: 'ThmanyahSans',
                      ),
                    ),
                    const SizedBox(height: 22),

                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        onPressed: _busy ? null : _openStore,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.black,
                          elevation: 0,
                          shape: const StadiumBorder(),
                        ),
                        child: _busy
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.black,
                                ),
                              )
                            : const Text(
                                'المتجر',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.bold,
                                  fontFamily: 'ThmanyahSans',
                                ),
                              ),
                      ),
                    ),

                    if (widget.onRetry != null) ...[
                      const SizedBox(height: 10),
                      TextButton(
                        onPressed: _busy ? null : _retry,
                        child: const Text(
                          'تحقّق مرة أخرى',
                          style: TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 13,
                            fontFamily: 'ThmanyahSans',
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
