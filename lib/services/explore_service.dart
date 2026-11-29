import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' as parser;

import 'package:fasel_plus/core/models/domain_models.dart';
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
  }) async {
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
        'Referer': '${BaseService.baseUrl}/explore?title_type=$type&genres=$genre&years=$year&countries=$country&age_rates=$ageRate',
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
  }) async {
    final response = await fastNet.get(
      '/person/$personId?page=$page',
      cookieJar: cookieJar,
    );
    if (response.isSuccess) {
      return HtmlParser.parseMovies(parser.parse(response.data));
    }
    return [];
  }

  /// Fetch most recent content.
  Future<List<Movie>> fetchMostRecent({
    String type = 'movies',
    String subType = 'all',
    int page = 1,
  }) async {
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
