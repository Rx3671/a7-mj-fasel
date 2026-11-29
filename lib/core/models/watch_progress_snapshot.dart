class WatchProgressSnapshot {
  final String key;
  final String playbackId;
  final String titleId;
  final String type;
  final String section;
  final String? season;
  final String episode;
  final double position;
  final int percent;
  final int updatedAt;
  final bool sent;

  WatchProgressSnapshot({
    required this.key,
    required this.playbackId,
    required this.titleId,
    required this.type,
    required this.section,
    this.season,
    required this.episode,
    required this.position,
    required this.percent,
    required this.updatedAt,
    this.sent = false,
  });

  Map<String, dynamic> toMap() {
    return {
      'key': key,
      'playbackId': playbackId,
      'titleId': titleId,
      'type': type,
      'section': section,
      'season': season,
      'episode': episode,
      'position': position,
      'percent': percent,
      'updatedAt': updatedAt,
      'sent': sent,
    };
  }

  factory WatchProgressSnapshot.fromMap(Map<String, dynamic> map) {
    return WatchProgressSnapshot(
      key: map['key'] ?? '',
      playbackId: map['playbackId'] ?? '',
      titleId: map['titleId'] ?? '',
      type: map['type'] ?? '',
      section: map['section'] ?? '',
      season: map['season'],
      episode: map['episode'] ?? '',
      position: (map['position'] ?? 0.0).toDouble(),
      percent: map['percent'] ?? 0,
      updatedAt: map['updatedAt'] ?? 0,
      sent: map['sent'] ?? false,
    );
  }

  WatchProgressSnapshot copyWith({bool? sent}) {
    return WatchProgressSnapshot(
      key: key,
      playbackId: playbackId,
      titleId: titleId,
      type: type,
      section: section,
      season: season,
      episode: episode,
      position: position,
      percent: percent,
      updatedAt: updatedAt,
      sent: sent ?? this.sent,
    );
  }
}
