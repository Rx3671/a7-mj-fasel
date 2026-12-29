import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/core/widgets/app_cached_image.dart';
import 'package:fasel_plus/core/widgets/content_column.dart';
import 'package:fasel_plus/services/episode_reminder_service.dart';
import 'package:fasel_plus/services/series_schedule_service.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/features/details/details_page.dart';

/// A weekly episode calendar with a simple, poster-first two-column layout.
class SeriesSchedulePage extends StatefulWidget {
  const SeriesSchedulePage({
    super.key,
    required this.service,
    this.profile,
    this.scheduleService,
    this.reminderService,
    this.prefetchedEntries,
    @visibleForTesting this.initialDate,
    @visibleForTesting this.reminderLoader,
  });

  final FaselService service;
  final UserProfile? profile;
  final SeriesScheduleService? scheduleService;
  final EpisodeReminderService? reminderService;
  final Future<List<SeriesScheduleEntry>>? prefetchedEntries;

  @visibleForTesting
  final DateTime? initialDate;

  @visibleForTesting
  final Future<List<EpisodeReminder>> Function()? reminderLoader;

  @override
  State<SeriesSchedulePage> createState() => _SeriesSchedulePageState();
}

class _SeriesSchedulePageState extends State<SeriesSchedulePage> {
  static const List<String> _weekdayNames = [
    '',
    'الإثنين',
    'الثلاثاء',
    'الأربعاء',
    'الخميس',
    'الجمعة',
    'السبت',
    'الأحد',
  ];

  late final SeriesScheduleService _scheduleService;
  late final EpisodeReminderService _reminderService;
  late final DateTime _referenceDate;
  late int _selectedWeekday;
  List<SeriesScheduleEntry> _entries = const [];
  List<EpisodeReminder> _reminders = const [];
  bool _showFollowingOnly = false;
  bool _loading = false;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    _scheduleService =
        widget.scheduleService ??
        SeriesScheduleService(shoofliveService: widget.service.shooflive);
    _reminderService =
        widget.reminderService ?? EpisodeReminderService.instance;
    final date = widget.initialDate ?? DateTime.now();
    _referenceDate = DateTime(date.year, date.month, date.day);
    _selectedWeekday = _referenceDate.weekday;
    unawaited(_load());
  }

  Future<void> _load({bool forceRefresh = false}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _loadFailed = false;
    });

    final reminderFuture = Future<List<EpisodeReminder>>.sync(
      () => widget.reminderLoader?.call() ?? _reminderService.loadAndSync(),
    ).catchError((Object _) => <EpisodeReminder>[]);

    try {
      final scheduleFuture = forceRefresh
          ? _scheduleService.fetchWeeklySchedule(forceRefresh: true)
          : widget.prefetchedEntries ?? _scheduleService.fetchWeeklySchedule();
      final entries = await scheduleFuture;
      final reminders = await reminderFuture;
      if (!mounted) return;
      setState(() {
        _entries = SeriesScheduleService.deduplicateEntries(entries);
        _reminders = reminders;
        _loading = false;
      });
    } catch (_) {
      final reminders = await reminderFuture;
      if (!mounted) return;
      setState(() {
        _reminders = reminders;
        _loadFailed = true;
        _loading = false;
      });
    }
  }

  List<SeriesScheduleEntry> get _visibleEntries {
    final candidates = _showFollowingOnly
        ? _reminders
              .where((reminder) => reminder.enabled)
              .map((reminder) => reminder.scheduleEntry)
        : _entries.where((entry) => entry.weekday == _selectedWeekday);
    final uniqueEntries = SeriesScheduleService.deduplicateEntries(candidates);
    final seenPosters = <String>{};
    return uniqueEntries
        .where((entry) {
          final posterKey = entry.posterUrl
              .trim()
              .toLowerCase()
              .split(RegExp(r'[?#]'))
              .first;
          return posterKey.isEmpty || seenPosters.add(posterKey);
        })
        .toList(growable: false);
  }

  int get _activeReminderCount => SeriesScheduleService.deduplicateEntries(
    _reminders
        .where((reminder) => reminder.enabled)
        .map((reminder) => reminder.scheduleEntry),
  ).length;

  @override
  Widget build(BuildContext context) {
    final entries = _visibleEntries;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: ContentColumn(
            maxWidth: 760,
            child: RefreshIndicator(
              color: AppColors.accent,
              backgroundColor: AppColors.surfaceElevated,
              onRefresh: () => _load(forceRefresh: true),
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.md,
                      AppSpacing.sm,
                      AppSpacing.md,
                      0,
                    ),
                    sliver: SliverList.list(
                      children: [
                        _buildHeader(),
                        const SizedBox(height: AppSpacing.lg),
                        _buildViewSelector(_activeReminderCount),
                        if (!_showFollowingOnly) ...[
                          const SizedBox(height: AppSpacing.lg),
                          _buildWeekHeading(),
                          const SizedBox(height: AppSpacing.sm),
                        ],
                      ],
                    ),
                  ),
                  if (!_showFollowingOnly)
                    SliverPadding(
                      padding: const EdgeInsets.only(bottom: AppSpacing.lg),
                      sliver: SliverToBoxAdapter(child: _buildWeekStrip()),
                    ),
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      AppSpacing.md,
                      _showFollowingOnly ? AppSpacing.lg : 0,
                      AppSpacing.md,
                      AppSpacing.lg,
                    ),
                    sliver: SliverToBoxAdapter(
                      child: _buildSectionHeading(entries.length),
                    ),
                  ),
                  if (_loadFailed && _entries.isNotEmpty && !_showFollowingOnly)
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.md,
                        0,
                        AppSpacing.md,
                        AppSpacing.md,
                      ),
                      sliver: SliverToBoxAdapter(child: _buildStaleMessage()),
                    ),
                  _buildScheduleSliver(entries),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.md,
                      AppSpacing.lg,
                      AppSpacing.md,
                      AppSpacing.xl,
                    ),
                    sliver: SliverToBoxAdapter(child: _buildFootnote()),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        _RoundActionButton(
          key: const ValueKey('schedule-back-button'),
          icon: CupertinoIcons.chevron_right,
          semanticLabel: 'رجوع',
          onTap: () => Navigator.of(context).maybePop(),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'مواعيد الحلقات',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.display.copyWith(fontSize: 26),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildViewSelector(int activeReminderCount) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.xxs),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Row(
        children: [
          Expanded(
            child: _ViewTab(
              label: 'الجدول',
              icon: CupertinoIcons.calendar,
              selected: !_showFollowingOnly,
              onTap: () => setState(() => _showFollowingOnly = false),
            ),
          ),
          Expanded(
            child: _ViewTab(
              label: 'متابعاتي',
              icon: CupertinoIcons.bookmark,
              selected: _showFollowingOnly,
              count: activeReminderCount,
              onTap: () => setState(() => _showFollowingOnly = true),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWeekHeading() {
    return Row(
      children: [
        Expanded(
          child: Text(
            'اختر يوم العرض',
            style: AppTypography.title.copyWith(fontSize: 15),
          ),
        ),
        Text('هذا الأسبوع', style: AppTypography.label.copyWith(fontSize: 11)),
      ],
    );
  }

  Widget _buildWeekStrip() {
    final dates = List<DateTime>.generate(
      7,
      (index) => DateTime(
        _referenceDate.year,
        _referenceDate.month,
        _referenceDate.day + index,
      ),
      growable: false,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final dayWidth = ((constraints.maxWidth - 12) / 7)
            .clamp(38.0, 54.0)
            .toDouble();
        return SizedBox(
          height: 76,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var index = 0; index < dates.length; index++) ...[
                SizedBox(
                  width: dayWidth,
                  child: _WeekdayChoice(
                    width: dayWidth,
                    label: _weekdayNames[dates[index].weekday],
                    day: _westernDigits(dates[index].day),
                    fullLabel:
                        '${_weekdayNames[dates[index].weekday]}، ${_westernDigits(dates[index].day)}',
                    selected: dates[index].weekday == _selectedWeekday,
                    hasSchedule: _entries.any(
                      (entry) => entry.weekday == dates[index].weekday,
                    ),
                    onTap: () =>
                        setState(() => _selectedWeekday = dates[index].weekday),
                  ),
                ),
                if (index != dates.length - 1) const SizedBox(width: 2),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildSectionHeading(int count) {
    final title = _showFollowingOnly
        ? 'متابعاتي'
        : 'حلقات ${_weekdayNames[_selectedWeekday]}';
    final countLabel = switch (count) {
      0 => '',
      1 => 'مسلسل واحد',
      2 => 'مسلسلان',
      _ => '${_westernDigits(count)} مسلسلات',
    };

    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Text(
            title,
            style: AppTypography.heading.copyWith(fontSize: 19),
          ),
        ),
        if (countLabel.isNotEmpty)
          Text(
            countLabel,
            style: AppTypography.label.copyWith(
              color: AppColors.textSecondary,
              fontSize: 11,
            ),
          ),
      ],
    );
  }

  Widget _buildScheduleSliver(List<SeriesScheduleEntry> entries) {
    final waitingForData =
        _loading &&
        (_showFollowingOnly ? _reminders.isEmpty : _entries.isEmpty);

    if (waitingForData) return _buildLoadingSliver();

    if (_loadFailed && _entries.isEmpty && !_showFollowingOnly) {
      return SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        sliver: SliverToBoxAdapter(
          child: _buildStateMessage(
            icon: CupertinoIcons.wifi_slash,
            title: 'تعذر تحميل المواعيد',
            description: 'تحقق من الاتصال ثم حاول مجددًا.',
            actionLabel: 'إعادة المحاولة',
            onAction: _load,
          ),
        ),
      );
    }

    if (entries.isEmpty) {
      return SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        sliver: SliverToBoxAdapter(child: _buildEmptyState()),
      );
    }

    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.crossAxisExtent >= 640 ? 3 : 2;
        final sideInset = constraints.crossAxisExtent < 500
            ? AppSpacing.xl
            : AppSpacing.md;
        return SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: sideInset),
          sliver: SliverGrid(
            delegate: SliverChildBuilderDelegate((context, index) {
              final entry = entries[index];
              return _SchedulePosterTile(
                entry: entry,
                weekdayName: _weekdayNames[entry.weekday],
                onTap: () => _openSeries(entry),
              );
            }, childCount: entries.length),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: AppSpacing.md,
              crossAxisSpacing: AppSpacing.md,
              childAspectRatio: 0.76,
            ),
          ),
        );
      },
    );
  }

  Widget _buildLoadingSliver() {
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.crossAxisExtent >= 640 ? 3 : 2;
        final sideInset = constraints.crossAxisExtent < 500
            ? AppSpacing.xl
            : AppSpacing.md;
        return SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: sideInset),
          sliver: SliverGrid(
            delegate: SliverChildBuilderDelegate(
              (_, _) => const _PosterSkeleton(),
              childCount: 4,
            ),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: AppSpacing.md,
              crossAxisSpacing: AppSpacing.md,
              childAspectRatio: 0.76,
            ),
          ),
        );
      },
    );
  }

  Widget _buildStaleMessage() {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          const Icon(
            CupertinoIcons.info_circle,
            size: 17,
            color: AppColors.textSecondary,
          ),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: Text(
              'تعذر التحديث؛ نعرض آخر بيانات متاحة.',
              style: AppTypography.body.copyWith(fontSize: 12),
            ),
          ),
          TextButton(
            onPressed: () => _load(forceRefresh: true),
            child: Text(
              'تحديث',
              style: AppTypography.title.copyWith(
                color: AppColors.textPrimary,
                fontSize: 12,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    final nextWeekday = _nextWeekdayWithEntries();
    final followingView = _showFollowingOnly;
    return _buildStateMessage(
      icon: followingView ? CupertinoIcons.bookmark : CupertinoIcons.calendar,
      title: followingView
          ? 'لا توجد مسلسلات تتابعها'
          : 'لا توجد عروض في هذا اليوم',
      description: followingView
          ? 'أضف مسلسلًا إلى متابعاتك لتظهر مواعيد حلقاته هنا.'
          : 'جرّب يومًا آخر من شريط الأيام.',
      actionLabel: followingView
          ? 'عرض الجدول'
          : (nextWeekday == null
                ? 'تحديث الجدول'
                : 'عرض ${_weekdayNames[nextWeekday]}'),
      onAction: followingView
          ? () => setState(() => _showFollowingOnly = false)
          : (nextWeekday == null
                ? () => _load(forceRefresh: true)
                : () => setState(() => _selectedWeekday = nextWeekday)),
    );
  }

  void _openSeries(SeriesScheduleEntry entry) {
    final movie = Movie(
      title: entry.title,
      imageUrl: entry.posterUrl,
      contentUrl: entry.seriesUrl,
      source: ContentSource.shooflive,
    );
    Navigator.of(context).push(
      ContentDetailsPage.prefetchRoute(
        service: widget.service,
        movie: movie,
        profile: widget.profile,
        scheduleService: _scheduleService,
        reminderService: _reminderService,
      ),
    );
  }

  int? _nextWeekdayWithEntries() {
    for (var offset = 1; offset < 7; offset++) {
      final weekday = ((_selectedWeekday - 1 + offset) % 7) + 1;
      if (_entries.any((entry) => entry.weekday == weekday)) return weekday;
    }
    return null;
  }

  Widget _buildStateMessage({
    required IconData icon,
    required String title,
    required String description,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.xl,
      ),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(AppRadius.xl),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: AppColors.surfaceElevated,
              shape: BoxShape.circle,
              border: Border.all(color: AppColors.border),
            ),
            child: Icon(icon, color: AppColors.textSecondary, size: 23),
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            title,
            textAlign: TextAlign.center,
            style: AppTypography.title.copyWith(fontSize: 17),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            description,
            textAlign: TextAlign.center,
            style: AppTypography.body.copyWith(fontSize: 13, height: 1.5),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: AppSpacing.lg),
            FilledButton(
              onPressed: onAction,
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: AppColors.background,
                minimumSize: const Size(150, 48),
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.lg,
                  vertical: AppSpacing.sm,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadius.circular),
                ),
              ),
              child: Text(
                actionLabel,
                style: AppTypography.title.copyWith(
                  color: AppColors.background,
                  fontSize: 13,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFootnote() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(
          CupertinoIcons.info_circle,
          size: 15,
          color: AppColors.textMuted,
        ),
        const SizedBox(width: AppSpacing.xs),
        Expanded(
          child: Text(
            'قد تتغير المواعيد بعد تحديث الجدول.',
            style: AppTypography.label.copyWith(
              color: AppColors.textMuted,
              fontSize: 11,
              height: 1.5,
            ),
          ),
        ),
      ],
    );
  }
}

class _SchedulePosterTile extends StatelessWidget {
  const _SchedulePosterTile({
    required this.entry,
    required this.weekdayName,
    required this.onTap,
  });

  final SeriesScheduleEntry entry;
  final String weekdayName;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final episode = entry.episode.trim().isEmpty ? 'حلقة جديدة' : entry.episode;
    return Semantics(
      container: true,
      button: true,
      excludeSemantics: true,
      label: 'تفاصيل ${entry.title}، $episode، $weekdayName',
      child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.lg),
              border: Border.all(color: AppColors.border),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.lg),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _SchedulePosterImage(
                    imageUrl: entry.posterUrl,
                    fallbackIcon: CupertinoIcons.film,
                  ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: [0.48, 1],
                        colors: [Colors.transparent, Color(0xE6000000)],
                      ),
                    ),
                  ),
                  Positioned(
                    left: AppSpacing.sm,
                    right: AppSpacing.sm,
                    bottom: AppSpacing.sm,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          entry.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.title.copyWith(
                            color: Colors.white,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          episode,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.label.copyWith(
                            color: Colors.white.withValues(alpha: 0.82),
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SchedulePosterImage extends StatelessWidget {
  const _SchedulePosterImage({
    required this.imageUrl,
    required this.fallbackIcon,
  });

  final String imageUrl;
  final IconData fallbackIcon;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        final fallback = ColoredBox(
          color: AppColors.surfaceElevated,
          child: Center(
            child: Icon(fallbackIcon, color: AppColors.textMuted, size: 28),
          ),
        );
        return AppCachedImage(
          imageUrl: imageUrl,
          width: width.isFinite ? width : null,
          height: height.isFinite ? height : null,
          fit: BoxFit.cover,
          errorWidget: fallback,
          placeholder: fallback,
        );
      },
    );
  }
}

class _WeekdayChoice extends StatelessWidget {
  const _WeekdayChoice({
    required this.width,
    required this.label,
    required this.day,
    required this.fullLabel,
    required this.selected,
    required this.hasSchedule,
    required this.onTap,
  });

  final double width;
  final String label;
  final String day;
  final String fullLabel;
  final bool selected;
  final bool hasSchedule;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: fullLabel,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            width: width,
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
            decoration: BoxDecoration(
              color: selected ? AppColors.surfaceElevated : AppColors.surface,
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(
                color: selected ? AppColors.accent : AppColors.border,
                width: selected ? 1.4 : 1,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    textAlign: TextAlign.center,
                    style: AppTypography.label.copyWith(
                      color: selected
                          ? AppColors.textPrimary
                          : AppColors.textSecondary,
                      fontSize: 9,
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.xxs),
                Text(
                  day,
                  style: AppTypography.heading.copyWith(
                    color: AppColors.textPrimary,
                    fontSize: 16,
                    height: 1,
                  ),
                ),
                const SizedBox(height: AppSpacing.xxs),
                Container(
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: hasSchedule
                        ? (selected
                              ? AppColors.accent
                              : AppColors.textSecondary)
                        : Colors.transparent,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RoundActionButton extends StatelessWidget {
  const _RoundActionButton({
    super.key,
    required this.icon,
    required this.semanticLabel,
    required this.onTap,
  });

  final IconData icon;
  final String semanticLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      child: Material(
        color: AppColors.surface,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Icon(icon, color: AppColors.textPrimary, size: 19),
          ),
        ),
      ),
    );
  }
}

class _ViewTab extends StatelessWidget {
  const _ViewTab({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.count = 0,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.xs,
              vertical: AppSpacing.xs,
            ),
            decoration: BoxDecoration(
              color: selected ? AppColors.surfaceElevated : Colors.transparent,
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: selected
                      ? AppColors.textPrimary
                      : AppColors.textSecondary,
                ),
                const SizedBox(width: AppSpacing.xs),
                Flexible(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.title.copyWith(
                      color: selected
                          ? AppColors.textPrimary
                          : AppColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ),
                if (count > 0) ...[
                  const SizedBox(width: AppSpacing.xs),
                  Container(
                    constraints: const BoxConstraints(minWidth: 20),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.xxs,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: selected
                          ? AppColors.background
                          : AppColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(AppRadius.circular),
                    ),
                    child: Text(
                      _westernDigits(count),
                      textAlign: TextAlign.center,
                      style: AppTypography.title.copyWith(
                        color: AppColors.textPrimary,
                        fontSize: 10,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PosterSkeleton extends StatelessWidget {
  const _PosterSkeleton();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.border),
      ),
    );
  }
}

String _westernDigits(Object value) => value.toString();
