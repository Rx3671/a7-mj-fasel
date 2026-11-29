/// JWPlayer config object parser and normalizer.
///
/// Takes a raw JS config string extracted from `jwplayer().setup({...})`
/// and normalizes it into a valid JSON map. Then maps the parsed data
/// into strongly-typed [JWPlayerConfig] model.
///
/// **Handles**:
/// - Standard JSON configs
/// - JS object literals (unquoted keys)
/// - Single-quoted strings
/// - Trailing commas
/// - JS comments within configs
/// - Escaped characters
library;

import 'dart:convert';

import '../../models/jw_player_config.dart';
import '../../models/media_source.dart';
import '../../js/json_blob_finder.dart';

abstract final class JWConfigParser {
  /// Parses a raw config string into a [JWPlayerConfig].
  ///
  /// The [configStr] should be the content between the braces of
  /// `jwplayer(...).setup({...})` — i.e., the object literal.
  static JWPlayerConfig? parse(String configStr) {
    // Ensure the string is wrapped in braces
    var input = configStr.trim();
    if (!input.startsWith('{')) input = '{$input}';
    if (!input.endsWith('}')) input = '$input}';

    // Try direct JSON parse (fastest path)
    var map = _tryParse(input);

    // Try normalized JS object parse
    if (map == null) {
      final normalized = _normalizeJsObject(input);
      if (normalized != null) {
        map = _tryParse(normalized);
      }
    }

    // Fallback: use JsonBlobFinder
    map ??= JsonBlobFinder.findFirst(
      input,
      requiredKeys: ['file', 'sources', 'playlist'],
    );

    if (map == null) return null;
    return _mapToConfig(map);
  }

  /// Maps a parsed JSON map to a [JWPlayerConfig].
  static JWPlayerConfig _mapToConfig(Map<String, dynamic> map) {
    // Extract top-level sources
    final sources = _extractSources(map);

    // Extract playlist
    final playlist = _extractPlaylist(map);

    // Extract top-level file (shorthand for single source)
    if (sources.isEmpty && map.containsKey('file')) {
      final fileUrl = map['file']?.toString();
      if (fileUrl != null && fileUrl.isNotEmpty) {
        sources.add(MediaSource(
          url: _cleanUrl(fileUrl),
          type: MediaType.fromUrl(fileUrl),
          priority: _priorityFor(fileUrl),
        ));
      }
    }

    return JWPlayerConfig(
      sources: sources,
      playlist: playlist,
      image: _cleanUrl(map['image']?.toString() ?? ''),
      title: map['title']?.toString(),
      description: map['description']?.toString(),
      rawConfig: map,
    );
  }

  /// Extracts sources from a `sources` array in the config.
  static List<MediaSource> _extractSources(Map<String, dynamic> map) {
    final sources = <MediaSource>[];
    final sourcesRaw = map['sources'];

    if (sourcesRaw is List) {
      for (final item in sourcesRaw) {
        if (item is Map<String, dynamic>) {
          final file = item['file']?.toString() ?? item['src']?.toString();
          if (file != null && file.isNotEmpty) {
            sources.add(MediaSource(
              url: _cleanUrl(file),
              type: MediaType.fromUrl(file),
              quality: item['label']?.toString(),
              label: item['label']?.toString(),
              isDrm: item['drm'] != null,
              priority: _priorityFor(file),
            ));
          }
        } else if (item is String && item.isNotEmpty) {
          sources.add(MediaSource(
            url: _cleanUrl(item),
            type: MediaType.fromUrl(item),
            priority: _priorityFor(item),
          ));
        }
      }
    }

    return sources;
  }

  /// Extracts playlist items from a `playlist` array.
  static List<JWPlaylistItem> _extractPlaylist(Map<String, dynamic> map) {
    final items = <JWPlaylistItem>[];
    final playlistRaw = map['playlist'];

    if (playlistRaw is List) {
      for (final item in playlistRaw) {
        if (item is Map<String, dynamic>) {
          items.add(_parsePlaylistItem(item));
        }
      }
    }

    return items;
  }

  /// Parses a single playlist item.
  static JWPlaylistItem _parsePlaylistItem(Map<String, dynamic> item) {
    final sources = _extractSources(item);

    // Handle single `file` property
    if (sources.isEmpty && item.containsKey('file')) {
      final file = item['file']?.toString();
      if (file != null && file.isNotEmpty) {
        sources.add(MediaSource(
          url: _cleanUrl(file),
          type: MediaType.fromUrl(file),
          priority: _priorityFor(file),
        ));
      }
    }

    // Extract tracks
    final tracks = <JWTrack>[];
    final tracksRaw = item['tracks'];
    if (tracksRaw is List) {
      for (final track in tracksRaw) {
        if (track is Map<String, dynamic>) {
          final file = track['file']?.toString();
          if (file != null && file.isNotEmpty) {
            tracks.add(JWTrack(
              url: _cleanUrl(file),
              kind: JWTrackKind.fromString(track['kind']?.toString()),
              label: track['label']?.toString(),
              language: track['language']?.toString(),
              isDefault: track['default'] == true ||
                  track['default'] == 'true',
            ));
          }
        }
      }
    }

    return JWPlaylistItem(
      title: item['title']?.toString(),
      description: item['description']?.toString(),
      image: item['image']?.toString(),
      sources: sources,
      tracks: tracks,
    );
  }

  /// Attempts to parse JSON, returns null on failure.
  static Map<String, dynamic>? _tryParse(String text) {
    try {
      final result = json.decode(text);
      if (result is Map<String, dynamic>) return result;
    } catch (_) {}
    return null;
  }

  /// Normalizes JS object literals to valid JSON.
  static String? _normalizeJsObject(String text) {
    try {
      var s = text;

      // Remove JS comments
      s = s.replaceAll(RegExp(r'//[^\n]*'), '');
      s = s.replaceAll(RegExp(r'/\*.*?\*/', dotAll: true), '');

      // Quote unquoted keys
      s = s.replaceAllMapped(
        RegExp(r'(?<=[\{,]\s*)(\w+)\s*:'),
        (m) => '"${m.group(1)}":',
      );

      // Single quotes → double quotes
      s = s.replaceAllMapped(
        RegExp(r"'([^'\\]*(?:\\.[^'\\]*)*)'"),
        (m) => '"${m.group(1)}"',
      );

      // Remove trailing commas
      s = s.replaceAll(RegExp(r',\s*([}\]])'), r'\1');

      // Handle undefined/null values
      s = s.replaceAll(RegExp(r':\s*undefined'), ': null');

      return s;
    } catch (_) {
      return null;
    }
  }

  /// Cleans and normalizes a URL string.
  static String _cleanUrl(String url) {
    if (url.isEmpty) return url;
    return url
        .replaceAll(r'\/', '/')
        .replaceAll('&amp;', '&')
        .replaceAll('"', '')
        .replaceAll("'", '')
        .trim();
  }

  /// Computes priority score for a media URL.
  static int _priorityFor(String url) {
    final lower = url.toLowerCase();
    int score = 0;
    if (lower.contains('master.m3u8') || lower.contains('playlist.m3u8')) {
      score = 100;
    } else if (lower.contains('.m3u8')) {
      score = 80;
    } else if (lower.contains('.mp4')) {
      score = 60;
    }
    if (lower.contains('1080')) score += 10;
    if (lower.contains('720')) score += 5;
    if (lower.contains('4k') || lower.contains('2160')) score += 15;
    return score;
  }
}
