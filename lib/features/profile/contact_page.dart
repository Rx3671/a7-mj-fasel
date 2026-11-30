import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';


import 'package:fasel_plus/core/constants/app_constants.dart';
import 'package:fasel_plus/core/widgets/app_back_button.dart';
import 'package:fasel_plus/core/widgets/tv_focusable.dart';

class ContactPage extends StatelessWidget {
  const ContactPage({super.key});

  Future<void> _launchUrl(String url) async {
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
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
          title: Text(
            'تواصل معنا',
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
              child: Container(
                constraints: const BoxConstraints(
                  maxWidth: 800,
                ), // Group cards together in the center
                child: Wrap(
                  spacing: AppSizes.paddingMedium,
                  runSpacing: AppSizes.paddingMedium,
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _buildSocialCard(
                      context: context,
                      title: 'تليقرام',
                      subtitle: '@faselpluss',
                      iconWidget: Icon(
                        CupertinoIcons.paperplane_fill,
                        color: const Color(0xFF0088cc),
                        size: MediaQuery.of(context).size.width < 600 ? 22 : 28,
                      ),
                      color: const Color(0xFF0088cc),
                      url: 'https://t.me/faselclub',
                    ),
                    _buildSocialCard(
                      context: context,
                      title: 'إكس (تويتر)',
                      subtitle: '@FaselPlusHD',
                      iconWidget: CustomPaint(
                        size: Size.square(
                          MediaQuery.of(context).size.width < 600 ? 18 : 24,
                        ),
                        painter: const _XMarkPainter(),
                      ),
                      color: Colors.white,
                      url: 'https://x.com/FaselPlusHD',
                    ),
                    _buildSocialCard(
                      context: context,
                      title: 'إنستقرام',
                      subtitle: '@faselplushd',
                      iconWidget: CustomPaint(
                        size: Size.square(
                          MediaQuery.of(context).size.width < 600 ? 24 : 30,
                        ),
                        painter: const _InstagramMarkPainter(),
                      ),
                      color: const Color(0xFFE1306C),
                      url: 'https://www.instagram.com/faselplushd',
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSocialCard({
    required BuildContext context,
    required String title,
    required String subtitle,
    required Widget iconWidget,
    required Color color,
    required String url,
  }) {
    final bool isSmall = MediaQuery.of(context).size.width < 600;
    // Dynamic width: fills a portion of the screen on mobile or fixed on tablet
    final double cardWidth = AppSizes.responsive(
      context,
      (MediaQuery.of(context).size.width - 64),
      280,
    );

    return TVFocusable(
      onPressed: () => _launchUrl(url),
      borderRadius: BorderRadius.circular(AppSizes.radiusMedium),
      child: Container(
        width: cardWidth.clamp(200, 320), // Wider for horizontal strip look
        padding: EdgeInsets.symmetric(
          horizontal: isSmall ? AppSizes.paddingSmall : AppSizes.paddingMedium,
          vertical: isSmall ? AppSizes.paddingSmall : AppSizes.paddingMedium,
        ),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppSizes.radiusMedium),
          border: Border.all(color: Colors.white10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              padding: EdgeInsets.all(isSmall ? 8 : 12),
              width: isSmall ? 44 : 54,
              height: isSmall ? 44 : 54,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: iconWidget,
            ),
            SizedBox(
              width: isSmall ? AppSizes.paddingSmall : AppSizes.paddingMedium,
            ),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: isSmall ? 14 : 16,
                      fontWeight: FontWeight.bold,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      color: AppColors.onSurfaceSecondary,
                      fontSize: isSmall ? 10 : 12,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textDirection: TextDirection.ltr,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}


/// Draws the X mark with two crossing strokes.
///
/// Painted instead of fetched: the Wikimedia SVG returned 400/403 at random, and
/// a broken brand glyph is worse than no glyph. This has no network dependency.
class _XMarkPainter extends CustomPainter {
  const _XMarkPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white
      ..strokeWidth = size.width * 0.16
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(size.width * 0.12, size.height * 0.12),
      Offset(size.width * 0.88, size.height * 0.88),
      paint,
    );
    canvas.drawLine(
      Offset(size.width * 0.88, size.height * 0.12),
      Offset(size.width * 0.12, size.height * 0.88),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Draws the Instagram mark: rounded square, lens circle, flash dot.
class _InstagramMarkPainter extends CustomPainter {
  const _InstagramMarkPainter();

  static const Color _brand = Color(0xFFE1306C);

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.085;
    final outline = Paint()
      ..color = _brand
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;

    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(stroke / 2, stroke / 2, size.width - stroke,
          size.height - stroke),
      Radius.circular(size.width * 0.28),
    );
    canvas.drawRRect(rect, outline);

    canvas.drawCircle(
      Offset(size.width / 2, size.height / 2),
      size.width * 0.24,
      outline,
    );

    canvas.drawCircle(
      Offset(size.width * 0.76, size.height * 0.24),
      size.width * 0.045,
      Paint()..color = _brand,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
