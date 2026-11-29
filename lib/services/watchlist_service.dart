import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' as parser;
import 'package:fasel_plus/core/utils/html_parser.dart';
import 'package:fasel_plus/services/base_service.dart';
import 'package:fasel_plus/core/models/domain_models.dart';

/// Handles watchlist operations (add, remove, fetch).
class WatchlistService extends BaseService {
  /// Add item to watchlist.
  Future<bool> addToWatchlist({
    required String titleId,
    required String type,
    required String section,
  }) async {
    try {
      final response = await fastNet.post(
        '/api/watchlist',
        data: {
          'action': 'add',
          'title': titleId,
          'type': type,
          'section': section,
        },
        headers: {
          'Content-Type': 'application/x-www-form-urlencoded',
        },
        cookieJar: cookieJar,
      );

      if (response.isSuccess) {
        try {
          final data = jsonDecode(response.data);
          if (data is Map && data['response'] == 'success') {
            return true;
          }
        } catch (_) {
          // If not JSON, check if it contains success in text
          if (response.data.contains('success')) return true;
        }
      }
    } catch (e) {
      debugPrint('Add to Watchlist Error: $e');
    }
    return false;
  }

  /// Remove item from watchlist.
  Future<bool> removeFromWatchlist(String titleId) async {
    try {
      final response = await fastNet.post(
        '/api/watchlist',
        data: {'action': 'delete', 'title': titleId},
        headers: {
          'Content-Type': 'application/x-www-form-urlencoded',
        },
        cookieJar: cookieJar,
      );

      if (response.isSuccess) {
        try {
          final data = jsonDecode(response.data);
          if (data is Map && data['response'] == 'success') {
            return true;
          }
        } catch (_) {
          if (response.data.contains('success')) return true;
        }
      }
    } catch (e) {
      debugPrint('Remove from Watchlist Error: $e');
    }
    return false;
  }

  /// Fetch watchlist items.
  Future<List<Movie>> fetchWatchlist(String type) async {
    try {
      final response = await fastNet.get(
        '/watchlist?type=$type',
        cookieJar: cookieJar,
      );
      if (response.isSuccess) {
        return _parseWatchlistMovies(response.data);
      }
    } catch (e) {
      debugPrint('Fetch Watchlist Error: $e');
    }
    return [];
  }

  /// Get watchlist IDs for quick lookup.
  Future<Set<String>> fetchWatchlistIds(String type) async {
    final items = await fetchWatchlist(type);
    final ids = <String>{};
    for (var item in items) {
      final id = HtmlParser.extractIdFromUrl(item.contentUrl);
      if (id != null) ids.add(id);
    }
    return ids;
  }

  List<Movie> _parseWatchlistMovies(String htmlBody) {
    var document = parser.parse(htmlBody);
    return HtmlParser.parseMovies(document);
  }

  // ============================================================
  // WATCH HISTORY
  // ============================================================

  /// Fetch watch history items (movies or tv) using plain text parsing
  Future<List<Movie>> fetchWatchHistory(String type) async {
    try {
      final response = await fastNet.get(
        '/watch-history?type=$type',
        cookieJar: cookieJar,
      );
      if (response.isSuccess) {
        return HtmlParser.parseMovies(parser.parse(response.data));
      }
    } catch (e) {
      debugPrint('Fetch Watch History Error: $e');
    }
    return [];
  }

  /// Removes an item from watch history (or continue watching) using a Movie object
  Future<bool> removeMovieFromHistory(Movie item) async {
    try {
      final response = await fastNet.post(
        '/api/watch-history',
        data: {
          'action': item.dataAction ?? 'remove',
          'title': item.dataTitle ?? '',
          'episode': item.dataEpisode ?? '',
          'type': item.dataType ?? '',
          'section': item.dataSection ?? '',
          'playback': item.dataPlayback ?? '',
        },
        headers: {
          'Content-Type': 'application/x-www-form-urlencoded',
          'X-Requested-With': 'XMLHttpRequest',
        },
        cookieJar: cookieJar,
      );

      if (response.isSuccess) {
        try {
          final data = jsonDecode(response.data);
          if (data is Map && data['response'] == 'success') {
            return true;
          }
        } catch (_) {
          if (response.data.contains('success')) return true;
        }
      }
    } catch (e) {
      debugPrint('Remove Movie History Error: $e');
    }
    return false;
  }

  /// Sends watch progress (position, percent) to the server
  Future<bool> saveWatchProgress({
    required String action, // Usually "add"
    required String title,
    required String type,
    required String section,
    String? season,
    required String episode,
    required String playback,
    required double position,
    required int percent,
  }) async {
    try {
      final data = {
        'action': action,
        'title': title,
        'type': type,
        'section': section,
        'episode': episode,
        'playback': playback,
        'position': position.toStringAsFixed(6),
        'percent': percent.toString(),
      };

      if (season != null && season.isNotEmpty) {
        data['season'] = season;
      }

      final response = await fastNet.post(
        '/api/watchlog',
        data: data,
        headers: {
          'Content-Type': 'application/x-www-form-urlencoded',
          'X-Requested-With': 'XMLHttpRequest',
        },
        cookieJar: cookieJar,
      );

      if (response.isSuccess) {
        try {
          final rData = jsonDecode(response.data);
          if (rData is Map && rData['response'] == 'success') {
            return true;
          }
        } catch (_) {
          if (response.data.contains('success')) return true;
        }
      }
    } catch (e) {
      debugPrint('Save Watch Progress Error: $e');
    }
    return false;
  }
}
