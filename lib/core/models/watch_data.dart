import 'package:fasel_plus/core/models/domain_models.dart';

/// Represents a downloadable file extracted from the watch page.
class DownloadOption {
  final String qualityLabel;
  final String? fileSizeText;
  final String downloadUrl;
  final String fileName;

  DownloadOption({
    required this.qualityLabel,
    String? fileSizeText,
    required this.downloadUrl,
    required this.fileName,
  }) : fileSizeText = _cleanFileSize(fileSizeText);

  static String? _cleanFileSize(String? sizeText) {
    if (sizeText == null) return null;
    final trimmed = sizeText.trim();
    final numMatch = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(trimmed);
    final unitMatch = RegExp(r'(KB|MB|GB|TB)', caseSensitive: false).firstMatch(trimmed);
    
    if (numMatch != null && unitMatch != null) {
      final numVal = double.tryParse(numMatch.group(1)!);
      final unit = unitMatch.group(1)!.toUpperCase();
      if (numVal != null) {
        if (unit == 'GB' || unit == 'TB') {
          return '${numVal.toStringAsFixed(1)} $unit';
        } else {
          return '${numVal.round()} $unit';
        }
      }
    }
    return sizeText;
  }
}

/// Data extracted from the /watch/ page for the in-app player.
class WatchPageData {
  /// The direct stream URL (m3u8/mp4) for the video.
  final String? streamUrl;
  final String? streamReferer;

  /// Whether the user has reached the maximum allowed devices.
  final bool isDeviceLimitReached;

  /// The playback ID used by the site.
  final String? playbackId;

  /// The title of the episode or movie.
  final String title;

  /// The parent title page URL (/title/...).
  final String? titlePageUrl;

  /// The subtitle (e.g., "الموسم 1 - الحلقة 3").
  final String? subtitle;

  /// Skip intro: show time in seconds.
  final double? skipIntroStart;

  /// Skip intro: hide time in seconds.
  final double? skipIntroEnd;

  /// Next episode URL path.
  final String? nextEpisodeUrl;

  /// Next episode show time in seconds.
  final double? nextEpisodeShowTime;

  /// The poster/thumbnail image URL.
  final String? posterUrl;

  /// Whether autoplay is enabled for next episode.
  final bool autoplayEnabled;

  /// Countdown duration in seconds before auto-playing next episode.
  final int autoplayCountdown;

  /// Seasons list for series.
  final List<Season> seasons;

  /// Episodes list for current season.
  final List<Episode> episodes;

  /// Qualities map (e.g. {'1080p': 'url'}).
  final Map<String, String>? qualities;

  /// List of available download options from raw HTML modal.
  final List<DownloadOption> downloadOptions;

  /// Watch history parameters extracted from .watched-button
  final String? watchHistoryAction;
  final String? watchHistoryTitle;
  final String? watchHistoryEpisode;
  final String? watchHistoryType;
  final String? watchHistorySection;
  final String? watchHistorySeason;

  /// Downloaded from server HTML indicator "bottom-progress-bar"
  final double? resumePercentage;

  /// Indicates that this payload was built from a lightweight startup path.
  /// Full metadata such as seasons/downloads may be loaded later on demand.
  final bool isPartial;

  WatchPageData({
    this.streamUrl,
    this.streamReferer,
    this.isDeviceLimitReached = false,
    this.playbackId,
    this.title = '',
    this.titlePageUrl,
    this.subtitle,
    this.skipIntroStart,
    this.skipIntroEnd,
    this.nextEpisodeUrl,
    this.nextEpisodeShowTime,
    this.posterUrl,
    this.autoplayEnabled = true,
    this.autoplayCountdown = 5,
    this.seasons = const [],
    this.episodes = const [],
    this.qualities,
    this.downloadOptions = const [],
    this.watchHistoryAction,
    this.watchHistoryTitle,
    this.watchHistoryEpisode,
    this.watchHistoryType,
    this.watchHistorySection,
    this.watchHistorySeason,
    this.resumePercentage,
    this.isPartial = false,
  });

  WatchPageData copyWith({
    String? streamUrl,
    String? streamReferer,
    bool? isDeviceLimitReached,
    String? playbackId,
    String? title,
    String? titlePageUrl,
    String? subtitle,
    double? skipIntroStart,
    double? skipIntroEnd,
    String? nextEpisodeUrl,
    double? nextEpisodeShowTime,
    String? posterUrl,
    bool? autoplayEnabled,
    int? autoplayCountdown,
    List<Season>? seasons,
    List<Episode>? episodes,
    Map<String, String>? qualities,
    List<DownloadOption>? downloadOptions,
    String? watchHistoryAction,
    String? watchHistoryTitle,
    String? watchHistoryEpisode,
    String? watchHistoryType,
    String? watchHistorySection,
    String? watchHistorySeason,
    double? resumePercentage,
    bool? isPartial,
  }) {
    return WatchPageData(
      streamUrl: streamUrl ?? this.streamUrl,
      streamReferer: streamReferer ?? this.streamReferer,
      isDeviceLimitReached:
          isDeviceLimitReached ?? this.isDeviceLimitReached,
      playbackId: playbackId ?? this.playbackId,
      title: title ?? this.title,
      titlePageUrl: titlePageUrl ?? this.titlePageUrl,
      subtitle: subtitle ?? this.subtitle,
      skipIntroStart: skipIntroStart ?? this.skipIntroStart,
      skipIntroEnd: skipIntroEnd ?? this.skipIntroEnd,
      nextEpisodeUrl: nextEpisodeUrl ?? this.nextEpisodeUrl,
      nextEpisodeShowTime: nextEpisodeShowTime ?? this.nextEpisodeShowTime,
      posterUrl: posterUrl ?? this.posterUrl,
      autoplayEnabled: autoplayEnabled ?? this.autoplayEnabled,
      autoplayCountdown: autoplayCountdown ?? this.autoplayCountdown,
      seasons: seasons ?? this.seasons,
      episodes: episodes ?? this.episodes,
      qualities: qualities ?? this.qualities,
      downloadOptions: downloadOptions ?? this.downloadOptions,
      watchHistoryAction: watchHistoryAction ?? this.watchHistoryAction,
      watchHistoryTitle: watchHistoryTitle ?? this.watchHistoryTitle,
      watchHistoryEpisode: watchHistoryEpisode ?? this.watchHistoryEpisode,
      watchHistoryType: watchHistoryType ?? this.watchHistoryType,
      watchHistorySection: watchHistorySection ?? this.watchHistorySection,
      watchHistorySeason: watchHistorySeason ?? this.watchHistorySeason,
      resumePercentage: resumePercentage ?? this.resumePercentage,
      isPartial: isPartial ?? this.isPartial,
    );
  }

  bool get hasSkipIntro => skipIntroStart != null && skipIntroEnd != null;
  bool get hasNextEpisode =>
      nextEpisodeUrl != null && nextEpisodeUrl!.isNotEmpty;
  bool get hasAutoplay => hasNextEpisode && autoplayEnabled;
}
