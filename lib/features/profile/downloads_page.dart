import 'dart:io';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/core/utils/top_notification.dart';
import 'package:fasel_plus/features/player/video_player_page.dart';
import 'package:fasel_plus/core/widgets/app_cached_image.dart';
import 'package:fasel_plus/core/widgets/app_back_button.dart';
import 'package:fasel_plus/core/widgets/app_loading_line.dart';

class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key});

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  String? _selectedTitle;
  String? _selectedSeason;

  @override
  void initState() {
    super.initState();
    DownloadManager().init();
  }

  // --- Grouping Logic ---

  Map<String, Map<String, List<DownloadTask>>> _getGroupedTasks(
    List<DownloadTask> tasks,
  ) {
    final Map<String, Map<String, List<DownloadTask>>> grouped = {};

    for (var task in tasks) {
      final title = task.title;
      final subtitle = task.subtitle;

      // Extract season
      String season = "الحلقات";
      final match = RegExp(r'الموسم\s*(\d+)').firstMatch(subtitle);
      if (match != null) {
        season = "الموسم ${match.group(1)}";
      } else if (subtitle.isEmpty) {
        season = "فيلم";
      }

      grouped.putIfAbsent(title, () => {});
      grouped[title]!.putIfAbsent(season, () => []);
      grouped[title]![season]!.add(task);
    }

    return grouped;
  }

  void _playLocalVideo(DownloadTask task) async {
    // 1. Check basic state
    if (task.state != DownloadState.completed) {
      if (!mounted) return;
      TopNotification.show(
        context,
        message: 'التحميل غير مكتمل، يرجى الانتظار حتى انتهاء التحميل',
        type: NotificationType.warning,
      );
      return;
    }

    if (task.savePath.isEmpty) {
      if (!mounted) return;
      TopNotification.show(
        context,
        message: 'مسار الملف غير معروف، جرب إعادة التحميل',
        type: NotificationType.error,
      );
      return;
    }

    final file = File(task.savePath);

    // 2. Check existence
    if (!await file.exists()) {
      if (!mounted) return;
      TopNotification.show(
        context,
        message: 'الملف غير موجود على الجهاز، ربما تم حذفه يدوياً',
        type: NotificationType.error,
      );
      return;
    }

    // 3. Check for corruption (size check)
    final int actualSize = await file.length();

    // Very small files (< 500KB) are likely not valid video files (error pages or failed headers)
    if (actualSize < 1024 * 500) {
      if (!mounted) return;
      TopNotification.show(
        context,
        message: 'ملف الفيديو تالف أو غير صالح (حجمه صغير جداً)',
        type: NotificationType.error,
      );
      return;
    }

    // 4. Check for incompleteness (if totalBytes is recorded)
    if (task.totalBytes > 0 && actualSize < task.totalBytes) {
      if (!mounted) return;
      TopNotification.show(
        context,
        message: 'الملف غير مكتمل (مساحته الفعلية أقل مما تم تحميله)',
        type: NotificationType.error,
      );
      return;
    }

    if (!mounted) return;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => VideoPlayerPage(
          service: FaselService(),
          watchUrl: 'file://${task.savePath}',
          title: task.title,
          subtitle: task.subtitle,
          posterUrl: task.posterUrl,
          isLocalPage: true,
          dataType: task.subtitle.isNotEmpty ? 'series' : 'movie',
        ),
      ),
    );
  }

  // --- Status Logic ---

  String _getGroupStatus(List<DownloadTask> tasks) {
    if (tasks.any((t) => t.state == DownloadState.downloading)) {
      return "جاري التحميل...";
    }
    if (tasks.any((t) => t.state == DownloadState.queued)) {
      return "في الانتظار...";
    }
    if (tasks.any((t) => t.state == DownloadState.failed)) {
      return "خطأ في التحميل";
    }
    if (tasks.any((t) => t.state == DownloadState.paused)) {
      return "متوقف مؤقتاً";
    }

    final completedCount = tasks
        .where((t) => t.state == DownloadState.completed)
        .length;
    return "$completedCount حلقة محملة";
  }

  // --- UI Builders ---

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _selectedSeason == null && _selectedTitle == null,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;

        if (_selectedSeason != null) {
          setState(() => _selectedSeason = null);
        } else if (_selectedTitle != null) {
          setState(() => _selectedTitle = null);
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          title: Text(
            _selectedTitle ?? 'التحميلات',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          backgroundColor: Colors.black,
          automaticallyImplyLeading: false,
          elevation: 0,
          leading: AppBackButton(
            onPressed: () {
              if (_selectedSeason != null) {
                setState(() => _selectedSeason = null);
              } else if (_selectedTitle != null) {
                setState(() => _selectedTitle = null);
              } else {
                Navigator.pop(context);
              }
            },
          ),
        ),
        body: AnimatedBuilder(
          animation: DownloadManager(),
          builder: (context, _) {
            final tasks = DownloadManager().tasksList;
            if (tasks.isEmpty) {
              return const Center(
                child: Text(
                  'لا توجد تحميلات',
                  style: TextStyle(color: Colors.white54, fontSize: 16),
                ),
              );
            }

            final grouped = _getGroupedTasks(tasks);

            // Level 1: Titles (Series/Movies)
            if (_selectedTitle == null) {
              return _buildTitleList(grouped);
            }

            // Level 2: Seasons (if >1)
            final seriesData = grouped[_selectedTitle]!;
            if (_selectedSeason == null && seriesData.keys.length > 1) {
              return _buildSeasonList(seriesData);
            }

            // Level 3: Episodes
            final seasonToDisplay = _selectedSeason ?? seriesData.keys.first;
            final episodes = seriesData[seasonToDisplay]!;
            return _buildEpisodeList(episodes);
          },
        ),
      ),
    );
  }

  Widget _buildTitleList(Map<String, Map<String, List<DownloadTask>>> grouped) {
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: grouped.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final title = grouped.keys.elementAt(index);
        final seasons = grouped[title]!;

        // Collect all tasks for the title
        final List<DownloadTask> allTasks = [];
        for (var epList in seasons.values) {
          allTasks.addAll(epList);
        }

        final firstTask = allTasks.first;

        return _buildFolderItem(
          title: title,
          subtitle: _getGroupStatus(allTasks),
          posterUrl: firstTask.posterUrl,
          onTap: () => setState(() => _selectedTitle = title),
        );
      },
    );
  }

  Widget _buildSeasonList(Map<String, List<DownloadTask>> seasons) {
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: seasons.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final seasonName = seasons.keys.elementAt(index);
        final episodes = seasons[seasonName]!;
        return _buildFolderItem(
          title: seasonName,
          subtitle: _getGroupStatus(episodes),
          icon: CupertinoIcons.folder_fill,
          onTap: () => setState(() => _selectedSeason = seasonName),
        );
      },
    );
  }

  Widget _buildEpisodeList(List<DownloadTask> episodes) {
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: episodes.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        return _buildDownloadItem(episodes[index]);
      },
    );
  }

  Widget _buildFolderItem({
    required String title,
    required String subtitle,
    String? posterUrl,
    IconData? icon,
    required VoidCallback onTap,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF1C1C1E),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: posterUrl != null && posterUrl.isNotEmpty
                      ? AppCachedImage(
                          imageUrl: posterUrl,
                          width: 60,
                          height: 85,
                          fit: BoxFit.contain,
                        )
                      : Container(
                          width: 60,
                          height: 85,
                          color: Colors.white.withValues(alpha: 0.05),
                          child: Center(
                            child: Icon(
                              icon ?? CupertinoIcons.film,
                              color: Colors.white38,
                              size: 24,
                            ),
                          ),
                        ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  CupertinoIcons.chevron_left,
                  color: Colors.white24,
                  size: 20,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDownloadItem(DownloadTask task) {
    final bool isDownloading =
        task.state == DownloadState.downloading ||
        task.state == DownloadState.queued;
    final bool isPaused = task.state == DownloadState.paused;
    final bool isCompleted = task.state == DownloadState.completed;
    final bool isFailed = task.state == DownloadState.failed;

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF1C1C1E),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Stack(
              alignment: Alignment.center,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: task.posterUrl.isNotEmpty
                      ? AppCachedImage(
                          imageUrl: task.posterUrl,
                          width: 70,
                          height: 100,
                          fit: BoxFit.contain,
                        )
                      : Container(
                          width: 70,
                          height: 100,
                          color: Colors.white.withValues(alpha: 0.05),
                        ),
                ),
                if (isCompleted)
                  IconButton(
                    icon: const Icon(
                      CupertinoIcons.play_circle_fill,
                      color: Colors.white,
                      size: 36,
                    ),
                    onPressed: () => _playLocalVideo(task),
                  ),
              ],
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    task.subtitle.isNotEmpty ? task.subtitle : task.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      _buildBadge(task.qualityLabel),
                      if (task.fileSizeText.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Text(
                          task.fileSizeText,
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (isDownloading || isPaused) ...[
                    AppLoadingLine(
                      value: task.progress,
                      height: 3,
                      color: isPaused
                          ? Colors.white24
                          : Colors.white,
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          task.state == DownloadState.queued
                              ? 'في الانتظار'
                              : isPaused
                              ? 'متوقف'
                              : 'جاري التحميل',
                          style: TextStyle(
                            color: isPaused
                                ? Colors.white38
                                : Colors.white70,
                            fontSize: 10,
                          ),
                        ),
                        Text(
                          '${(task.progress * 100).toInt()}%',
                          style: TextStyle(
                            color: isPaused
                                ? Colors.white38
                                : Colors.white70,
                            fontSize: 10,
                          ),
                        ),
                      ],
                    ),
                  ] else if (isFailed)
                    const Text(
                      'فشل التحميل',
                      style: TextStyle(color: Colors.redAccent, fontSize: 11),
                    )
                  else if (isCompleted)
                    const Text(
                      'مكتمل',
                      style: TextStyle(color: Colors.green, fontSize: 11),
                    ),
                ],
              ),
            ),
            Column(
              children: [
                if (isDownloading)
                  IconButton(
                    icon: const Icon(
                      CupertinoIcons.pause_fill,
                      size: 20,
                      color: Colors.white54,
                    ),
                    onPressed: () => DownloadManager().pauseDownload(task.id),
                  )
                else if (isPaused || isFailed)
                  IconButton(
                    icon: const Icon(
                      CupertinoIcons.play_fill,
                      size: 20,
                      color: Colors.white,
                    ),
                    onPressed: () => DownloadManager().resumeDownload(task.id),
                  ),
                IconButton(
                  icon: const Icon(
                    CupertinoIcons.delete,
                    size: 20,
                    color: Colors.white38,
                  ),
                  onPressed: () => _confirmDelete(task),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBadge(String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white70,
          fontSize: 9,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  void _confirmDelete(DownloadTask task) {
    TopNotification.show(
      context,
      title: 'حذف التحميل',
      message: 'هل أنت متأكد من حذف هذا الملف؟',
      type: NotificationType.warning,
      actionLabel: 'حذف',
      onAction: () {
        DownloadManager().deleteDownload(task.id);
        // If the last episode in a season/title is deleted, the grouping will auto-update
        // because we are using AnimatedBuilder on DownloadManager.
      },
    );
  }
}

