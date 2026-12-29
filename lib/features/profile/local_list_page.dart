import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/core/widgets/app_cached_image.dart';
import 'package:fasel_plus/features/player/video_player_page.dart';
import 'package:fasel_plus/features/player/shooflive_player_page.dart';
import 'package:fasel_plus/services/services.dart';

/// Local list screen for the watch lists.
///
/// [mode] decides what is listed: resume points, finished titles, or the
/// watchlist. All three read the device stores, so the screen stays the same
/// when the backing store is swapped for a private server later.
enum LocalListMode { continueWatching, finished, watchlist, history }

class LocalListPage extends StatefulWidget {
  const LocalListPage({super.key, required this.mode});

  final LocalListMode mode;

  @override
  State<LocalListPage> createState() => _LocalListPageState();
}

class _LocalListPageState extends State<LocalListPage> {
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    // Brief settle so the async stores are always read after a frame.
    await Future<void>.delayed(const Duration(milliseconds: 60));
    if (mounted) setState(() => _loading = false);
  }

  String get _title => switch (widget.mode) {
    LocalListMode.continueWatching => 'متابعة المشاهدة',
    LocalListMode.finished => 'تمت مشاهدتها',
    LocalListMode.watchlist => 'المفضلة',
    LocalListMode.history => 'سجل المشاهدة',
  };

  String get _emptyText => switch (widget.mode) {
    LocalListMode.continueWatching => 'لا يوجد عنوان قيد المشاهدة',
    LocalListMode.finished => 'لا يوجد عنوان مكتمل',
    LocalListMode.watchlist => 'المفضلة فارغة',
    LocalListMode.history => 'سجل المشاهدة فارغ',
  };

  /// Local playback records are retained until the viewer removes them.
  String? get _retentionNotice => switch (widget.mode) {
    LocalListMode.continueWatching => 'تُحفظ محليًا حتى تحذفها يدويًا',
    LocalListMode.finished => 'تُحفظ محليًا حتى تحذفها يدويًا',
    LocalListMode.history => 'تُحفظ السجلات محليًا حتى تحذفها يدويًا',
    LocalListMode.watchlist => null,
  };

  Widget _noticeBar(String text) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          const Icon(CupertinoIcons.time, size: 14, color: AppColors.textMuted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                color: AppColors.textMuted,
                fontSize: 11.5,
                height: 1.35,
                fontFamily: 'ThmanyahSans',
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<List<_Row>> _rows() async {
    switch (widget.mode) {
      case LocalListMode.continueWatching:
        final list = await ResumeStore.all();
        return list
            .map(
              (e) => _Row(
                key: e.key,
                title: e.title,
                poster: e.posterUrl,
                subtitle: _resumeLabel(e),
                progress: e.fraction,
                watchUrl: e.watchUrl,
                season: e.season,
                episode: e.episode,
                isSeries: e.isSeries,
              ),
            )
            .toList();

      case LocalListMode.finished:
        final list = await ResumeStore.finished();
        return list
            .map(
              (e) => _Row(
                key: e.key,
                title: e.title,
                poster: e.posterUrl,
                subtitle: _episodeLabel(e.season, e.episode),
                watchUrl: e.watchUrl,
                season: e.season,
                episode: e.episode,
                isSeries: e.isSeries,
              ),
            )
            .toList();

      case LocalListMode.watchlist:
        final list = await WatchlistStore.all();
        return list
            .map(
              (m) => _Row(
                key: m.contentUrl,
                title: m.title,
                poster: m.imageUrl,
                url: m.contentUrl,
              ),
            )
            .toList();

      case LocalListMode.history:
        // Everything this device has played: a content list, not a timeline.
        // The stored position is intentionally not shown here; continue-watching
        // is the screen that shows where playback stopped.
        final resume = await ResumeStore.all();
        final done = await ResumeStore.finished();
        return [
          ...resume.map(
            (e) => _Row(
              key: 'r:${e.key}',
              title: e.title,
              poster: e.posterUrl,
              subtitle: _episodeLabel(e.season, e.episode),
              watchUrl: e.watchUrl,
              season: e.season,
              episode: e.episode,
              isSeries: e.isSeries,
            ),
          ),
          ...done.map(
            (e) => _Row(
              key: 'f:${e.key}',
              title: e.title,
              poster: e.posterUrl,
              subtitle: [
                if (_episodeLabel(e.season, e.episode).isNotEmpty)
                  _episodeLabel(e.season, e.episode),
                'مكتمل',
              ].join(' • '),
              watchUrl: e.watchUrl,
              season: e.season,
              episode: e.episode,
              isSeries: e.isSeries,
            ),
          ),
        ];
    }
  }

  /// Opens the exact episode/film with its position; the player then resumes
  /// from the stored time instead of starting over.
  Future<void> _open(_Row row) async {
    final url = row.watchUrl;
    if (url == null || url.isEmpty || widget.mode == LocalListMode.watchlist) {
      return;
    }
    final episodeLabel = _episodeLabel(row.season, row.episode);
    final uri = Uri.tryParse(url);
    if (uri != null && ShoofliveService.isShoofliveUrl(uri)) {
      await Navigator.push(
        context,
        CupertinoPageRoute(
          builder: (_) => ShooflivePlayerPage(
            service: FaselService(),
            episodeUrl: url,
            title: row.title,
            episodeTitle: episodeLabel.isEmpty ? 'الحلقة' : episodeLabel,
            posterUrl: row.poster,
            season: row.season,
            episode: row.episode,
            shoofliveService: FaselService().shooflive,
          ),
        ),
      );
    } else {
      await Navigator.push(
        context,
        CupertinoPageRoute(
          builder: (_) => VideoPlayerPage(
            service: FaselService(),
            watchUrl: url,
            title: row.title,
            subtitle: episodeLabel.isEmpty ? null : episodeLabel,
            posterUrl: row.poster,
            dataType: row.isSeries ? 'series' : 'movie',
            season: row.season,
            episode: row.episode,
          ),
        ),
      );
    }
    if (mounted) await _load();
  }

  String _episodeLabel(int? season, int? episode) {
    if (season == null && episode == null) return '';
    final parts = <String>[];
    if (season != null) parts.add('الموسم $season');
    if (episode != null) parts.add('الحلقة $episode');
    return parts.join(' • ');
  }

  String _resumeLabel(ResumeEntry e) {
    final pos = Duration(milliseconds: e.positionMs);
    final m = pos.inMinutes;
    final clock =
        '${m.toString().padLeft(2, '0')}:'
        '${(pos.inSeconds % 60).toString().padLeft(2, '0')}';
    final ep = _episodeLabel(e.season, e.episode);
    return ep.isEmpty ? 'توقّفت عند $clock' : '$ep • توقّفت عند $clock';
  }

  Future<void> _delete(_Row row) async {
    switch (widget.mode) {
      case LocalListMode.watchlist:
        await WatchlistStore.remove(row.key);
      case LocalListMode.continueWatching:
        await ResumeStore.remove(row.key);
      case LocalListMode.finished:
        await ResumeStore.unmarkFinished(row.key);
      case LocalListMode.history:
        if (row.key.startsWith('r:')) {
          await ResumeStore.remove(row.key.substring(2));
        } else if (row.key.startsWith('f:')) {
          await ResumeStore.unmarkFinished(row.key.substring(2));
        }
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.background,
          surfaceTintColor: Colors.transparent,
          foregroundColor: AppColors.textPrimary,
          elevation: 0,
          centerTitle: true,
          title: Text(
            _title,
            style: const TextStyle(fontFamily: 'ThmanyahSans', fontSize: 18),
          ),
        ),
        body: FutureBuilder<List<_Row>>(
          future: _rows(),
          builder: (context, snap) {
            if (_loading && !snap.hasData) {
              return const Center(
                child: CupertinoActivityIndicator(radius: 14),
              );
            }
            final rows = snap.data ?? const <_Row>[];
            final notice = _retentionNotice;
            if (rows.isEmpty) {
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      CupertinoIcons.list_bullet,
                      color: AppColors.textMuted,
                      size: 42,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _emptyText,
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontFamily: 'ThmanyahSans',
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              );
            }
            return Column(
              children: [
                if (notice != null) _noticeBar(notice),
                Expanded(
                  child: ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: rows.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (context, i) => _tile(rows[i]),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _tile(_Row row) {
    return Dismissible(
      key: ValueKey(row.key),
      direction: DismissDirection.endToStart,
      onDismissed: (_) => _delete(row),
      background: Container(
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.only(left: 20),
        decoration: BoxDecoration(
          color: AppColors.accent.withValues(alpha: 0.58),
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Icon(CupertinoIcons.delete, color: Colors.white),
      ),
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.border.withValues(alpha: 0.82)),
        ),
        padding: const EdgeInsets.all(10),
        child: GestureDetector(
          onTap: () => _open(row),
          behavior: HitTestBehavior.opaque,
          child: Row(
            children: [
              SizedBox(
                width: 64,
                height: 92,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: ColoredBox(
                        color: AppColors.surface,
                        child: AppCachedImage(
                          imageUrl: row.poster ?? '',
                          fit: BoxFit.contain,
                        ),
                      ),
                    ),
                    // Removes this item from the history/continue list.
                    Positioned(
                      top: -6,
                      left: -6,
                      child: GestureDetector(
                        onTap: () => _delete(row),
                        child: Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            color: AppColors.background.withValues(alpha: 0.88),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.14),
                            ),
                          ),
                          child: const Icon(
                            CupertinoIcons.xmark,
                            color: Colors.white,
                            size: 12,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      row.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        fontFamily: 'ThmanyahSans',
                      ),
                    ),
                    if (row.subtitle.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        row.subtitle,
                        style: const TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 12,
                          fontFamily: 'ThmanyahSans',
                        ),
                      ),
                    ],
                    if (row.progress != null) ...[
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: row.progress,
                          minHeight: 4,
                          backgroundColor: Colors.white12,
                          valueColor: const AlwaysStoppedAnimation(
                            AppColors.primary,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Row {
  _Row({
    required this.key,
    required this.title,
    required this.poster,
    this.subtitle = '',
    this.progress,
    this.url,
    this.watchUrl,
    this.season,
    this.episode,
    this.isSeries = false,
  });

  final String key;
  final String title;
  final String? poster;
  final String subtitle;
  final double? progress;
  final String? url;
  final String? watchUrl;
  final int? season;
  final int? episode;
  final bool isSeries;
}
