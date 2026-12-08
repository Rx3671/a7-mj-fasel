import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/services/mirror_stream_service.dart';

typedef FirstEpisodeSelection = ({
  Episode episode,
  int seasonNumber,
  int episodeNumber,
});

/// Resolves the first playable episode and its ordinal metadata for the player.
FirstEpisodeSelection? firstEpisodeSelection({
  required List<Season> seasons,
  required List<Episode> episodes,
}) {
  if (seasons.isEmpty || episodes.isEmpty) return null;

  final parsedSeason = MirrorStreamService.seasonNumberForLabel(
    seasons.first.name,
    0,
  );
  final parsedEpisode = MirrorStreamService.parseEpisodeMarkers(
    episodes.first.title,
  ).episode;

  return (
    episode: episodes.first,
    seasonNumber: parsedSeason > 0 ? parsedSeason : 1,
    episodeNumber: parsedEpisode ?? 1,
  );
}
