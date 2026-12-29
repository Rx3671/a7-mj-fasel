import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' as parser;

import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/core/utils/api_cache.dart';
import 'package:fasel_plus/core/utils/html_parser.dart';
import 'package:fasel_plus/services/base_service.dart';

/// Handles movies and series pages (sliders, featured content).
class PageService extends BaseService {
  final Map<String, Future<String?>> _inFlightPageHtml = {};

  Future<String?> _getPageHtml(String endpoint) async {
    final inFlight = _inFlightPageHtml[endpoint];
    if (inFlight != null) return inFlight;

    final future = _fetchPageHtml(endpoint);
    _inFlightPageHtml[endpoint] = future;
    try {
      return await future;
    } finally {
      _inFlightPageHtml.remove(endpoint);
    }
  }

  Future<String?> _fetchPageHtml(String endpoint) async {
    try {
      final response = await dio.get(
        endpoint,
        options: BaseService.htmlPageOptions(
          referer: '${BaseService.baseUrl}$endpoint',
          receiveTimeout: BaseService.pageHtmlReceiveTimeout,
        ),
      );
      if (response.statusCode == 200) {
        return response.data.toString();
      }
    } catch (e) {
      debugPrint('Fetch page [$endpoint] error: $e');
    }
    return null;
  }

  List<dynamic>? _decodeSlidersData(dynamic document) {
    final script = document.getElementById('__SLIDERS_DATA__');
    if (script == null) return null;

    var jsonText = script.text.trim();
    if (jsonText.startsWith('var slidersJsonData =')) {
      jsonText = jsonText.substring('var slidersJsonData ='.length).trim();
    }
    if (jsonText.endsWith(';')) {
      jsonText = jsonText.substring(0, jsonText.length - 1).trim();
    }

    try {
      final decoded = json.decode(jsonText);
      return decoded is List ? decoded : null;
    } catch (e) {
      debugPrint('Page sliders JSON parse error: $e');
      return null;
    }
  }

  String? _findHeroRequestKey(
    List<dynamic> sliders, {
    required bool onlyFullWidth,
  }) {
    for (final item in sliders) {
      if (item is List && item.length >= 2) {
        final type = item[1].toString();
        if (onlyFullWidth) {
          if (type == 'fullWidth') return item[0].toString();
        } else {
          if (type != 'cardSlider') return item[0].toString();
        }
      }
    }
    return null;
  }

  Future<List<SliderSection>> _fetchPageData(String endpoint) =>
      ApiCache.instance.load(
        'page|${endpoint.substring(1)}|sections',
        ApiCache.catalogueTtl,
        () async {
          final html = await _getPageHtml(endpoint);
          return html == null ? <SliderSection>[] : _parsePageSliders(html);
        },
      );

  Future<List<Movie>> _fetchSectionContent({
    required String requestKey,
    required String page,
  }) => ApiCache.instance.load(
    'page|$page|section|$requestKey',
    ApiCache.catalogueTtl,
    () => _loadSectionContent(requestKey: requestKey, page: page),
  );

  Future<List<Movie>> _loadSectionContent({
    required String requestKey,
    required String page,
  }) async {
    try {
      final response = await dio.post(
        '/api/more',
        data: {'type': requestKey, 'page': page},
      );
      if (response.statusCode == 200) {
        return HtmlParser.parseMovies(parser.parse(response.data.toString()));
      }
    } catch (e) {
      debugPrint('Fetch section [$page/$requestKey] error: $e');
    }
    return [];
  }

  Future<List<FeaturedContent>> _fetchFeatured({
    required String endpoint,
    required String page,
    required bool onlyFullWidth,
  }) => ApiCache.instance.load(
    'page|$page|featured',
    ApiCache.catalogueTtl,
    () => _loadFeatured(
      endpoint: endpoint,
      page: page,
      onlyFullWidth: onlyFullWidth,
    ),
  );

  Future<List<FeaturedContent>> _loadFeatured({
    required String endpoint,
    required String page,
    required bool onlyFullWidth,
  }) async {
    final html = await _getPageHtml(endpoint);
    if (html == null) return [];

    try {
      final document = parser.parse(html);
      final staticFeatured = HtmlParser.extractFeaturedContent(document);
      if (staticFeatured.isNotEmpty) return staticFeatured;

      final sliders = _decodeSlidersData(document);
      if (sliders == null) return [];

      final targetRequestKey = _findHeroRequestKey(
        sliders,
        onlyFullWidth: onlyFullWidth,
      );
      if (targetRequestKey == null || targetRequestKey.isEmpty) return [];

      final dynamicResponse = await dio.post(
        '/api/more',
        data: {'type': targetRequestKey, 'page': page},
      );
      if (dynamicResponse.statusCode == 200) {
        return HtmlParser.extractFeaturedContent(
          parser.parse(dynamicResponse.data.toString()),
        );
      }
    } catch (e) {
      debugPrint('Fetch featured [$endpoint/$page] error: $e');
    }
    return [];
  }

  /// Fetch series page sliders.
  Future<List<SliderSection>> fetchSeriesPageData() =>
      _fetchPageData('/series');

  /// Fetch movies page sliders.
  Future<List<SliderSection>> fetchMoviesPageData() =>
      _fetchPageData('/movies');

  /// Fetch shows page sliders.
  Future<List<SliderSection>> fetchShowsPageData() => _fetchPageData('/shows');

  /// Fetch anime page sliders.
  Future<List<SliderSection>> fetchAnimePageData() => _fetchPageData('/anime');

  /// Fetch section content for series page.
  Future<List<Movie>> fetchSeriesSectionContent(String requestKey) =>
      _fetchSectionContent(requestKey: requestKey, page: 'series');

  /// Fetch section content for movies page.
  Future<List<Movie>> fetchMoviesSectionContent(String requestKey) =>
      _fetchSectionContent(requestKey: requestKey, page: 'movies');

  /// Fetch section content for shows page.
  Future<List<Movie>> fetchShowsSectionContent(String requestKey) =>
      _fetchSectionContent(requestKey: requestKey, page: 'shows');

  /// Fetch section content for anime page.
  Future<List<Movie>> fetchAnimeSectionContent(String requestKey) =>
      _fetchSectionContent(requestKey: requestKey, page: 'anime');

  /// Fetch movies featured content (hero slider).
  Future<List<FeaturedContent>> fetchMoviesFeaturedContent() =>
      _fetchFeatured(endpoint: '/movies', page: 'movies', onlyFullWidth: true);

  /// Fetch series featured content (hero slider).
  Future<List<FeaturedContent>> fetchSeriesFeaturedContent() =>
      _fetchFeatured(endpoint: '/series', page: 'series', onlyFullWidth: false);

  /// Fetch shows featured content (hero slider).
  Future<List<FeaturedContent>> fetchShowsFeaturedContent() =>
      _fetchFeatured(endpoint: '/shows', page: 'shows', onlyFullWidth: false);

  /// Fetch anime featured content (hero slider).
  Future<List<FeaturedContent>> fetchAnimeFeaturedContent() =>
      _fetchFeatured(endpoint: '/anime', page: 'anime', onlyFullWidth: false);

  /// Fetch generic content list.
  Future<List<Movie>> fetchGenericContentList(String endpoint) =>
      ApiCache.instance.load(
        'list|$endpoint',
        ApiCache.catalogueTtl,
        () => _loadGenericContentList(endpoint),
      );

  Future<List<Movie>> _loadGenericContentList(String endpoint) async {
    try {
      final response = await dio.get(
        endpoint,
        options: BaseService.htmlPageOptions(
          receiveTimeout: BaseService.pageHtmlReceiveTimeout,
        ),
      );
      if (response.statusCode == 200) {
        return HtmlParser.parseMovies(parser.parse(response.data.toString()));
      }
    } catch (e) {
      debugPrint('Fetch Generic List Error: $e');
    }
    return [];
  }

  List<SliderSection> _parsePageSliders(String htmlBody) {
    final document = parser.parse(htmlBody);
    final jsonData = _decodeSlidersData(document);
    if (jsonData == null) return [];

    final sections = <SliderSection>[];
    for (final item in jsonData) {
      if (item is List && item.length >= 6) {
        final requestKey = item[0].toString();
        final type = item[1].toString();
        final rawTitle = item[3].toString();
        final divId = item[5].toString();

        if (type != 'cardSlider') continue;

        final title = parser.parse(rawTitle).body?.text ?? rawTitle;
        var initialMovies = <Movie>[];

        final sliderDiv = document.getElementById('slider-$divId');
        if (sliderDiv != null) {
          initialMovies = HtmlParser.parseMovies(sliderDiv);
        }

        if (title.isNotEmpty) {
          sections.add(
            SliderSection(
              title: title,
              requestKey: requestKey,
              initialMovies: initialMovies,
            ),
          );
        }
      }
    }
    return sections;
  }
}
