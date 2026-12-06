import 'dart:io';

import 'package:fasel_plus/core/utils/api_cache.dart';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:fasel_plus/core/widgets/app_loader.dart';
import 'package:cached_network_image/cached_network_image.dart';

class AppCachedImage extends StatelessWidget {
  final String imageUrl;
  final BoxFit fit;
  final Alignment alignment;
  final double? width;
  final double? height;
  final Widget? placeholder;
  final Widget? errorWidget;
  final BorderRadius? borderRadius;
  final bool useOldImageOnUrlChange;

  const AppCachedImage({
    super.key,
    required this.imageUrl,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.width,
    this.height,
    this.placeholder,
    this.errorWidget,
    this.borderRadius,
    this.useOldImageOnUrlChange = false,
  });

  /// True when [imageUrl] is a path on disk rather than a remote URL.
  bool get _isLocalFile =>
      !imageUrl.startsWith('http://') && !imageUrl.startsWith('https://');

  @override
  Widget build(BuildContext context) {
    if (imageUrl.isEmpty || !ApiCache.isCatalogueUrl(imageUrl)) {
      return _buildErrorWidget();
    }

    // A saved poster is served straight from disk: no request, no cache lookup.
    if (_isLocalFile) {
      final file = File(imageUrl);
      Widget local = file.existsSync()
          ? Image.file(
              file,
              fit: fit,
              alignment: alignment,
              width: width,
              height: height,
              gaplessPlayback: true,
              errorBuilder: (_, __, ___) => _buildErrorWidget(),
            )
          : _buildErrorWidget();
      if (borderRadius != null) {
        local = ClipRRect(borderRadius: borderRadius!, child: local);
      }
      return local;
    }

    Widget image = CachedNetworkImage(
      imageUrl: imageUrl,
      fit: fit,
      alignment: alignment,
      width: width,
      height: height,
      // Decode at display resolution (2x for screens) instead of full poster
      // size — big win on grid scrolling in decoded-image memory.
      // `width` may legitimately be `double.infinity` (backdrop fills), which
      // must not be rounded.
      memCacheWidth: (width != null && width!.isFinite && width! > 0)
          ? (width! * 2).round()
          : null,
      useOldImageOnUrlChange: useOldImageOnUrlChange,
      errorListener: (dynamic exception) {
        // Suppress console spam for socket errors/CDN blocks
      },
      placeholder: (context, url) => placeholder ?? _buildPlaceholder(),
      errorWidget: (context, url, error) => errorWidget ?? _buildErrorWidget(),
    );

    if (borderRadius != null) {
      image = ClipRRect(borderRadius: borderRadius!, child: image);
    }

    return image;
  }

  Widget _buildPlaceholder() {
    return Container(
      width: width,
      height: height,
      color: Colors.white.withValues(alpha: 0.05),
      child: const Center(child: AppLoader(size: AppLoader.small)),
    );
  }

  Widget _buildErrorWidget() {
    return Container(
      width: width,
      height: height,
      color: Colors.white.withValues(alpha: 0.05),
      child: const Center(
        child: Icon(CupertinoIcons.photo, color: Colors.white24, size: 32),
      ),
    );
  }
}
