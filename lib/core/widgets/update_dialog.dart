import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/services/update_service.dart';

/// Shows the "new version available" message used by both the automatic
/// launch/resume check and the manual settings button.
///
/// Message only: no button opens a website or a link, per the product rule.
/// A forced update cannot be skipped — the dialog ignores barrier taps and
/// the back button, and the automatic check re-shows it on every launch and
/// resume until the build catches up.
Future<void> showAppUpdateDialog(
  BuildContext context,
  AppUpdateInfo update,
) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: !update.forced,
    builder: (context) => PopScope(
      canPop: !update.forced,
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Dialog(
          backgroundColor: const Color(0xFF1C1C1E),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(28),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(28, 30, 28, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Icon(
                  update.forced
                      ? CupertinoIcons.exclamationmark_triangle_fill
                      : CupertinoIcons.arrow_down_circle_fill,
                  color: update.forced
                      ? Colors.orangeAccent
                      : AppColors.primary,
                  size: 44,
                ),
                const SizedBox(height: 14),
                Text(
                  update.forced ? 'تحديث مطلوب' : 'يتوفر تحديث جديد',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 21,
                    fontWeight: FontWeight.bold,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'الإصدار ${update.version}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
                if (update.forced) ...[
                  const SizedBox(height: 6),
                  const Text(
                    'هذا التحديث مطلوب ولا يمكن تجاهله.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.orangeAccent,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      fontFamily: 'ThmanyahSans',
                    ),
                  ),
                ],
                if (update.notes != null &&
                    update.notes!.trim().isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    update.notes!.trim(),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white54,
                      fontSize: 12.5,
                      height: 1.5,
                      fontFamily: 'ThmanyahSans',
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text(
                      'حسناً',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        fontFamily: 'ThmanyahSans',
                      ),
                    ),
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
