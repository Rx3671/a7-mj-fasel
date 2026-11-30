import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/services/update_service.dart';

/// Shows the "new version available" dialog used by both the automatic
/// launch/resume check and the manual settings button.
///
/// «تحديث الآن» opens [AppUpdateInfo.updateUrl] externally (falling back to
/// the manifest host when the manifest carries no URL). «لاحقاً» dismisses.
Future<void> showAppUpdateDialog(
  BuildContext context,
  AppUpdateInfo update,
) async {
  await showDialog<void>(
    context: context,
    builder: (context) => Directionality(
      textDirection: TextDirection.rtl,
      child: Dialog(
        backgroundColor: const Color(0xFF1C1C1E),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 30, 28, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Icon(
                CupertinoIcons.arrow_down_circle_fill,
                color: AppColors.primary,
                size: 44,
              ),
              const SizedBox(height: 14),
              const Text(
                'يتوفر تحديث جديد',
                textAlign: TextAlign.center,
                style: TextStyle(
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
              if (update.notes != null && update.notes!.trim().isNotEmpty) ...[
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
                  onPressed: () async {
                    final uri = Uri.parse(
                      update.updateUrl ?? UpdateService.manifestUrl,
                    );
                    try {
                      await launchUrl(
                        uri,
                        mode: LaunchMode.externalApplication,
                      );
                    } catch (_) {
                      // Unsupported URL on this device; close either way.
                    }
                    Navigator.of(context).pop();
                  },
                  child: const Text(
                    'تحديث الآن',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      fontFamily: 'ThmanyahSans',
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text(
                  'لاحقاً',
                  style: TextStyle(
                    color: Colors.white60,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
