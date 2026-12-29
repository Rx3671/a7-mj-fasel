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
              errorBuilder: (_, _, _) => _buildErrorWidget(),
            )
          : _buildErrorWidget();
      if (borderRadius != null) {
        local = ClipRRect(borderRadius: borderRadius!, child: local);
      }
      return local;
    }

    Widget image = LayoutBuilder(
      builder: (context, constraints) {
        // Grid posters usually have no explicit width. Decode using their
        // actual bounded layout width at the device's pixel density, rounding
        // up so high-DPI screens never have to upscale a 2x bitmap.
        final boundedWidth = constraints.maxWidth;
        final displayWidth = boundedWidth.isFinite && boundedWidth > 0
            ? (width != null && width!.isFinite && width! > 0
                  ? (width! < boundedWidth ? width! : boundedWidth)
                  : boundedWidth)
            : width;
        final pixels =
            displayWidth != null && displayWidth.isFinite && displayWidth > 0
            ? (displayWidth * MediaQuery.devicePixelRatioOf(context)).ceil()
            : null;
        return CachedNetworkImage(
          imageUrl: imageUrl,
          httpHeaders: _shoofliveImageHeaders(imageUrl),
          fit: fit,
          alignment: alignment,
          width: width,
          height: height,
          memCacheWidth: pixels,
          useOldImageOnUrlChange: useOldImageOnUrlChange,
          errorListener: (dynamic exception) {
            // Suppress console spam for socket errors/CDN blocks
          },
          placeholder: (context, url) => placeholder ?? _buildPlaceholder(),
          errorWidget: (context, url, error) =>
              errorWidget ?? _buildErrorWidget(),
        );
      },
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

/// ShoofLive artwork may be hotlink-protected; send a same-origin referrer
/// without changing requests for other catalogue image providers.
Map<String, String>? _shoofliveImageHeaders(String imageUrl) {
  final uri = Uri.tryParse(imageUrl);
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;
  final host = uri.host.toLowerCase();
  final isShoofliveHost =
      host == 'shooflive.vip' ||
      host == 'shooflive.watch' ||
      host == 's1.shooflive.cyou' ||
      host.endsWith('.shooflive.cfd') ||
      host.endsWith('.shooflive.buzz') ||
      host.endsWith('.shooflive.cyou');
  if (!isShoofliveHost) return null;
  return {'Referer': '${uri.origin}/'};
}
