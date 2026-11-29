/// Specialized JWPlayer extraction pipeline.
///
/// This is the highest-performance extraction path in flutter_hawk.
/// It uses a 5-phase pipeline optimized for speed and minimal overhead:
///
/// 1. **Fingerprint Detection** — O(n) substring scan for JW markers
/// 2. **Script Block Isolation** — Extract only relevant `<script>` blocks
/// 3. **Config Boundary Detection** — Locate `setup({...})` boundaries
/// 4. **Object Normalization** — Convert JS object to valid JSON
/// 5. **Structured Output Mapping** — Map to typed [JWPlayerConfig]
///
/// The pipeline short-circuits at every phase: if fingerprinting fails,
/// no further work is done. If setup() is found, we skip regex fallback.
library;

import '../../models/jw_player_config.dart';
import '../../models/media_source.dart';
import '../../parser/script_isolator.dart';
import '../../utils/pattern_library.dart';
import '../../utils/url_utils.dart';
import '../base_extractor.dart';
import 'jw_config_parser.dart';
import 'jw_fingerprint.dart';

/// Extraction result from the JWPlayer pipeline.
class JWExtractionResult {
  final JWPlayerConfig? config;
  final JWFingerprint fingerprint;
  final Duration duration;
  final String? debugInfo;

  const JWExtractionResult({
    this.config,
    required this.fingerprint,
    this.duration = Duration.zero,
    this.debugInfo,
  });

  bool get isSuccess => config != null && config!.isNotEmpty;
}

class JWPlayerExtractor implements BaseExtractor<JWPlayerConfig?> {
  const JWPlayerExtractor();

  @override
  String get name => 'JWPlayerExtractor';

  /// Executes the full JWPlayer extraction pipeline.
  @override
  Future<JWPlayerConfig?> extract(String html) async {
    final result = await extractDetailed(html);
    return result.config;
  }

  /// Executes the pipeline with detailed diagnostics.
  Future<JWExtractionResult> extractDetailed(String html) async {
    final stopwatch = Stopwatch()..start();

    // ── Phase 1: Fingerprint Detection ──
    final fingerprint = JWFingerprint.scan(html);
    if (fingerprint.confidence == JWConfidence.none) {
      stopwatch.stop();
      return JWExtractionResult(
        fingerprint: fingerprint,
        duration: stopwatch.elapsed,
        debugInfo: 'No JWPlayer fingerprints detected',
      );
    }

    // ── Phase 2: Script Block Isolation ──
    final scripts = ScriptIsolator.extractRelevant(
      html,
      JWFingerprint.relevantMarkers,
    );

    if (scripts.isEmpty) {
      stopwatch.stop();
      return JWExtractionResult(
        fingerprint: fingerprint,
        duration: stopwatch.elapsed,
        debugInfo: 'Fingerprints found but no relevant scripts',
      );
    }

    // ── Phase 3: Config Boundary Detection ──
    JWPlayerConfig? config;

    for (final script in scripts) {
      // Strategy A: Look for jwplayer().setup({...})
      config = _extractFromSetupCall(script.content);
      if (config != null && config.isNotEmpty) break;

      // Strategy B: Look for sources/playlist arrays directly
      config = _extractFromProperties(script.content);
      if (config != null && config.isNotEmpty) break;
    }

    // ── Phase 4: Regex Fallback for URLs ──
    if (config == null || config.isEmpty) {
      config = _extractFromRegex(html, scripts);
    }

    stopwatch.stop();

    return JWExtractionResult(
      config: config,
      fingerprint: fingerprint,
      duration: stopwatch.elapsed,
      debugInfo: config != null && config.isNotEmpty
          ? 'Extracted ${config.allSources.length} sources'
          : 'No JWPlayer config could be extracted',
    );
  }

  /// Phase 3A: Extracts config from `jwplayer(...).setup({...})` pattern.
  JWPlayerConfig? _extractFromSetupCall(String script) {
    final setupMatch = PatternLibrary.jwPlayerSetup.firstMatch(script);
    if (setupMatch == null) return null;

    // Find the opening brace of the config object
    final configStart = setupMatch.end;
    if (configStart >= script.length) return null;

    // Use brace-matching to find the complete config object
    final configStr = _matchBracedBlock(script, configStart - 1);
    if (configStr == null) return null;

    return JWConfigParser.parse(configStr);
  }

  /// Phase 3B: Extracts from inline `sources:` or `playlist:` properties.
  JWPlayerConfig? _extractFromProperties(String script) {
    final sources = <MediaSource>[];

    // Look for `file:` properties with media URLs
    for (final match in PatternLibrary.fileProperty.allMatches(script)) {
      final url = match.group(1);
      if (url != null && _isMediaUrl(url)) {
        sources.add(MediaSource(
          url: UrlUtils.normalize(url),
          type: MediaType.fromUrl(url),
          priority: _priorityFor(url),
        ));
      }
    }

    if (sources.isEmpty) return null;

    // Try to extract additional metadata
    final imageMatch = PatternLibrary.imageProperty.firstMatch(script);
    final titleMatch = PatternLibrary.titleProperty.firstMatch(script);

    // Extract tracks
    final tracks = _extractTracks(script);

    return JWPlayerConfig(
      sources: sources,
      image: imageMatch?.group(1),
      title: titleMatch?.group(1),
      playlist: tracks.isNotEmpty
          ? [
              JWPlaylistItem(
                sources: sources,
                tracks: tracks,
                title: titleMatch?.group(1),
                image: imageMatch?.group(1),
              ),
            ]
          : [],
    );
  }

  /// Phase 4: Regex fallback — scan for media URLs in relevant scripts.
  JWPlayerConfig? _extractFromRegex(
    String html,
    List<ScriptBlock> scripts,
  ) {
    final scriptContent = scripts.map((s) => s.content).join('\n');
    final sources = <MediaSource>[];

    // M3U8 in property assignments
    for (final match in PatternLibrary.m3u8InProperty.allMatches(scriptContent)) {
      final url = match.group(1);
      if (url != null) {
        sources.add(MediaSource(
          url: UrlUtils.normalize(url),
          type: MediaType.hls,
          priority: _priorityFor(url),
        ));
      }
    }

    // MP4 in property assignments
    for (final match in PatternLibrary.mp4InProperty.allMatches(scriptContent)) {
      final url = match.group(1);
      if (url != null) {
        sources.add(MediaSource(
          url: UrlUtils.normalize(url),
          type: MediaType.mp4,
          priority: _priorityFor(url),
        ));
      }
    }

    // Global M3U8 fallback (handles escaped URLs)
    if (sources.isEmpty) {
      for (final match in PatternLibrary.m3u8Global.allMatches(html)) {
        final url = match.group(1);
        if (url != null) {
          sources.add(MediaSource(
            url: UrlUtils.normalize(url),
            type: MediaType.hls,
            priority: _priorityFor(url),
          ));
        }
      }
    }

    if (sources.isEmpty) return null;

    // Deduplicate and sort by priority
    final unique = sources.toSet().toList()
      ..sort((a, b) => b.priority.compareTo(a.priority));

    return JWPlayerConfig(sources: unique);
  }

  /// Extracts track information from script content.
  List<JWTrack> _extractTracks(String script) {
    final tracks = <JWTrack>[];

    // Look for tracks array
    if (!script.contains('tracks')) return tracks;

    // Find file URLs within track contexts
    final trackKinds = PatternLibrary.trackKindProperty.allMatches(script);
    final trackLabels = PatternLibrary.trackLabelProperty.allMatches(script);

    // Simple heuristic: pair up consecutive kind/file/label matches
    for (final fileMatch in PatternLibrary.fileProperty.allMatches(script)) {
      final url = fileMatch.group(1);
      if (url == null || _isMediaUrl(url)) continue; // Skip media files

      // Check if this is likely a track file (subtitle, etc.)
      if (url.contains('.vtt') ||
          url.contains('.srt') ||
          url.contains('.ass') ||
          url.contains('subtitle') ||
          url.contains('caption')) {
        tracks.add(JWTrack(
          url: UrlUtils.normalize(url),
          kind: JWTrackKind.subtitle,
          label: trackLabels.isNotEmpty ? trackLabels.first.group(1) : null,
        ));
      }
    }

    // Suppress unused variable warnings
    assert(trackKinds.toString().isNotEmpty || true);

    return tracks;
  }

  /// Matches a `{...}` block starting at [start] with brace counting.
  String? _matchBracedBlock(String text, int start) {
    if (start < 0 || start >= text.length) return null;

    // Find the opening brace at or after start
    var braceStart = start;
    while (braceStart < text.length && text[braceStart] != '{') {
      braceStart++;
    }
    if (braceStart >= text.length) return null;

    var depth = 0;
    var inString = false;
    String? stringChar;
    var escaped = false;

    for (var i = braceStart; i < text.length; i++) {
      final c = text[i];

      if (escaped) {
        escaped = false;
        continue;
      }
      if (c == '\\') {
        escaped = true;
        continue;
      }
      if (inString) {
        if (c == stringChar) {
          inString = false;
          stringChar = null;
        }
        continue;
      }
      if (c == '"' || c == "'" || c == '`') {
        inString = true;
        stringChar = c;
        continue;
      }
      if (c == '{') depth++;
      if (c == '}') {
        depth--;
        if (depth == 0) {
          return text.substring(braceStart, i + 1);
        }
      }
    }

    return null;
  }

  bool _isMediaUrl(String url) {
    final lower = url.toLowerCase();
    return lower.contains('.m3u8') ||
        lower.contains('.mp4') ||
        lower.contains('.mpd') ||
        lower.contains('.webm');
  }

  int _priorityFor(String url) {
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
    return score;
  }
}
