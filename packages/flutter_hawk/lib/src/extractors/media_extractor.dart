/// Generic media URL extractor.
///
/// Extracts media URLs (HLS, MP4, DASH) from HTML using a tiered
/// strategy: hd_btn elements → script blocks → direct URL regex.
library;

import '../models/media_source.dart';
import '../utils/pattern_library.dart';
import '../utils/url_utils.dart';
import 'base_extractor.dart';

class MediaExtractor implements BaseExtractor<List<MediaSource>> {
  const MediaExtractor();

  @override
  String get name => 'MediaExtractor';

  @override
  Future<List<MediaSource>> extract(String html) async {
    final sources = <MediaSource>[];

    // Strategy 1: Selected hd_btn (highest confidence for Fasel-like sites)
    sources.addAll(_extractFromHdButtons(html, selectedOnly: true));
    if (sources.isNotEmpty) return _deduplicate(sources);

    // Strategy 2: All hd_btn buttons
    sources.addAll(_extractFromHdButtons(html, selectedOnly: false));
    if (sources.isNotEmpty) return _deduplicate(sources);

    // Strategy 3: Media URLs inside script property assignments
    sources.addAll(_extractFromScriptProperties(html));
    if (sources.isNotEmpty) return _deduplicate(sources);

    // Strategy 4: Direct URL regex (broadest reach)
    sources.addAll(_extractDirectUrls(html));

    return _deduplicate(sources);
  }

  /// Extracts media URLs from `hd_btn` elements.
  List<MediaSource> _extractFromHdButtons(
    String html, {
    required bool selectedOnly,
  }) {
    final sources = <MediaSource>[];

    for (final match in PatternLibrary.hdBtnTag.allMatches(html)) {
      final tagRaw = match.group(0)!;

      final urlMatch = PatternLibrary.dataUrlAttr.firstMatch(tagRaw);
      if (urlMatch == null) continue;
      final url = urlMatch.group(1)!;

      if (selectedOnly) {
        final classMatch = PatternLibrary.classAttr.firstMatch(tagRaw);
        if (classMatch == null) continue;
        final classes = classMatch.group(1)!.toLowerCase();
        if (!classes.contains('selected') && !classes.contains('active')) {
          continue;
        }
      }

      // Extract quality label from tag text or class
      String? quality;
      final classMatch = PatternLibrary.classAttr.firstMatch(tagRaw);
      if (classMatch != null) {
        final classes = classMatch.group(1)!.toLowerCase();
        if (classes.contains('high') || classes.contains('1080')) {
          quality = '1080p';
        } else if (classes.contains('720')) {
          quality = '720p';
        } else if (classes.contains('480')) {
          quality = '480p';
        }
      }

      final cleanUrl = UrlUtils.normalize(url);
      if (UrlUtils.isValidMediaUrl(cleanUrl)) {
        sources.add(MediaSource(
          url: cleanUrl,
          type: MediaType.fromUrl(cleanUrl),
          quality: quality,
          priority: _priorityFor(cleanUrl, quality),
        ));
      }
    }

    return sources;
  }

  /// Extracts media URLs from script property assignments.
  List<MediaSource> _extractFromScriptProperties(String html) {
    final sources = <MediaSource>[];

    for (final match in PatternLibrary.m3u8InProperty.allMatches(html)) {
      final url = match.group(1);
      if (url != null) {
        final clean = UrlUtils.normalize(url);
        if (UrlUtils.isValidMediaUrl(clean)) {
          sources.add(MediaSource(
            url: clean,
            type: MediaType.hls,
            priority: _priorityFor(clean, null),
          ));
        }
      }
    }

    for (final match in PatternLibrary.mp4InProperty.allMatches(html)) {
      final url = match.group(1);
      if (url != null) {
        final clean = UrlUtils.normalize(url);
        if (UrlUtils.isValidMediaUrl(clean)) {
          sources.add(MediaSource(
            url: clean,
            type: MediaType.mp4,
            priority: _priorityFor(clean, null),
          ));
        }
      }
    }

    return sources;
  }

  /// Extracts direct media URLs from anywhere in the HTML.
  List<MediaSource> _extractDirectUrls(String html) {
    final sources = <MediaSource>[];

    for (final match in PatternLibrary.m3u8Direct.allMatches(html)) {
      final url = match.group(1);
      if (url != null) {
        final clean = UrlUtils.normalize(url);
        if (UrlUtils.isValidMediaUrl(clean)) {
          sources.add(MediaSource(
            url: clean,
            type: MediaType.hls,
            priority: _priorityFor(clean, null),
          ));
        }
      }
    }

    for (final match in PatternLibrary.mp4Direct.allMatches(html)) {
      final url = match.group(1);
      if (url != null) {
        final clean = UrlUtils.normalize(url);
        if (UrlUtils.isValidMediaUrl(clean)) {
          sources.add(MediaSource(
            url: clean,
            type: MediaType.mp4,
            priority: _priorityFor(clean, null),
          ));
        }
      }
    }

    return sources;
  }

  int _priorityFor(String url, String? quality) {
    final lower = url.toLowerCase();
    int score = 0;
    if (lower.contains('master.m3u8') || lower.contains('playlist.m3u8')) {
      score = 100;
    } else if (lower.contains('.m3u8')) {
      score = 80;
    } else if (lower.contains('.mp4')) {
      score = 60;
    }
    if (quality != null) {
      if (quality.contains('1080')) score += 10;
      if (quality.contains('720')) score += 5;
    }
    if (lower.contains('1080')) score += 10;
    if (lower.contains('720')) score += 5;
    return score;
  }

  List<MediaSource> _deduplicate(List<MediaSource> sources) {
    final unique = sources.toSet().toList()
      ..sort((a, b) => b.priority.compareTo(a.priority));
    return unique;
  }
}
