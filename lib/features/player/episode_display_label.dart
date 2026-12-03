/// Season/episode line shown under the title in the player.
///
/// Numbers always win: after the next episode starts, the viewer must see the
/// new episode number, not the "next episode" wording that opened it.
String? episodeDisplayLine({
  required int? season,
  required int? episode,
  bool isAutoNext = false,
  String? subtitle,
}) {
  if (episode != null) {
    return season != null
        ? 'الموسم $season • الحلقة $episode'
        : 'الحلقة $episode';
  }
  if (isAutoNext || subtitle?.trim() == 'الحلقة التالية') {
    return season != null ? 'الموسم $season • الحلقة التالية' : 'الحلقة التالية';
  }
  return null;
}
