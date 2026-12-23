import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' as parser;

import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/core/utils/api_cache.dart';
import 'package:fasel_plus/core/utils/html_parser.dart';
import 'package:fasel_plus/services/base_service.dart';

/// Handles explore page (browse) functionality.
class ExploreService extends BaseService {
  /// Fetch explore content with filters using High-Performance Client.
  Future<List<Movie>> fetchExploreContent({
    String type = 'all',
    String genre = 'all',
    String year = 'all',
    String country = 'all',
    String ageRate = 'all',
    int page = 1,
  }) => ApiCache.instance.load(
    'explore|${jsonEncode([type, genre, year, country, ageRate, page])}',
    ApiCache.catalogueTtl,
    () => _loadExplore(type, genre, year, country, ageRate, page),
  );

  Future<List<Movie>> _loadExplore(
    String type,
    String genre,
    String year,
    String country,
    String ageRate,
    int page,
  ) async {
    final dataMap = {
      'title_type': type,
      'genres': genre,
      'years': year,
      'countries': country,
      'age_rates': ageRate,
      'page_number': page,
    };

    final response = await fastNet.post(
      '/api/explore',
      data: dataMap,
      headers: {
        'X-Requested-With': 'XMLHttpRequest',
        'Referer':
            '${BaseService.baseUrl}/explore?title_type=$type&genres=$genre&years=$year&countries=$country&age_rates=$ageRate',
      },
      cookieJar: cookieJar,
    );

    if (response.isSuccess) {
      final data = response.json();
      if (data['status'] == 'ok' && data['html'] is List) {
        final htmlList = List<String>.from(data['html']);
        final fullHtml = htmlList.join('');
        return HtmlParser.parseMovies(parser.parse(fullHtml));
      }
    }
    return [];
  }

  /// Fetch movies/series for a cast member using High-Performance Client.
  Future<List<Movie>> fetchPersonWorks({
    required String personId,
    int page = 1,
  }) => ApiCache.instance.load(
    'person|${jsonEncode([personId, page])}',
    ApiCache.catalogueTtl,
    () => _loadPersonWorks(personId, page),
  );

  Future<List<Movie>> _loadPersonWorks(String personId, int page) async {
    final path = '/person/$personId';
    final query = {'page': '$page'};

    // The regular fast client is the cheap path: it downloads only the HTML
    // document (not its images, CSS, fonts, or scripts). Person pages are
    // server-rendered, so a successful parse needs no browser/WebView resources.
    try {
      final response = await fastNet.get(
        '$path?page=$page',
        headers: {'Accept': 'text/html,application/xhtml+xml;q=0.9'},
        cookieJar: cookieJar,
      );
      if (response.isSuccess) {
        final works = HtmlParser.parseMovies(parser.parse(response.data));
        if (works.isNotEmpty) return works;
      }
    } catch (_) {
      // Retry below with the shared browser-compatible Dio settings.
    }

    // Some edge/CDN responses are 2xx but omit the full server-rendered card
    // markup for the fast client. Retry only on that failure path; using Dio's
    // explicit HTML-page options avoids requesting an AJAX fragment instead.
    try {
      final response = await dio.get<String>(
        path,
        queryParameters: query,
        options: BaseService.htmlPageOptions(
          referer: '${BaseService.baseUrl}$path',
        ),
      );
      if (response.statusCode == 200 && response.data != null) {
        return HtmlParser.parseMovies(parser.parse(response.data!));
      }
    } catch (_) {
      // Return an empty list to the page's retryable empty/error state.
    }
    return [];
  }

  /// Fetch most recent content.
  Future<List<Movie>> fetchMostRecent({
    String type = 'movies',
    String subType = 'all',
    int page = 1,
  }) => ApiCache.instance.load(
    'recent|${jsonEncode([type, subType, page])}',
    ApiCache.searchTtl,
    () => _loadMostRecent(type, subType, page),
  );

  Future<List<Movie>> _loadMostRecent(
    String type,
    String subType,
    int page,
  ) async {
    try {
      final response = await dio.get(
        '/most-recent',
        queryParameters: {'type': type, 'sub-type': subType, 'page': page},
        options: BaseService.htmlPageOptions(),
      );
      if (response.statusCode == 200) {
        return HtmlParser.parseMovies(parser.parse(response.data.toString()));
      }
    } catch (e) {
      debugPrint('Fetch Most Recent Error: $e');
    }
    return [];
  }
}
