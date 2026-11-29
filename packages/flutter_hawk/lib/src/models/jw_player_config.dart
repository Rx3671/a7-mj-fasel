/// JWPlayer-specific data models extracted from page configurations.
///
/// These models represent the normalised output of the JWPlayer extraction
/// pipeline. Raw JS config objects are mapped into these strongly-typed
/// structures for safe downstream consumption.
library;

import 'media_source.dart';

/// Top-level JWPlayer configuration extracted from a page.
class JWPlayerConfig {
  /// Playlist items (a page may host multiple videos).
  final List<JWPlaylistItem> playlist;

  /// Top-level sources (when there is no playlist array).
  final List<MediaSource> sources;

  /// Poster / thumbnail image URL.
  final String? image;

  /// Video title.
  final String? title;

  /// Video description.
  final String? description;

  /// The raw config map extracted from the page (for advanced consumers).
  final Map<String, dynamic>? rawConfig;

  const JWPlayerConfig({
    this.playlist = const [],
    this.sources = const [],
    this.image,
    this.title,
    this.description,
    this.rawConfig,
  });

  /// All media sources across both top-level and playlist items,
  /// sorted by priority (highest first).
  List<MediaSource> get allSources {
    final all = <MediaSource>[
      ...sources,
      for (final item in playlist) ...item.sources,
    ];
    all.sort((a, b) => b.priority.compareTo(a.priority));
    return all;
  }

  /// Best single source (highest priority).
  MediaSource? get bestSource {
    final all = allSources;
    return all.isNotEmpty ? all.first : null;
  }

  bool get isEmpty => sources.isEmpty && playlist.isEmpty;
  bool get isNotEmpty => !isEmpty;

  @override
  String toString() =>
      'JWPlayerConfig(sources: ${sources.length}, playlist: ${playlist.length}, '
      'title: $title)';
}

/// A single item in a JWPlayer playlist.
class JWPlaylistItem {
  final String? title;
  final String? description;
  final String? image;
  final List<MediaSource> sources;
  final List<JWTrack> tracks;
  final Duration? startTime;

  const JWPlaylistItem({
    this.title,
    this.description,
    this.image,
    this.sources = const [],
    this.tracks = const [],
    this.startTime,
  });

  @override
  String toString() =>
      'JWPlaylistItem(title: $title, sources: ${sources.length}, '
      'tracks: ${tracks.length})';
}

/// A track associated with a JWPlayer item (subtitle, chapter, thumbnail).
class JWTrack {
  final String url;
  final JWTrackKind kind;
  final String? label;
  final String? language;
  final bool isDefault;

  const JWTrack({
    required this.url,
    required this.kind,
    this.label,
    this.language,
    this.isDefault = false,
  });

  @override
  String toString() => 'JWTrack($kind, $label, $url)';
}

/// The kind of a JWPlayer track.
enum JWTrackKind {
  subtitle,
  caption,
  chapter,
  thumbnail,
  unknown;

  static JWTrackKind fromString(String? value) {
    if (value == null) return JWTrackKind.unknown;
    switch (value.toLowerCase()) {
      case 'captions':
      case 'caption':
        return JWTrackKind.caption;
      case 'subtitles':
      case 'subtitle':
        return JWTrackKind.subtitle;
      case 'chapters':
      case 'chapter':
        return JWTrackKind.chapter;
      case 'thumbnails':
      case 'thumbnail':
        return JWTrackKind.thumbnail;
      default:
        return JWTrackKind.unknown;
    }
  }
}
