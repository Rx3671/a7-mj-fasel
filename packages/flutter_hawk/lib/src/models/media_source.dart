/// Represents a single extracted media source (HLS, MP4, DASH, etc.).
///
/// Sources are ranked by [priority] — higher values indicate a preferred
/// stream (e.g., master HLS > single-bitrate HLS > MP4).
library;

/// The type / container format of a media source.
enum MediaType {
  hls,
  mp4,
  dash,
  webm,
  unknown;

  static MediaType fromUrl(String url) {
    final lower = url.toLowerCase();
    if (lower.contains('.m3u8')) return MediaType.hls;
    if (lower.contains('.mp4')) return MediaType.mp4;
    if (lower.contains('.mpd')) return MediaType.dash;
    if (lower.contains('.webm')) return MediaType.webm;
    return MediaType.unknown;
  }
}

class MediaSource {
  /// Direct URL to the media resource.
  final String url;

  /// Container / protocol format.
  final MediaType type;

  /// Quality label if available (e.g., "1080p", "720p", "auto").
  final String? quality;

  /// Human-readable label from the source page.
  final String? label;

  /// Whether this source requires DRM for playback.
  final bool isDrm;

  /// Ranking score — higher is better. Used by [UrlUtils.rankSources].
  final int priority;

  const MediaSource({
    required this.url,
    required this.type,
    this.quality,
    this.label,
    this.isDrm = false,
    this.priority = 0,
  });

  @override
  String toString() => 'MediaSource($type, q=$quality, p=$priority, $url)';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MediaSource &&
          runtimeType == other.runtimeType &&
          url == other.url;

  @override
  int get hashCode => url.hashCode;
}
