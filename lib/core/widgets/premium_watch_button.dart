import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/core/utils/top_notification.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/core/widgets/app_loader.dart';
import 'package:fasel_plus/core/extensions/layout_extension.dart';


/// [ +  |  مشاهدة الآن (الموسم 1 : الحلقة 1)  ▶ ]
class PremiumWatchButton extends StatefulWidget {
  final String contentUrl;
  final FaselService service;
  final UserProfile? profile;
  final VoidCallback onPlayTap;
  final String title;
  final String? subtitle;
  final String? contentType;
  final String? section;

  /// Poster of the series or film being saved.
  ///
  /// The watchlist keeps this URL so "قائمتي" can show the artwork, and the
  /// cached file path is stored beside it when the image is already on disk.
  final String? posterUrl;

  const PremiumWatchButton({
    super.key,
    required this.contentUrl,
    required this.service,
    required this.onPlayTap,
    required this.title,
    this.subtitle,
    this.profile,
    this.contentType,
    this.section,
    this.posterUrl,
  });

  @override
  State<PremiumWatchButton> createState() => _PremiumWatchButtonState();
}

class _PremiumWatchButtonState extends State<PremiumWatchButton> {
  bool _isWatchlistLoading = false;
  bool _isInWatchlist = false;

  @override
  void initState() {
    super.initState();
    _checkWatchlistStatus();
  }

  @override
  void didUpdateWidget(covariant PremiumWatchButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.contentUrl != oldWidget.contentUrl) {
      _checkWatchlistStatus();
    }
  }

  Future<void> _checkWatchlistStatus() async {
    final saved = await WatchlistStore.contains(widget.contentUrl);
    if (mounted) setState(() => _isInWatchlist = saved);
  }

  Future<void> _toggleWatchlist() async {
    setState(() => _isWatchlistLoading = true);

    final poster = widget.posterUrl ?? '';
    // Reuse an already-downloaded poster instead of re-fetching it later.
    String? posterPath;
    if (poster.isNotEmpty) {
      try {
        posterPath = await PosterCache.cachedPathFor(poster);
      } catch (_) {
        // The URL alone is enough; caching is an optimisation.
      }
    }

    final nowSaved = await WatchlistStore.toggle(
      contentUrl: widget.contentUrl,
      title: widget.title,
      imageUrl: poster.isEmpty ? null : poster,
      posterPath: posterPath,
      type: widget.contentType,
      section: widget.section,
    );

    if (mounted) {
      setState(() {
        _isWatchlistLoading = false;
        _isInWatchlist = nowSaved;
      });
      TopNotification.show(
        context,
        title: 'قائمتي',
        message: nowSaved ? 'تمت الإضافة إلى قائمتي' : 'تم الحذف من قائمتي',
        type: nowSaved ? NotificationType.success : NotificationType.info,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scaleFactor = context.scale;
    final buttonHeight = (38.0 * scaleFactor).clamp(38.0, 48.0);
    final sidePadding = (14.0 * scaleFactor).clamp(14.0, 20.0);
    final playIconSize = (13.0 * scaleFactor).clamp(13.0, 16.0);
    final favIconSize = (16.0 * scaleFactor).clamp(16.0, 20.0);
    final titleFontSize = (11.5 * scaleFactor).clamp(11.5, 14.0);
    final subtitleFontSize = (10.0 * scaleFactor).clamp(10.0, 12.0);
    final dividerHeight = (20.0 * scaleFactor).clamp(20.0, 26.0);

    return Container(
      height: buttonHeight,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(buttonHeight),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.15),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // ── Left Side: Play Button Content ──
          GestureDetector(
            onTap: widget.onPlayTap,
            behavior: HitTestBehavior.opaque,
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: sidePadding),
              height: double.infinity,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  // Play icon (Left side of content)
                  Icon(
                    CupertinoIcons.play_fill,
                    color: Colors.black,
                    size: playIconSize,
                  ),
                  SizedBox(width: (8.0 * scaleFactor).clamp(6.0, 12.0)),
                  // Text Column
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Align(
                        alignment: Alignment.center,
                        child: Text(
                          widget.title,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.black,
                            fontWeight: FontWeight.bold,
                            fontSize: titleFontSize,
                            height: 1.1,
                          ),
                        ),
                      ),
                      if (widget.subtitle != null &&
                          widget.subtitle!.isNotEmpty) ...[
                        const SizedBox(height: 1),
                        Align(
                          alignment: Alignment.center,
                          child: Text(
                            widget.subtitle!,
                            textAlign: TextAlign.center,
                            textDirection: TextDirection.rtl,
                            style: TextStyle(
                              color: Colors.black,
                              fontSize: subtitleFontSize,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),

          // ── Right Side: Watchlist Toggle Button (with vertical divider) ──
          if (widget.profile != null) ...[
            Container(
              width: 1.0,
              height: dividerHeight,
              color: Colors.black38,
            ),
            GestureDetector(
              onTap: _isWatchlistLoading ? null : _toggleWatchlist,
              behavior: HitTestBehavior.opaque,
              child: Container(
                padding: EdgeInsets.symmetric(horizontal: sidePadding),
                height: double.infinity,
                alignment: Alignment.center,
                child: _isWatchlistLoading
                    ? AppLoader(size: playIconSize, centered: false, color: Colors.black)
                    : Icon(
                        _isInWatchlist
                            ? CupertinoIcons.check_mark
                            : CupertinoIcons.plus,
                        color: _isInWatchlist ? Colors.green : Colors.black,
                        size: favIconSize,
                      ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
