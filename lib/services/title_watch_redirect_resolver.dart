import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/core/utils/html_parser.dart';
import 'package:fasel_plus/services/mirror_stream_service.dart';

/// Exact, fail-closed selection helpers for `/title/...` watch redirects.
///
/// `episode_id` and `season_id` are provider record identities, not ordinals.
/// Ordinal hints are used only when the provider identity is absent.
class TitleWatchRedirectResolver {
  const TitleWatchRedirectResolver._();

  static String? requestedEpisodeId(Uri titleUri) =>
      _nonEmpty(titleUri.queryParameters['episode_id']);

  static String? requestedSeasonId(Uri titleUri) =>
      _nonEmpty(titleUri.queryParameters['season_id']);

  /// Resolves the requested season ID without treating it as a season number.
  /// An explicit URL ID wins. Otherwise a supplied ordinal hint must map to a
  /// known season; the first season is used only when no season was requested.
  static String? seasonIdFor({
    required List<Season> seasons,
    required Uri titleUri,
    int? seasonHint,
  }) {
    final explicitId = requestedSeasonId(titleUri);
    if (explicitId != null) return explicitId;

    if (seasonHint != null) {
      for (var index = 0; index < seasons.length; index++) {
        final season = seasons[index];
        if (MirrorStreamService.seasonNumberForLabel(season.name, index) ==
            seasonHint) {
          return season.id;
        }
      }
      return null;
    }

    return seasons.isEmpty ? null : seasons.first.id;
  }

  /// Selects only an exact provider `episode_id` match when one was requested.
  /// It never falls back to the first episode for a missing explicit ID.
  /// Without a provider ID, an ordinal hint is matched against the episode
  /// label; first-item defaulting is reserved for an unqualified title play.
  static Episode? selectEpisode({
    required List<Episode> episodes,
    String? requestedEpisodeId,
    int? episodeHint,
  }) {
    final exactId = _nonEmpty(requestedEpisodeId);
    if (exactId != null) {
      for (final episode in episodes) {
        if (episodeIdFromWatchUrl(episode.watchUrl) == exactId) {
          return episode;
        }
      }
      return null;
    }

    if (episodeHint != null) {
      for (final episode in episodes) {
        if (episodeNumberFromTitle(episode.title) == episodeHint) {
          return episode;
        }
      }
      return null;
    }

    return episodes.isEmpty ? null : episodes.first;
  }

  static String? episodeIdFromWatchUrl(String watchUrl) {
    final uri = Uri.tryParse(watchUrl);
    final queryId = _nonEmpty(uri?.queryParameters['episode_id']);
    return queryId ?? _nonEmpty(HtmlParser.extractIdFromUrl(watchUrl));
  }

  static String? seasonIdFromWatchUrl(String watchUrl) {
    final uri = Uri.tryParse(watchUrl);
    return uri == null ? null : _nonEmpty(uri.queryParameters['season_id']);
  }

  static int? seasonNumberForId(List<Season> seasons, String? seasonId) {
    final id = _nonEmpty(seasonId);
    if (id == null) return null;
    for (var index = 0; index < seasons.length; index++) {
      final season = seasons[index];
      if (season.id == id) {
        final number = MirrorStreamService.seasonNumberForLabel(
          season.name,
          index,
        );
        return number > 0 ? number : null;
      }
    }
    return null;
  }

  static int? episodeNumberFromTitle(String title) =>
      MirrorStreamService.parseEpisodeMarkers(title).episode;

  static String? _nonEmpty(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }
}
