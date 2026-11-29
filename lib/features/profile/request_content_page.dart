import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';


import 'package:fasel_plus/core/constants/app_constants.dart';
import 'package:fasel_plus/core/widgets/app_back_button.dart';
import 'package:fasel_plus/core/widgets/tv_focusable.dart';

class RequestContentPage extends StatelessWidget {
  const RequestContentPage({super.key});

  Future<void> _launchUrl(String url) async {
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool isSmall = MediaQuery.of(context).size.width < 600;
    // Dynamic width: fills screen on mobile or fixed on tablet
    final double cardWidth = AppSizes.responsive(
      context,
      MediaQuery.of(context).size.width - 40,
      500,
    );

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.background,
          automaticallyImplyLeading: false,
          elevation: 0,
          title: Text(
            'طلب مسلسل أو فيلم',
            style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.bold,
              fontSize: 20,
            ),
          ),
          centerTitle: true,
          leading: const AppBackButton(),
        ),
        body: Center(
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.all(AppSizes.paddingLarge),
            child: Center(
              child: TVFocusable(
                onPressed: () => _launchUrl('https://t.me/faselclub'),
                borderRadius: BorderRadius.circular(AppSizes.radiusLarge),
                child: Container(
                  width: cardWidth.clamp(300, 500),
                  padding: EdgeInsets.symmetric(
                    horizontal: isSmall
                        ? AppSizes.paddingLarge
                        : AppSizes.paddingXLarge,
                    vertical: isSmall
                        ? AppSizes.paddingLarge
                        : AppSizes.paddingXLarge * 1.2,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(AppSizes.radiusLarge),
                    border: Border.all(color: Colors.white10),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Container(
                        padding: EdgeInsets.all(isSmall ? 16 : 24),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0088cc).withValues(alpha: 0.1),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          CupertinoIcons.plus_app_fill,
                          color: const Color(0xFF0088cc),
                          size: isSmall ? 48 : 60,
                        ),
                      ),
                      const SizedBox(height: AppSizes.paddingLarge),
                      Text(
                        'هل تبحث عن عمل محدد؟',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: isSmall ? 18 : 22,
                          fontWeight: FontWeight.bold,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: AppSizes.paddingMedium),
                      Text(
                        'نسعد بتلبية طلباتكم! يمكنك طلب أي فيلم أو مسلسل غير متوفر لدينا عبر قروب التيليجرام الرسمي وسنقوم بتوفيره في أسرع وقت ممكن.',
                        style: TextStyle(
                          color: AppColors.onSurfaceSecondary,
                          fontSize: isSmall ? 13 : 16,
                          height: 1.6,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: AppSizes.paddingXLarge),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          vertical: AppSizes.paddingMedium,
                          horizontal: AppSizes.paddingLarge,
                        ),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFF0088cc), Color(0xFF005580)],
                          ),
                          borderRadius: BorderRadius.circular(
                            AppSizes.radiusMedium,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(
                                0xFF0088cc,
                              ).withValues(alpha: 0.3),
                              blurRadius: 15,
                              offset: const Offset(0, 5),
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              CupertinoIcons.paperplane_fill,
                              color: Colors.white,
                              size: 20,
                            ),
                            const SizedBox(width: AppSizes.paddingSmall),
                            Text(
                              'تقديم طلب عبر تيليجرام',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: isSmall ? 14 : 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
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

