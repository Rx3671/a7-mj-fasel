import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' as parser;

import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/core/utils/html_parser.dart';
import 'package:fasel_plus/services/base_service.dart';

/// Home page data operations.
class HomeService extends BaseService {
  static const Duration _homeHtmlTtl = Duration(seconds: 20);

  String? _homeHtmlCache;
  DateTime? _homeHtmlCachedAt;
  Future<String?>? _homeHtmlInFlight;

  Future<String?> _getHomeHtml() async {
    final now = DateTime.now();
    final cachedHtml = _homeHtmlCache;
    final cachedAt = _homeHtmlCachedAt;

    if (cachedHtml != null &&
        cachedAt != null &&
        now.difference(cachedAt) < _homeHtmlTtl) {
      return cachedHtml;
    }

    final inFlight = _homeHtmlInFlight;
    if (inFlight != null) return inFlight;

    final future = _fetchHomeHtml();
    _homeHtmlInFlight = future;
    try {
      return await future;
    } finally {
      _homeHtmlInFlight = null;
    }
  }

  Future<String?> _fetchHomeHtml() async {
    final response = await fastNet.get(
      '/',
      cookieJar: cookieJar,
    );
    if (response.isSuccess) {
      _homeHtmlCache = response.data;
      _homeHtmlCachedAt = DateTime.now();
      return _homeHtmlCache;
    }
    return null;
  }

  /// Fetch home page slider sections.
  Future<List<SliderSection>> fetchHomeData() async {
    final html = await _getHomeHtml();
    if (html == null) return [];

    if (html.contains('usr-det-box-item-card')) {
      debugPrint('Redirected to Profiles Page. Profile might not be selected.');
      return [];
    }

    return _parseHomeSliders(html);
  }

  List<SliderSection> _parseHomeSliders(String htmlBody) {
    final document = parser.parse(htmlBody);
    final decoded = _decodeSlidersData(document);
    if (decoded == null) return [];

    final List<SliderSection> sections = [];
    for (final item in decoded) {
      if (item is List && item.length >= 4) {
        final requestKey = item[0]?.toString() ?? '';
        final rawTitle = item[3]?.toString() ?? '';
        final title = parser.parse(rawTitle).body?.text ?? rawTitle;
        if (title.isNotEmpty && requestKey.isNotEmpty) {
          sections.add(SliderSection(title: title, requestKey: requestKey));
        }
      }
    }
    return sections;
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
    } catch (e, stack) {
      debugPrint('Home sliders JSON parse error: $e\n$stack');
      return null;
    }
  }

  /// Fetch content for a specific section using High-Performance Client.
  Future<List<Movie>> fetchSectionContent(String requestKey) async {
    final response = await fastNet.post(
      '/api/more',
      data: {'type': requestKey, 'page': 'home'},
      cookieJar: cookieJar,
    );
    if (response.isSuccess) {
      return HtmlParser.parseMovies(parser.parse(response.data));
    }
    return [];
  }

  /// Fetch home featured content.
  Future<List<FeaturedContent>> fetchHomeFeaturedContent() async {
    final html = await _getHomeHtml();
    if (html == null) return [];

    try {
      final document = parser.parse(html);

      var featured = HtmlParser.extractFeaturedContent(document);
      if (featured.isNotEmpty) return featured;

      final sliderRoot = document.querySelector('[id^="slider-"]');
      if (sliderRoot != null) {
        featured = HtmlParser.extractFeaturedContent(sliderRoot);
        if (featured.isNotEmpty) return featured;
      }

      final sliders = _decodeSlidersData(document);
      if (sliders == null) return featured;

      String? targetRequestKey;
      for (final item in sliders) {
        if (item is List && item.length >= 2) {
          final type = item[1]?.toString() ?? '';
          if (type == 'fullWidth' ||
              type == 'wideWidth' ||
              type == 'wide_width') {
            targetRequestKey = item[0]?.toString();
            break;
          }
        }
      }

      if (targetRequestKey == null || targetRequestKey.isEmpty) {
        return featured;
      }

      final dynamicResponse = await dio.post(
        '/api/more',
        data: {'type': targetRequestKey, 'page': 'home'},
        options: Options(headers: {'X-Requested-With': 'XMLHttpRequest'}),
      );
      if (dynamicResponse.statusCode == 200) {
        final dynamicDoc = parser.parse(dynamicResponse.data.toString());
        return HtmlParser.extractFeaturedContent(dynamicDoc);
      }

      return featured;
    } catch (e) {
      debugPrint('Fetch Home Featured Error: $e');
    }
    return [];
  }

  /// Search for content.
  Future<List<Movie>> search(
    String query, {
    String type = 'all',
    int page = 1,
  }) async {
    try {
      final response = await dio.get(
        '/api/search',
        queryParameters: {'q': query, 'type': type, 'page': page},
      );

      // The search endpoint answers {response: failure, status: 409} once a
      // client asks for too many pages. That is the end of the result set, not an
      // error: return an empty page so the caller stops quietly.
      final body = response.data;
      if (body is Map && body['status'] == 409) {
        debugPrint('[Search] page $page refused (409) — end of results');
        return [];
      }

      if (response.statusCode == 200) {
        final data = response.data;
        if (data is Map && data['status'] == 'ok' && data['html'] is List) {
          final htmlList = data['html'] as List;
          final List<Movie> results = [];

          for (final htmlItem in htmlList) {
            final doc = parser.parseFragment(htmlItem.toString());
            final searchItem = doc.querySelector('.search-item');
            if (searchItem == null) continue;

            final link = searchItem.querySelector('a');
            final href = link?.attributes['href'] ?? '';

            final titleEl = searchItem.querySelector('.details h1');
            final title = titleEl?.text.trim() ?? '';

            final posterDiv = searchItem.querySelector('.image-background');
            var imageUrl = '';
            if (posterDiv != null) {
              final style = posterDiv.attributes['style'] ?? '';
              final match = RegExp(r'url\(([^)]+)\)').firstMatch(style);
              if (match != null) imageUrl = match.group(1)?.trim() ?? '';
            }

            if (href.isNotEmpty && title.isNotEmpty) {
              final fullUrl = href.startsWith('http')
                  ? href
                  : '${BaseService.baseUrl}$href';
              results.add(
                Movie(title: title, imageUrl: imageUrl, contentUrl: fullUrl),
              );
            }
          }
          return results;
        }
      }
    } catch (e) {
      debugPrint('Search Error: $e');
    }
    return [];
  }
}
