import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:fasel_plus/core/utils/api_cache.dart';
import 'package:flutter/foundation.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import 'package:fasel_plus/services/base_service.dart';
import 'package:fasel_plus/services/shooflive_service.dart';

/// One title airing on a particular weekday in the ShoofLive weekly schedule.
class SeriesScheduleEntry {
  const SeriesScheduleEntry({
    required this.id,
    required this.title,
    required this.episode,
    required this.posterUrl,
    required this.seriesUrl,
    required this.weekday,
  });

  final String id;
  final String title;
  final String episode;
  final String posterUrl;
  final String seriesUrl;

  /// ISO weekday: Monday = 1 ... Sunday = 7.
  final int weekday;

  factory SeriesScheduleEntry.create({
    required String title,
    required String episode,
    required String posterUrl,
    required String seriesUrl,
    required int weekday,
  }) {
    final parsedSeriesUrl = Uri.tryParse(seriesUrl.trim());
    final rawPath = parsedSeriesUrl?.path.isNotEmpty == true
        ? parsedSeriesUrl!.path
        : seriesUrl.trim().split('?').first;
    final normalizedPath = rawPath.replaceAll(RegExp(r'/+'), '/').toLowerCase();
    final pathWithoutTrailingSlash = normalizedPath.replaceFirst(
      RegExp(r'/+$'),
      '',
    );
    final leadingSlash = pathWithoutTrailingSlash.startsWith('/') ? '' : '/';
    final stablePath = pathWithoutTrailingSlash.isEmpty
        ? '/'
        : '$leadingSlash$pathWithoutTrailingSlash/';
    // AI-maintenance note: worker hostnames rotate, so reminder identity is
    // path/day/title based and must not include the current ShoofLive origin.
    final identity =
        '$stablePath|$weekday|${SeriesScheduleService.normalizedSeriesTitle(title)}';
    final id = sha256
        .convert(utf8.encode(identity))
        .toString()
        .substring(0, 24);
    return SeriesScheduleEntry(
      id: id,
      title: SeriesScheduleService.cleanSeriesTitle(title),
      episode: episode,
      posterUrl: posterUrl,
      seriesUrl: seriesUrl,
      weekday: weekday,
    );
  }
}

/// Scrapes the visible day columns from the public weekly schedule page.
///
/// The provider exposes rendered HTML rather than a stable schedule API, so the
/// parser accepts the current semantic day columns plus known older card forms.
class SeriesScheduleService extends BaseService {
  SeriesScheduleService({
    @visibleForTesting
    Future<List<SeriesScheduleEntry>> Function()? scheduleLoader,
    ShoofliveService? shoofliveService,
  }) : _scheduleLoader = scheduleLoader,
       _shoofliveService = shoofliveService ?? ShoofliveService();

  final Future<List<SeriesScheduleEntry>> Function()? _scheduleLoader;
  final ShoofliveService _shoofliveService;

  static const String schedulePath = '/series-schedule/';
  static const String scheduleUrl =
      '${ShoofliveService.canonicalBaseUrl}$schedulePath';

  static const Map<String, int> _weekdayByLabel = {
    'الاثنين': DateTime.monday,
    'الإثنين': DateTime.monday,
    'الثلاثاء': DateTime.tuesday,
    'الأربعاء': DateTime.wednesday,
    'الاربعاء': DateTime.wednesday,
    'الخميس': DateTime.thursday,
    'الجمعة': DateTime.friday,
    'السبت': DateTime.saturday,
    'الأحد': DateTime.sunday,
    'الاحد': DateTime.sunday,
    'monday': DateTime.monday,
    'tuesday': DateTime.tuesday,
    'wednesday': DateTime.wednesday,
    'thursday': DateTime.thursday,
    'friday': DateTime.friday,
    'saturday': DateTime.saturday,
    'sunday': DateTime.sunday,
  };

  static const Duration _scheduleTtl = Duration(minutes: 5);
  static const String _scheduleCacheKey = 'schedule|weekly-v1';

  Future<List<SeriesScheduleEntry>> fetchWeeklySchedule({
    bool forceRefresh = false,
  }) {
    if (forceRefresh) {
      ApiCache.instance.invalidatePrefix(_scheduleCacheKey);
    }
    return ApiCache.instance.load<List<SeriesScheduleEntry>>(
      _scheduleCacheKey,
      _scheduleTtl,
      _fetchWeeklySchedule,
      cacheValidator: (entries) => entries.every(
        (entry) =>
            entry.title.trim().isNotEmpty &&
            ApiCache.isCatalogueUrl(entry.seriesUrl) &&
            ApiCache.isCatalogueUrl(entry.posterUrl),
      ),
    );
  }

  /// Starts a bounded background fetch that the schedule page can reuse.
  Future<List<SeriesScheduleEntry>> prefetchWeeklySchedule() =>
      fetchWeeklySchedule();

  Future<List<SeriesScheduleEntry>> _fetchWeeklySchedule() async {
    final loader = _scheduleLoader;
    if (loader != null) return await loader();

    try {
      final response = await _shoofliveService.fetchPublicHtmlPath(
        schedulePath,
        requestTimeout: const Duration(seconds: 18),
      );
      if (response == null) {
        throw StateError('ShoofLive schedule page was unavailable.');
      }
      final entries = parseHtml(response.body, baseUri: response.uri);
      if (entries.isEmpty && !_hasRecognizedScheduleMarkup(response.body)) {
        throw StateError('ShoofLive schedule markup was not recognized.');
      }
      return entries;
    } on DioException catch (error) {
      debugPrint('[Schedule] request failed: ${error.type}');
      rethrow;
    }
  }

  static bool _hasRecognizedScheduleMarkup(String source) {
    final document = html_parser.parse(source);
    if (document.querySelector(
          'section.sk-col, [data-weekday], [data-day-of-week], [data-day], '
          '.schedule-day, .day-column, .day-card, .week-day, .calendar-day, '
          '[class*="schedule-day"], [class*="day-column"]',
        ) !=
        null) {
      return true;
    }
    final text = document.body?.text ?? source;
    return RegExp(
      r'لا توجد حلقات|لا توجد مواعيد|لا يوجد جدول|no episodes|no schedule',
      caseSensitive: false,
    ).hasMatch(text);
  }

  @visibleForTesting
  static List<SeriesScheduleEntry> parseHtml(String source, {Uri? baseUri}) {
    final document = html_parser.parse(source);
    final base = baseUri ?? Uri.parse(scheduleUrl);
    final groups = _dayGroups(document);
    final entries = <String, SeriesScheduleEntry>{};

    for (final group in groups.entries) {
      for (final anchor in group.value.querySelectorAll('a[href]')) {
        final href = anchor.attributes['href']?.trim() ?? '';
        if (href.isEmpty ||
            href.startsWith('#') ||
            href.startsWith('javascript:')) {
          continue;
        }

        final card = _cardForAnchor(anchor, group.value);
        final image = anchor.querySelector('img') ?? card.querySelector('img');
        final title = _titleFor(anchor, image, card);
        if (title.isEmpty || _looksLikeNavigation(title)) continue;

        final absoluteUrl = _absoluteUri(base, href);
        if (absoluteUrl == null || !_isShoofliveSeriesUrl(absoluteUrl)) {
          continue;
        }
        final seriesUrl = absoluteUrl.replace(query: null, fragment: null);
        final cardText = _cleanText(
          card.text.isEmpty ? anchor.text : card.text,
        );
        final episode = _episodeFrom(cardText);
        final imageSource = _posterSource(card, image);
        final posterUri = imageSource.isEmpty
            ? null
            : _absoluteUri(base, imageSource);
        final posterUrl =
            posterUri != null && ShoofliveService.isShoofliveUrl(posterUri)
            ? posterUri.toString()
            : '';
        final entry = SeriesScheduleEntry.create(
          title: _stripEpisode(title),
          episode: episode,
          posterUrl: posterUrl,
          seriesUrl: seriesUrl.toString(),
          weekday: group.key,
        );
        if (entry.title.isEmpty) continue;
        final existing = entries[entry.id];
        if (existing == null ||
            _metadataScore(entry) > _metadataScore(existing)) {
          entries[entry.id] = entry;
        }
      }
    }

    return deduplicateEntries(entries.values);
  }

  /// Keeps one airing per normalized series title and weekday.
  ///
  /// The schedule HTML can expose the same item through several links or
  /// alternate slugs. Prefer the duplicate with the most useful poster and
  /// episode metadata while preserving its stable source identity.
  static List<SeriesScheduleEntry> deduplicateEntries(
    Iterable<SeriesScheduleEntry> source,
  ) {
    final unique = <String, SeriesScheduleEntry>{};
    for (final entry in source) {
      final title = normalizedSeriesTitle(entry.title);
      if (title.isEmpty) continue;
      final key = '${entry.weekday}|$title';
      final previous = unique[key];
      if (previous == null ||
          _metadataScore(entry) > _metadataScore(previous)) {
        unique[key] = entry;
      }
    }
    return unique.values.toList(growable: false);
  }

  /// Removes generic source labels while keeping the work's original title.
  static String cleanSeriesTitle(String value) {
    var title = value.trim();
    title = title.replaceFirst(
      RegExp(
        r'^(?:مسلسل(?:ات)?\s+(?:تركية|تركيه|عربية|عربيه|آسيوية|اسيوية|مدبلجة|قصيرة)\s*)+',
        caseSensitive: false,
      ),
      '',
    );
    title = title.replaceFirst(
      RegExp(
        r'^(?:مسلسل\s+(?:تركي|تركية|عربي|عربية|آسيوي|آسيوية)\s*)',
        caseSensitive: false,
      ),
      '',
    );
    title = title.replaceFirst(
      RegExp(
        r'^(?:مسلسل(?:ات)?|مسلسلة|فيلم|برنامج|series|show)\s*[:：-]?\s*',
        caseSensitive: false,
      ),
      '',
    );
    title = title.replaceFirst(
      RegExp(
        r'[\s:：|•—–-]*(?:(?:مسلسل(?:ات)?|مسلسلة)'
        r'(?:\s+(?:تركي|تركية|تركيه|عربي|عربية|عربيه|آسيوي|آسيوية|اسيوي|'
        r'اسيوية|مدبلج|مدبلجة|مترجم|مترجمة|قصير|قصيرة)){0,2}|series|show)$',
        caseSensitive: false,
      ),
      '',
    );
    return title.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// Normalizes labels for comparing the same work across source variants.
  static String normalizedSeriesTitle(String value) {
    return cleanSeriesTitle(value)
        .toLowerCase()
        .replaceAll(RegExp(r'[\u064B-\u065F\u0670\u06D6-\u06ED]'), '')
        .replaceAll(RegExp('[إأآٱ]'), 'ا')
        .replaceAll('ى', 'ي')
        .replaceAll(RegExp(r'[\s\-_—–:،,.!?]+'), '');
  }

  static int _metadataScore(SeriesScheduleEntry entry) =>
      (entry.posterUrl.isEmpty ? 0 : 2) + (entry.episode.isEmpty ? 0 : 1);

  static Map<int, dom.Element> _dayGroups(dom.Document document) {
    final candidates = document.querySelectorAll(
      '[data-weekday], [data-day], [data-day-of-week], '
      '.schedule-day, .day-column, .day-card, .week-day, .calendar-day, '
      '[class*="schedule-day"], [class*="day-column"]',
    );
    final groups = <int, dom.Element>{};

    for (final element in candidates) {
      if (element.querySelectorAll('a[href]').isEmpty) continue;
      final weekday = _weekdayForElement(element);
      if (weekday == null) continue;
      final existing = groups[weekday];
      if (existing == null || _groupScore(element) > _groupScore(existing)) {
        groups[weekday] = element;
      }
    }

    // Fallback for server-rendered pages whose day headers are semantic
    // headings or plain text wrappers without useful class/data attributes.
    for (final heading in document.querySelectorAll(
      'h1, h2, h3, h4, h5, h6, header, div, span, p, strong, b',
    )) {
      final headingText = heading.text.trim();
      if (headingText.length > 80) continue;
      final weekday = _singleWeekday(headingText);
      if (weekday == null) continue;

      dom.Element? group;
      var ancestor = heading.parent;
      for (var depth = 0; depth < 5 && ancestor != null; depth++) {
        if (ancestor.querySelectorAll('a[href]').isNotEmpty &&
            _singleWeekday(ancestor.text) == weekday) {
          group = ancestor;
          break;
        }
        ancestor = ancestor.parent;
      }
      if (group == null) continue;
      final existing = groups[weekday];
      if (existing == null || _groupScore(group) > _groupScore(existing)) {
        groups[weekday] = group;
      }
    }
    return groups;
  }

  static int _groupScore(dom.Element element) {
    final className = element.classes.join(' ').toLowerCase();
    final semantic =
        className.contains('schedule') ||
            className.contains('column') ||
            className.contains('day')
        ? 1000
        : 0;
    // Prefer a compact container when two nested day-like wrappers are present.
    final textPenalty = element.text.trim().length.clamp(0, 900).toInt();
    return semantic - textPenalty;
  }

  static int? _weekdayForElement(dom.Element element) {
    for (final key in const ['data-weekday', 'data-day-of-week', 'data-day']) {
      final value = element.attributes[key];
      final parsed = _weekdayFromText(value ?? '');
      if (parsed != null) return parsed;
      final numeric = int.tryParse(value ?? '');
      if (numeric == 0) return DateTime.sunday;
      if (numeric != null && numeric >= 1 && numeric <= 7) return numeric;
    }
    return _singleWeekday(element.text);
  }

  static int? _singleWeekday(String value) {
    final matches = <int>{};
    final text = value.toLowerCase();
    for (final entry in _weekdayByLabel.entries) {
      if (text.contains(entry.key.toLowerCase())) matches.add(entry.value);
    }
    return matches.length == 1 ? matches.single : null;
  }

  static int? _weekdayFromText(String value) {
    final text = value.trim().toLowerCase();
    if (text.isEmpty) return null;
    for (final entry in _weekdayByLabel.entries) {
      if (text == entry.key.toLowerCase()) return entry.value;
    }
    return null;
  }

  static dom.Element _cardForAnchor(dom.Element anchor, dom.Element dayGroup) {
    var current = anchor;
    dom.Element? semanticCard;
    for (var depth = 0; depth < 6; depth++) {
      final parent = current.parent;
      if (parent == null || identical(parent, dayGroup)) break;
      final className = parent.classes.join(' ').toLowerCase();
      final looksLikeCard =
          className.contains('card') ||
          className.contains('item') ||
          className.contains('post') ||
          className.contains('episode') ||
          className.contains('series');
      if (looksLikeCard) semanticCard ??= parent;
      if (parent.querySelector('img, picture source') != null ||
          _hasBackgroundImage(parent)) {
        return parent;
      }
      current = parent;
    }
    return semanticCard ?? anchor;
  }

  static bool _hasBackgroundImage(dom.Element element) {
    final candidates = [element, ...element.querySelectorAll('[style]')];
    return candidates.any(
      (candidate) =>
          candidate.attributes['style']?.toLowerCase().contains('background') ==
          true,
    );
  }

  static String _titleFor(
    dom.Element anchor,
    dom.Element? image,
    dom.Element card,
  ) {
    final candidates = <String?>[
      anchor.attributes['title'],
      image?.attributes['alt'],
      card.querySelector('.slv2-name, .title, .post-title, h2, h3')?.text,
      anchor.text,
      card.text,
    ];
    for (final candidate in candidates) {
      final value = _cleanText(candidate ?? '');
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  static String _episodeFrom(String text) {
    final normalized = _cleanText(text);
    final match = RegExp(
      r'(?:الحلقة|الحلقه|حلقة|ح\s*[:#]?)\s*[0-9٠-٩]+(?:\s*[-–]\s*[0-9٠-٩]+)?',
    ).firstMatch(normalized);
    if (match != null) return match.group(0)!.trim();
    if (normalized.contains('الحلقة الأخيرة') ||
        normalized.contains('الحلقه الاخيره')) {
      return 'الحلقة الأخيرة';
    }
    return '';
  }

  static String _stripEpisode(String title) {
    final cleaned = title.replaceFirst(
      RegExp(
        r'(?:الحلقة|الحلقه|حلقة|ح\s*[:#]?)\s*[0-9٠-٩]+(?:\s*[-–]\s*[0-9٠-٩]+)?',
      ),
      '',
    );
    return _cleanText(cleaned).replaceAll(RegExp(r'^[\s:|–-]+|[\s:|–-]+$'), '');
  }

  static String _posterSource(dom.Element card, dom.Element? image) {
    if (image != null) {
      final source = _imageSource(image);
      if (source.isNotEmpty) return source;
    }
    for (final source in card.querySelectorAll('picture source')) {
      final value = _imageSource(source);
      if (value.isNotEmpty) return value;
    }
    final styledElements = [card, ...card.querySelectorAll('[style]')];
    for (final element in styledElements) {
      final style = element.attributes['style'] ?? '';
      final match = RegExp(
        r'url\((.*?)\)',
        caseSensitive: false,
      ).firstMatch(style);
      if (match == null) continue;
      final value = match
          .group(1)
          ?.trim()
          .replaceAll('"', '')
          .replaceAll("'", '');
      if (value != null && value.isNotEmpty) return value;
    }
    return '';
  }

  static String _imageSource(dom.Element image) {
    for (final key in const [
      'data-src',
      'data-lazy-src',
      'data-original',
      'data-original-src',
      'data-image',
      'data-lazy',
      'data-srcset',
      'srcset',
      'src',
    ]) {
      final value = image.attributes[key]?.trim() ?? '';
      if (value.isEmpty || value.startsWith('data:image')) continue;
      if (key.endsWith('srcset')) {
        return value.split(',').first.trim().split(RegExp(r'\s+')).first;
      }
      return value;
    }
    return '';
  }

  static bool _isShoofliveSeriesUrl(Uri uri) {
    if (!ShoofliveService.isShoofliveUrl(uri)) return false;
    final segments = uri.pathSegments
        .where((segment) => segment.isNotEmpty)
        .toList(growable: false);
    return segments.length >= 2 && segments.first == 'series';
  }

  static Uri? _absoluteUri(Uri base, String value) {
    try {
      final parsed = Uri.parse(value.trim());
      if (parsed.hasScheme &&
          (parsed.scheme == 'http' || parsed.scheme == 'https')) {
        return parsed;
      }
      if (parsed.hasScheme) return null;
      return base.resolveUri(parsed);
    } on FormatException {
      return null;
    }
  }

  static bool _looksLikeNavigation(String value) {
    final lower = value.toLowerCase();
    return lower == 'المزيد' ||
        lower == 'عرض المزيد' ||
        lower == 'الرئيسية' ||
        lower == 'more' ||
        lower == 'home';
  }

  static String _cleanText(String value) =>
      value.replaceAll(RegExp(r'\s+'), ' ').trim();
}
