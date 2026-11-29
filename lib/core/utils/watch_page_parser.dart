import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' as parser;

import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/core/models/watch_data.dart';
import 'package:fasel_plus/services/base_service.dart';
import 'package:fasel_plus/core/utils/html_parser.dart';

class WatchPageParser {
  static const int _qualitySliceSize = 2000;
  static const int _qualitySliceLeadingChars = 50;
  static const int _scriptBoundaryTailSize = 500;
  static const List<String> _scriptBoundaryMarkers = <String>[
    '<script',
    'jwplayer.key',
    '_0x2ee5',
    'function _0x',
  ];

  static final RegExp _streamRegex = RegExp(
    r'''(https?://[^"'\\\s<>]+?\.(?:m3u8|mp4)[^"'\\\s<>]*)''',
    caseSensitive: false,
  );
  static final RegExp _selectedHdBtnRegex = RegExp(
    r'''<[^>]*class=["'][^"']*\bhd_btn\b[^"']*(?:\bselected\b|\bactive\b)[^"']*["'][^>]*>''',
    caseSensitive: false,
  );
  static final RegExp _dataUrlRegex = RegExp(
    r'''data-url\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  );
  static final RegExp _playbackRegex = RegExp(
    r'''playback["']?\s*[:=]\s*["']([^"']+)["']''',
    caseSensitive: false,
  );
  static final RegExp _styleUrlRegex = RegExp(
    r'''url\((['"]?)(.*?)\1\)''',
    caseSensitive: false,
  );
  static final RegExp _progressRegex = RegExp(
    r'''width\s*:\s*(\d+)%''',
    caseSensitive: false,
  );
  static final RegExp _sizeRegex = RegExp(
    r'''(?:KB|MB|GB|TB)\s*\d+(?:\.\d+)?|\d+(?:\.\d+)?\s*(?:KB|MB|GB|TB)''',
    caseSensitive: false,
  );

  static WatchPageData? parse({
    required String absUrl,
    required String truncatedHtml,
    bool isPartial = false,
    void Function(String)? onStreamReady,
  }) {
    final stopwatch = Stopwatch()..start();
    final document = parser.parse(truncatedHtml);

    final streamUrl =
        tryExtractStreamUrl(truncatedHtml) ??
        _streamRegex.firstMatch(truncatedHtml)?.group(1);
    if (streamUrl != null && streamUrl.isNotEmpty) {
      onStreamReady?.call(_normalizeUrl(streamUrl) ?? streamUrl);
    }

    final playbackId =
        Uri.tryParse(absUrl)?.queryParameters['playback'] ??
        document
            .querySelector('[data-playback-id]')
            ?.attributes['data-playback-id'] ??
        _playbackRegex.firstMatch(truncatedHtml)?.group(1);

    final playlistTitle = document.querySelector('.playlist-title h5');
    String title = '';
    String? subtitle;
    if (playlistTitle != null) {
      final subSpan = playlistTitle.querySelector('span');
      subtitle = subSpan?.text.trim();
      subSpan?.remove();
      title = playlistTitle.text.trim();
    }
    title = title.isNotEmpty
        ? title
        : (document.querySelector('.video-title h1')?.text.trim() ??
              document.querySelector('h1')?.text.trim() ??
              '');

    String? posterUrl;
    final posterStyle = document
        .querySelector('.video-poster')
        ?.attributes['style'];
    if (posterStyle != null) {
      posterUrl = _styleUrlRegex.firstMatch(posterStyle)?.group(2);
    }
    posterUrl ??= document
        .querySelector('meta[property="og:image"]')
        ?.attributes['content'];
    posterUrl = _normalizeUrl(posterUrl);

    final skipEl = document.querySelector('.skip-intro');
    final skipIntroStart = double.tryParse(
      skipEl?.attributes['data-show'] ?? '',
    );
    final skipIntroEnd = double.tryParse(skipEl?.attributes['data-hide'] ?? '');

    final nextEl = document.querySelector('.next-episode');
    final nextEpisodeShowTime = double.tryParse(
      nextEl?.attributes['data-show'] ?? '',
    );
    final nextEpisodeUrl = _normalizePath(
      nextEl?.querySelector('a')?.attributes['href'] ??
          nextEl?.attributes['href'],
    );

    final autoplayStatus = document
        .querySelector('.autoplay')
        ?.attributes['data-status'];
    final autoplayEnabled = autoplayStatus == null || autoplayStatus == 'on';

    final qualities = <String, String>{};
    for (final btn in document.querySelectorAll('.hd_btn')) {
      final label = btn.text.trim();
      final url = _normalizeUrl(btn.attributes['data-url']);
      if (label.isNotEmpty && url != null && url.isNotEmpty) {
        qualities[label] = url;
      }
    }

    final watchedBtn =
        document.querySelector('.watched-button') ??
        document.querySelector('[data-action][data-title]');

    double? resumePercentage;
    final barStyle = document
        .querySelector('.bottom-progress-bar .the-bar')
        ?.attributes['style'];
    if (barStyle != null) {
      final match = _progressRegex.firstMatch(barStyle);
      if (match != null) {
        final percent = int.tryParse(match.group(1)!);
        if (percent != null) {
          resumePercentage = percent / 100.0;
        }
      }
    }

    final seasons = <Season>[];
    final seasonOptions = document.querySelectorAll(
      '.sec-select select option, .select-season select option',
    );
    for (final option in seasonOptions) {
      final id = option.attributes['data-season'];
      if (id != null && id.isNotEmpty) {
        seasons.add(Season(id: id, name: option.text.trim()));
      }
    }

    final episodesRoot =
        document.querySelector('.episodes') ??
        document.querySelector('[data-tab="title-episodes"]') ??
        document.querySelector('.episodes-list') ??
        document;
    final episodes = HtmlParser.extractEpisodes(episodesRoot);
    final downloadOptions = isPartial
        ? const <DownloadOption>[]
        : _extractDownloadOptions(document);

    final result = WatchPageData(
      streamUrl: _normalizeUrl(streamUrl),
      isDeviceLimitReached: truncatedHtml.contains('expired.png') ||
          truncatedHtml.contains('لقد وصلت إلى الحد الأقصى') ||
          truncatedHtml.contains('سجل الأجهزة') ||
          truncatedHtml.contains('حذف جهاز'),
      playbackId: playbackId,
      title: title,
      titlePageUrl: _normalizePath(
        document.querySelector('a[href*="/title/"]')?.attributes['href'],
      ),
      subtitle: subtitle,
      skipIntroStart: skipIntroStart,
      skipIntroEnd: skipIntroEnd,
      nextEpisodeUrl: nextEpisodeUrl,
      nextEpisodeShowTime: nextEpisodeShowTime,
      posterUrl: posterUrl,
      autoplayEnabled: autoplayEnabled,
      seasons: seasons,
      episodes: episodes,
      qualities: qualities.isEmpty ? null : qualities,
      downloadOptions: downloadOptions,
      watchHistoryAction: watchedBtn?.attributes['data-action'],
      watchHistoryTitle: watchedBtn?.attributes['data-title'],
      watchHistoryEpisode: watchedBtn?.attributes['data-episode'],
      watchHistoryType: watchedBtn?.attributes['data-type'],
      watchHistorySection: watchedBtn?.attributes['data-section'],
      watchHistorySeason: watchedBtn?.attributes['data-season'],
      resumePercentage: resumePercentage,
      isPartial: isPartial,
    );

    if (kDebugMode) {
      debugPrint(
        'WatchPageParser.parse completed in ${stopwatch.elapsedMilliseconds}ms',
      );
    }

    return result;
  }

  static bool isStartupSnippetReady(String html) {
    final lower = html.toLowerCase();
    final hasQualityBlock =
        lower.contains('class="quality_change"') ||
        lower.contains("class='quality_change'");
    final hasPlayerMarker =
        lower.contains('id="player"') || lower.contains("id='player'");
    return hasQualityBlock && hasPlayerMarker;
  }

  static bool isScriptBoundary(String buffer) {
    if (buffer.isEmpty) return false;
    final tailStart = max(0, buffer.length - _scriptBoundaryTailSize);
    final tail = buffer.substring(tailStart).toLowerCase();
    for (final marker in _scriptBoundaryMarkers) {
      if (tail.contains(marker)) {
        return true;
      }
    }
    return false;
  }

  static String truncateAtScriptBoundary(String html) {
    if (html.isEmpty) return html;
    final lower = html.toLowerCase();
    var stop = html.length;
    var found = false;

    for (final marker in _scriptBoundaryMarkers) {
      final index = lower.indexOf(marker);
      if (index >= 0) {
        stop = min(stop, index);
        found = true;
      }
    }

    if (!found) return html;
    return html.substring(0, stop);
  }

  static WatchPageData? parseLightweight({
    required String watchUrl,
    required String absUrl,
    required String htmlSnippet,
  }) {
    return parse(
      absUrl: absUrl,
      truncatedHtml: truncateAtScriptBoundary(htmlSnippet),
      isPartial: true,
    );
  }

  static String? tryExtractStreamUrl(String html) {
    return _extractStreamUrl(html);
  }

  static String? _extractStreamUrl(String html) {
    final qualitySlice = _extractQualityChangeSlice(html);
    if (qualitySlice == null) {
      return null;
    }

    final selectedBtnTag = _selectedHdBtnRegex
        .firstMatch(qualitySlice)
        ?.group(0);
    if (selectedBtnTag != null) {
      final selectedUrl = _dataUrlRegex.firstMatch(selectedBtnTag)?.group(1);
      final normalizedSelected = _normalizeUrl(selectedUrl);
      if (normalizedSelected != null) {
        return normalizedSelected;
      }
    }

    final dataUrlMatch = _dataUrlRegex.firstMatch(qualitySlice)?.group(1);
    if (dataUrlMatch != null && dataUrlMatch.isNotEmpty) {
      return _normalizeUrl(dataUrlMatch);
    }

    final directMatch = _streamRegex.firstMatch(qualitySlice)?.group(1);
    return _normalizeUrl(directMatch);
  }

  static String? _extractQualityChangeSlice(String html) {
    if (html.isEmpty) return null;
    final lower = html.toLowerCase();
    final start = lower.indexOf('quality_change');
    if (start < 0) {
      return null;
    }

    final from = max(0, start - _qualitySliceLeadingChars);
    final to = min(html.length, start + _qualitySliceSize);
    if (to <= from) {
      return null;
    }
    return html.substring(from, to);
  }

  static List<DownloadOption> _extractDownloadOptions(dynamic document) {
    final options = <DownloadOption>[];
    final seen = <String>{};
    final containers = document.querySelectorAll(
      '.download-links, #downloadTabs, .downloads, .download, [id*="download"]',
    );
    final links = <dynamic>[];
    if (containers.isNotEmpty) {
      for (final container in containers) {
        links.addAll(
          container.querySelectorAll('a[href*=".mp4"], a[href*=".mkv"]'),
        );
      }
    } else {
      links.addAll(
        document.querySelectorAll('a[href*=".mp4"], a[href*=".mkv"]'),
      );
    }

    for (final link in links) {
      final raw = link.attributes['href'];
      final url = _normalizeUrl(raw);
      if (url == null ||
          (!url.toLowerCase().contains('.mp4') &&
              !url.toLowerCase().contains('.mkv'))) {
        continue;
      }
      if (!seen.add(url)) continue;

      var quality = link.text.trim();
      if (quality.isEmpty) quality = link.attributes['title'] ?? 'Original';

      String? size;
      final sizeMatch = _sizeRegex.firstMatch(quality);
      if (sizeMatch != null) {
        size = sizeMatch.group(0);
        quality = quality.replaceFirst(sizeMatch.group(0)!, '').trim();
        quality = quality.replaceAll(RegExp(r'\(\s*\)'), '').trim();
        quality = quality.replaceAll(RegExp(r'\[\s*\]'), '').trim();
        quality = quality.replaceAll(RegExp(r'\s*-\s*$'), '').trim();
      }

      final fileName = Uri.tryParse(url)?.pathSegments.isNotEmpty == true
          ? Uri.parse(url).pathSegments.last
          : 'video.mp4';

      options.add(
        DownloadOption(
          qualityLabel: quality.isEmpty ? 'Original' : quality,
          fileSizeText: size,
          downloadUrl: url,
          fileName: fileName,
        ),
      );
    }
    return options;
  }

  static String? _normalizePath(String? url) {
    if (url == null || url.isEmpty) return null;
    if (url.startsWith('http')) return url;
    if (url.startsWith('/')) return '${BaseService.baseUrl}$url';
    return '${BaseService.baseUrl}/$url';
  }

  static String? _normalizeUrl(String? url) {
    if (url == null || url.isEmpty) return null;
    var normalized = url
        .trim()
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll('&amp;', '&')
        .replaceAll(r'\/', '/');
    if (normalized.startsWith('//')) normalized = 'https:$normalized';
    if (!normalized.startsWith('http')) {
      normalized = normalized.startsWith('/')
          ? '${BaseService.baseUrl}$normalized'
          : '${BaseService.baseUrl}/$normalized';
    }
    return normalized.replaceAll('"', '').replaceAll("'", '');
  }
}
