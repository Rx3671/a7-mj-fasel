/// URL normalization, cleaning, and ranking utilities.
///
/// Provides deterministic URL processing so that extraction results
/// are consistent regardless of how URLs are encoded in the source HTML.
library;

import '../models/media_source.dart';

abstract final class UrlUtils {
  /// Normalizes a raw URL extracted from HTML/JS:
  /// - Decodes HTML entities (&amp; → &)
  /// - Unescapes JS forward slashes (\/ → /)
  /// - Strips stray quotes
  /// - Trims whitespace
  static String normalize(String raw) {
    var url = raw
        .replaceAll('&amp;', '&')
        .replaceAll(r'\/', '/')
        .replaceAll('"', '')
        .replaceAll("'", '')
        .trim();

    // Handle protocol-relative URLs
    if (url.startsWith('//')) {
      url = 'https:$url';
    }

    return url;
  }

  /// Validates that [url] looks like a plausible media URL.
  static bool isValidMediaUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return false;
    if (uri.scheme != 'http' && uri.scheme != 'https') return false;
    return true;
  }

  /// Ranks a list of raw URL strings and returns the best one (or null).
  ///
  /// Priority order:
  /// 1. `master.m3u8` / `playlist.m3u8` (adaptive HLS)
  /// 2. Any `.m3u8` (single-bitrate HLS)
  /// 3. Any `.mp4` (progressive download)
  /// 4. First valid URL as fallback
  static String? rankAndSelect(List<String> rawUrls) {
    if (rawUrls.isEmpty) return null;

    final unique = rawUrls
        .map(normalize)
        .where(isValidMediaUrl)
        .toSet()
        .toList();

    if (unique.isEmpty) return null;

    // Tier 1: master/playlist HLS
    for (final url in unique) {
      if (url.contains('master.m3u8') || url.contains('playlist.m3u8')) {
        return url;
      }
    }
    // Tier 2: Any HLS
    for (final url in unique) {
      if (url.toLowerCase().contains('.m3u8')) return url;
    }
    // Tier 3: Any MP4
    for (final url in unique) {
      if (url.toLowerCase().contains('.mp4')) return url;
    }
    // Tier 4: First available
    return unique.first;
  }

  /// Converts a list of raw URLs into ranked [MediaSource] objects.
  static List<MediaSource> toRankedSources(List<String> rawUrls) {
    final unique = rawUrls
        .map(normalize)
        .where(isValidMediaUrl)
        .toSet()
        .toList();

    final sources = <MediaSource>[];
    for (final url in unique) {
      final type = MediaType.fromUrl(url);
      int priority = 0;
      if (url.contains('master.m3u8') || url.contains('playlist.m3u8')) {
        priority = 100;
      } else if (type == MediaType.hls) {
        priority = 80;
      } else if (type == MediaType.mp4) {
        priority = 60;
      } else if (type == MediaType.dash) {
        priority = 70;
      }

      // Boost for quality indicators in URL
      final lower = url.toLowerCase();
      if (lower.contains('1080')) priority += 10;
      if (lower.contains('720')) priority += 5;
      if (lower.contains('4k') || lower.contains('2160')) priority += 15;

      sources.add(MediaSource(
        url: url,
        type: type,
        quality: _inferQuality(url),
        priority: priority,
      ));
    }

    sources.sort((a, b) => b.priority.compareTo(a.priority));
    return sources;
  }

  /// Extracts a numeric ID from a URL path or query parameter.
  static String? extractId(String url) {
    if (url.isEmpty) return null;

    // Try ?p=123 or &p=123
    final pMatch = RegExp(r'[?&]p=(\d+)').firstMatch(url);
    if (pMatch != null) return pMatch.group(1);

    // Try last numeric segment in path
    final parts = url.split('/');
    for (var i = parts.length - 1; i >= 0; i--) {
      if (parts[i].isNotEmpty) {
        final numMatch = RegExp(r'^(\d+)$').firstMatch(parts[i]);
        if (numMatch != null) return numMatch.group(1);
      }
    }
    return null;
  }

  /// Infers quality label from URL path.
  static String? _inferQuality(String url) {
    final lower = url.toLowerCase();
    if (lower.contains('2160') || lower.contains('4k')) return '2160p';
    if (lower.contains('1080')) return '1080p';
    if (lower.contains('720')) return '720p';
    if (lower.contains('480')) return '480p';
    if (lower.contains('360')) return '360p';
    if (lower.contains('master.m3u8') || lower.contains('playlist.m3u8')) {
      return 'auto';
    }
    return null;
  }
}
