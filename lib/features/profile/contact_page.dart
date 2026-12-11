import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:fasel_plus/core/constants/app_constants.dart';
import 'package:fasel_plus/core/widgets/app_back_button.dart';
import 'package:fasel_plus/core/widgets/tv_focusable.dart';

class ContactPage extends StatelessWidget {
  const ContactPage({super.key});

  static const String supportUrl = 'https://t.me/pzll0';

  Future<void> _openSupport(BuildContext context) async {
    try {
      if (await launchUrl(
        Uri.parse(supportUrl),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {
      // Report a usable error below when no external handler is available.
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('تعذّر فتح تلغرام على هذا الجهاز')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.background,
          automaticallyImplyLeading: false,
          elevation: 0,
          title: const Text('فريق الدعم'),
          centerTitle: true,
          leading: const AppBackButton(),
        ),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSizes.paddingLarge),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 500),
                child: TVFocusable(
                  onPressed: () => _openSupport(context),
                  borderRadius: BorderRadius.circular(AppSizes.radiusLarge),
                  child: Container(
                    padding: const EdgeInsets.all(AppSizes.paddingLarge),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(AppSizes.radiusLarge),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: const Row(
                      children: [
                        Icon(
                          CupertinoIcons.paperplane_fill,
                          color: AppColors.primary,
                          size: 28,
                        ),
                        SizedBox(width: AppSizes.paddingMedium),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'تواصل مع فريق دعم MJ TV',
                                style: TextStyle(
                                  color: AppColors.textPrimary,
                                  fontSize: 17,
                                  fontFamily: 'ThmanyahSans',
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              SizedBox(height: 6),
                              Text(
                                '@pzll0 · تلغرام',
                                textDirection: TextDirection.ltr,
                                style: TextStyle(
                                  color: AppColors.textSecondary,
                                  fontSize: 14,
                                  fontFamily: 'ThmanyahSans',
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          CupertinoIcons.arrow_up_right,
                          color: AppColors.textSecondary,
                          size: 18,
                        ),
                      ],
                    ),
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
