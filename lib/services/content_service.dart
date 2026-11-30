import 'dart:convert';
import 'package:html/parser.dart' as parser;
import 'package:fasel_plus/core/utils/api_cache.dart';
import 'package:fasel_plus/core/utils/app_logger.dart';
import 'package:fasel_plus/core/utils/html_parser.dart';
import 'package:fasel_plus/services/base_service.dart';
import 'package:fasel_plus/core/models/domain_models.dart';

/// Handles content details, episodes, seasons, and trailers.
class ContentService extends BaseService {
  /// Catalogue pages change rarely; a short TTL keeps re-opens instant while
  /// a new episode or poster cannot stay stale for long.
  static const Duration _detailsTtl = Duration(minutes: 10);
  static const Duration _episodesTtl = Duration(minutes: 10);

  /// Fetch content details using High-Performance Client.
  Future<ContentDetails?> fetchDetails(String url) async {
    String absUrl = url.startsWith('http') ? url : '${BaseService.baseUrl}${url.startsWith('/') ? '' : '/'}$url';

    final cached = ApiCache.instance.get<ContentDetails>(absUrl);
    if (cached != null) return cached;

    final response = await fastNet.get(
      absUrl,
      cookieJar: cookieJar,
      isFullUrl: true,
    );

    if (response.isSuccess) {
      final details = _parseDetails(response.data, absUrl);
      if (details != null) {
        ApiCache.instance.put(absUrl, details, _detailsTtl);
      }
      return details;
    }
    return null;
  }

  ContentDetails? _parseDetails(String htmlBody, String originalUrl) {
    final document = parser.parse(htmlBody);

    // 1. Title
    String title =
        document.querySelector('.details-title h1')?.text.trim() ??
        document.querySelector('div.title h1')?.text.trim() ??
        'Unknown Title';

    // 2. Description
    String description =
        document.querySelector('.details-story p')?.text.trim() ??
        document.querySelector('.info-item span.info-body')?.text.trim() ??
        'No description available.';

    // 3. Image (Poster)
    String? imageUrl;
    var posterDiv = document.querySelector('.poster-image');
    if (posterDiv != null) {
      final style = posterDiv.attributes['style'];
      if (style != null && style.contains('url')) {
        final match = RegExp(r"url\([']?(.*?)[']?\)").firstMatch(style);
        if (match != null) imageUrl = match.group(1);
      }
    }
    
    // 3.5 Backdrop Image (Background)
    String? backdropUrl;
    var bgDiv = document.querySelector('.image-background');
    if (bgDiv != null) {
      final style = bgDiv.attributes['style'];
      if (style != null && style.contains('url')) {
        final match = RegExp(r"url\([']?(.*?)[']?\)").firstMatch(style);
        if (match != null) backdropUrl = match.group(1);
      }
    }

    if (imageUrl == null && backdropUrl != null) {
      imageUrl = backdropUrl;
    }
    
    imageUrl ??=
        document.querySelector('.poster img')?.attributes['src'] ??
        document.querySelector('.single-poster img')?.attributes['src'] ??
        document
            .querySelector('meta[property="og:image"]')
            ?.attributes['content'];

    // Normalize URLs
    String? normalizeUrl(String? url) {
      if (url == null || url.isEmpty) return null;
      var result = url;
      if (result.startsWith('//')) {
        result = 'https:$result';
      } else if (!result.startsWith('http')) {
        result = result.startsWith('/')
            ? '${BaseService.baseUrl}$result'
            : '${BaseService.baseUrl}/$result';
      }
      return result.replaceAll("'", "").replaceAll('"', "");
    }

    imageUrl = normalizeUrl(imageUrl);
    backdropUrl = normalizeUrl(backdropUrl);

    // 4. Rating
    String rating =
        document
            .querySelector('.details-meta .imdb')
            ?.text
            .replaceAll('IMDb', '')
            .trim() ??
        document.querySelector('#IMDB_Rate')?.text.trim() ??
        'N/A';

    // Parse Info Items
    String? imdbRating;
    String? ageRating;
    List<String> genres = [];
    List<String> countries = [];
    List<String> languages = [];

    final infoItems = document.querySelectorAll('.info-item');
    for (var item in infoItems) {
      final titleSpan = item.querySelector('.info-title');
      if (titleSpan == null) continue;
      final titleText = titleSpan.text.trim();
      final bodySpan = item.querySelector('.info-body');

      if (titleText.contains('تقييم IMDB') || titleText.contains('تقییم IMDB')) {
        imdbRating = bodySpan?.text.trim();
      } else if (titleText.contains('التصنيف العمري') || titleText.contains('التصنیف العمری')) {
        ageRating = bodySpan?.text.trim();
      } else if (titleText.contains('التصنيفات الفنية') || titleText.contains('التصنیفات الفنیة')) {
        genres =
            bodySpan
                ?.querySelectorAll('a')
                .map((e) => e.text.trim())
                .toList() ??
            [];
      } else if (titleText.contains('دول الأنتاج')) {
        countries =
            bodySpan
                ?.querySelectorAll('a')
                .map((e) => e.text.trim())
                .toList() ??
            [];
      } else if (titleText.contains('اللغات')) {
        languages =
            bodySpan
                ?.querySelectorAll('a')
                .map((e) => e.text.trim())
                .toList() ??
            [];
      }
    }

    if (imdbRating != null && imdbRating.isNotEmpty) rating = imdbRating;

    // 5. Year
    String year =
        document.querySelector('.details-meta .year')?.text.trim() ?? 'N/A';

    // 6. Watch URL
    String? watchUrl = document
        .querySelector('.playnow-button a')
        ?.attributes['href'];

    // 7. Series Detection & Seasons
    bool isSeries = false;
    List<Season> seasons = [];

    bool hasEpisodesTab =
        document.querySelector('div[data-tab="title-episodes"]') != null;
    var seasonSelect = document.querySelector('.select-season select');

    if (seasonSelect != null) {
      var options = seasonSelect.querySelectorAll('option');
      for (var opt in options) {
        String? seasonId = opt.attributes['data-season'];
        String text = opt.text.trim();
        if (seasonId != null && seasonId.isNotEmpty) {
          seasons.add(Season(id: seasonId, name: text));
        }
      }
    }

    final ids = <String>{};
    seasons.retainWhere((x) => ids.add(x.id));
    if (seasons.isNotEmpty || hasEpisodesTab) isSeries = true;

    // 8. Episodes
    List<Episode> episodes = [];
    if (isSeries) {
      var epsTab = document.querySelector('div[data-tab="title-episodes"]');
      episodes = HtmlParser.extractEpisodes(epsTab ?? document);
    } else {
      var potentialEpisodes = HtmlParser.extractEpisodes(document);
      if (potentialEpisodes.isNotEmpty) {
        bool isJustMovie =
            potentialEpisodes.length == 1 &&
            watchUrl != null &&
            potentialEpisodes.first.watchUrl == watchUrl;
        if (!isJustMovie) {
          isSeries = true;
          episodes = potentialEpisodes;
        }
      }
    }

    // 9. Related Content
    List<Movie> related = [];
    var relatedTab = document.querySelector('div[data-tab="title-related"]');
    if (relatedTab != null) {
      related = HtmlParser.parseMovies(relatedTab);
    }

    // 10. Trailer ID
    String? trailerId = document
        .querySelector('.video-background')
        ?.attributes['data-trailer-playback-id'];

    // 11. Cast Members
    List<CastMember> cast = [];
    var castSlider = document.querySelector('.info-cast .cast-slider');
    if (castSlider != null) {
      var castItems = castSlider.querySelectorAll('.swiper-slide');
      for (var item in castItems) {
        final link = item.querySelector('a');
        final profileUrl = link?.attributes['href'];

        final imageBg = item.querySelector('.image-bg');
        String castImageUrl = '';
        if (imageBg != null) {
          final style = imageBg.attributes['style'] ?? '';
          final match = RegExp(r"url\([']?(.*?)[']?\)").firstMatch(style);
          if (match != null) {
            castImageUrl = match.group(1)?.replaceAll("'", "").replaceAll('"', "") ?? '';
          }
        }

        final realNameEl = item.querySelector('.realname');
        final charNameEl = item.querySelector('.charname');

        final realName = realNameEl?.text.trim() ?? '';
        final charName = charNameEl?.text.trim() ?? '';

        if (realName.isNotEmpty) {
          cast.add(
            CastMember(
              realName: realName,
              characterName: charName,
              imageUrl: castImageUrl,
              profileUrl: profileUrl != null
                  ? (profileUrl.startsWith('http') ? profileUrl : '${BaseService.baseUrl}$profileUrl')
                  : null,
            ),
          );
        }
      }
    }

    return ContentDetails(
      title: title,
      description: description,
      imageUrl: imageUrl ?? '',
      rating: rating,
      year: year,
      isSeries: isSeries,
      watchUrl: watchUrl,
      seasons: seasons,
      episodes: episodes,
      related: related,
      trailerId: trailerId,
      imdbRating: imdbRating,
      ageRating: ageRating,
      genres: genres,
      countries: countries,
      languages: languages,
      cast: cast,
      backdropUrl: backdropUrl,
    );
  }

  /// Fetch trailer URL by ID using High-Performance Client.
  Future<String?> fetchTrailerUrl(String trailerId) async {
    final response = await fastNet.post(
      '/api/trailer',
      data: {'trailer_id': trailerId},
      headers: {'X-Requested-With': 'XMLHttpRequest'},
      cookieJar: cookieJar,
    );
    
    if (response.isSuccess) {
      final data = response.json();
      return data['response'] ?? data['url'];
    }
    return null;
  }

  /// Fetch episodes for a season using High-Performance Client.
  /// Fetches the episode list of one season exactly like the website does:
  ///
  /// `GET /api/episodes?page=title&title_id=<id>&season_id=<id>`
  /// with `X-Requested-With: XMLHttpRequest` and the title page as referer.
  /// The site answers `{"response": ["<html>", ...], "status": 200}`.
  ///
  /// [titleId] may be a bare id, a `/title/<id>` or `/watch/<id>` URL, or a
  /// slug — it is normalised to the numeric id the API expects.
  Future<List<Episode>> fetchSeasonEpisodes(
    String titleId,
    String seasonId,
  ) async {
    final numericTitleId = _numericId(titleId);
    final numericSeasonId = _numericId(seasonId);
    if (numericTitleId.isEmpty || numericSeasonId.isEmpty) {
      AppLogger.warning(
        'ContentService',
        'fetchSeasonEpisodes skipped: bad ids (title="$titleId", season="$seasonId")',
      );
      return [];
    }

    final cacheKey = 'episodes|$numericTitleId|$numericSeasonId';
    final cached = ApiCache.instance.get<List<Episode>>(cacheKey);
    if (cached != null) return cached;

    final response = await fastNet.get(
      '/api/episodes?page=title'
      '&title_id=$numericTitleId&season_id=$numericSeasonId',
      headers: {
        'X-Requested-With': 'XMLHttpRequest',
      },
      referer: '${BaseService.baseUrl}/title/$numericTitleId',
      cookieJar: cookieJar,
    );

    if (!response.isSuccess) {
      AppLogger.warning(
        'ContentService',
        '/api/episodes HTTP ${response.statusCode} '
        '(title=$numericTitleId season=$numericSeasonId)',
      );
      return [];
    }

    try {
      final Map<String, dynamic> data = jsonDecode(response.data);
      final episodes = data['response'] is List
          ? HtmlParser.extractEpisodes(
              parser.parse(
                (data['response'] as List)
                    .map((item) => item.toString())
                    .join('\n'),
              ),
            )
          : HtmlParser.extractEpisodes(parser.parse(response.data));
      // Empty seasons are not cached: a later fill would be masked by the
      // empty snapshot until the TTL passed.
      if (episodes.isNotEmpty) {
        ApiCache.instance.put(cacheKey, episodes, _episodesTtl);
      }
      return episodes;
    } catch (_) {
      return HtmlParser.extractEpisodes(parser.parse(response.data));
    }
  }

  /// Extracts the numeric id from an id, a faselplus URL, or a slug.
  static String _numericId(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (RegExp(r'^\d+$').hasMatch(trimmed)) return trimmed;

    final fromUrl = HtmlParser.extractIdFromUrl(trimmed)?.trim() ?? '';
    if (RegExp(r'^\d+$').hasMatch(fromUrl)) return fromUrl;

    return RegExp(r'(\d{2,})').firstMatch(trimmed)?.group(1) ?? '';
  }
}
