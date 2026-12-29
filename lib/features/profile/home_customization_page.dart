import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/constants/app_constants.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/core/widgets/content_column.dart';
import 'package:fasel_plus/services/services.dart';

class HomeCustomizationPage extends StatefulWidget {
  const HomeCustomizationPage({
    super.key,
    required this.service,
    this.sections = const <SliderSection>[],
  });

  final FaselService service;
  final List<SliderSection> sections;

  @override
  State<HomeCustomizationPage> createState() => _HomeCustomizationPageState();
}

class _HomeCustomizationPageState extends State<HomeCustomizationPage> {
  final HomeSectionPreferences _preferences = HomeSectionPreferences.instance;
  late List<SliderSection> _sections;
  bool _loadingSections = false;
  bool _sectionsLoadFailed = false;

  @override
  void initState() {
    super.initState();
    _sections = _visibleServerSections(widget.sections);
    unawaited(_preferences.load());
    if (_sections.isEmpty) unawaited(_loadSections());
  }

  @override
  void didUpdateWidget(HomeCustomizationPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.sections, widget.sections) &&
        widget.sections.isNotEmpty) {
      setState(() => _sections = _visibleServerSections(widget.sections));
    }
  }

  List<SliderSection> _visibleServerSections(List<SliderSection> sections) =>
      sections
          .where((section) => !section.title.contains('قائمتي المفضلة'))
          .toList();

  Future<void> _loadSections() async {
    setState(() {
      _loadingSections = true;
      _sectionsLoadFailed = false;
    });
    try {
      final sections = await widget.service.fetchHomeData();
      if (!mounted) return;
      setState(() => _sections = _visibleServerSections(sections));
    } catch (_) {
      if (!mounted) return;
      setState(() => _sectionsLoadFailed = true);
    } finally {
      if (mounted) setState(() => _loadingSections = false);
    }
  }

  List<_HomeSectionOption> get _options {
    final options = <_HomeSectionOption>[];
    final usedIds = <String>{};

    for (final category in ShoofliveSeriesCategory.values) {
      final id = HomeSectionPreferences.shoofliveCategoryId(category.slug);
      if (!usedIds.add(id)) continue;
      options.add(
        _HomeSectionOption(
          id: id,
          title: 'مسلسلات ${category.label}',
          icon: CupertinoIcons.tv,
        ),
      );
    }

    for (final section in _sections) {
      final id = HomeSectionPreferences.sliderSectionId(
        title: section.title,
        requestKey: section.requestKey,
      );
      // Continue watching is listed once above, including a server-provided row.
      if (id == HomeSectionPreferences.continueWatchingSectionId ||
          !usedIds.add(id)) {
        continue;
      }
      options.add(
        _HomeSectionOption(
          id: id,
          title: section.title,
          icon: CupertinoIcons.list_bullet,
        ),
      );
    }

    return options;
  }

  Future<void> _setVisible(_HomeSectionOption option, bool visible) async {
    try {
      await _preferences.setHidden(option.id, !visible);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('ما قدرنا نحفظ اختياراتك. جرّب مرة ثانية.'),
        ),
      );
    }
  }

  Future<void> _showAllSections() async {
    try {
      await _preferences.showAll();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('ما قدرنا نحفظ اختياراتك. جرّب مرة ثانية.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: ContentColumn(
          maxWidth: 720,
          child: AnimatedBuilder(
            animation: _preferences,
            builder: (context, _) {
              if (!_preferences.isLoaded) {
                return const Center(
                  child: CircularProgressIndicator(color: Colors.white70),
                );
              }

              final options = _options;
              final visibleCount = options
                  .where((option) => !_preferences.isHidden(option.id))
                  .length;

              return ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                children: [
                  _buildHeader(),
                  const SizedBox(height: 22),
                  _buildOverview(visibleCount, options.length),
                  const SizedBox(height: 28),
                  _buildSectionGroup(
                    title: 'الأقسام المتاحة',
                    description: 'اختر الأقسام اللي تبي تظهر لك في الرئيسية.',
                    options: options,
                  ),
                  if (_loadingSections)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: const LinearProgressIndicator(
                          minHeight: 2,
                          backgroundColor: Color(0xFF292B30),
                          color: Colors.white70,
                        ),
                      ),
                    )
                  else if (_sectionsLoadFailed)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: TextButton.icon(
                        onPressed: _loadSections,
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white70,
                        ),
                        icon: const Icon(CupertinoIcons.refresh, size: 16),
                        label: const Text(
                          'ما قدرنا نحمّل بقية الأقسام. جرّب مرة ثانية.',
                        ),
                      ),
                    ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      onPressed: _preferences.hiddenIds.isEmpty
                          ? null
                          : _showAllSections,
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white70,
                        disabledForegroundColor: Colors.white24,
                      ),
                      icon: const Icon(CupertinoIcons.eye, size: 17),
                      label: const Text('إظهار كل الأقسام'),
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: Text(
                      'تنحفظ اختياراتك على هذا الجهاز وتظهر مباشرة.',
                      textAlign: TextAlign.start,
                      style: TextStyle(
                        color: AppColors.textMuted,
                        fontFamily: 'ThmanyahSans',
                        fontSize: 11.5,
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Material(
              color: const Color(0xFF17191E),
              shape: const CircleBorder(
                side: BorderSide(color: Color(0xFF30333A)),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () => Navigator.of(context).maybePop(),
                child: const SizedBox.square(
                  dimension: 44,
                  child: Icon(
                    CupertinoIcons.chevron_right,
                    color: Colors.white,
                    size: 18,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 14),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'تخصيص الواجهة',
                    style: TextStyle(
                      color: AppColors.textSecondary,
                      fontFamily: 'ThmanyahSans',
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  SizedBox(height: 3),
                  Text(
                    'اختر اللي يظهر لك',
                    style: TextStyle(
                      color: Colors.white,
                      fontFamily: 'ThmanyahSans',
                      fontSize: 25,
                      fontWeight: FontWeight.w800,
                      height: 1.2,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const Padding(
          padding: EdgeInsetsDirectional.only(start: 58, top: 12),
          child: Text(
            'خلّ الأقسام اللي تتابعها ظاهرة، وأخفِ الباقي.',
            style: TextStyle(
              color: AppColors.textSecondary,
              fontFamily: 'ThmanyahSans',
              fontSize: 13,
              height: 1.45,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildOverview(int visibleCount, int totalCount) {
    return Container(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 15, 14, 15),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: AlignmentDirectional.topStart,
          end: AlignmentDirectional.bottomEnd,
          colors: [Color(0xFF1B1E24), Color(0xFF121418)],
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(13),
            ),
            child: const Icon(
              CupertinoIcons.slider_horizontal_3,
              color: Colors.white70,
              size: 19,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'الأقسام الظاهرة',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontFamily: 'ThmanyahSans',
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '$visibleCount من $totalCount',
                  style: const TextStyle(
                    color: Colors.white,
                    fontFamily: 'ThmanyahSans',
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          if (_preferences.hiddenIds.isNotEmpty)
            TextButton(
              onPressed: _showAllSections,
              style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 38),
              ),
              child: const Text(
                'إظهار الكل',
                style: TextStyle(
                  fontFamily: 'ThmanyahSans',
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSectionGroup({
    required String title,
    required String description,
    required List<_HomeSectionOption> options,
  }) {
    if (options.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(bottom: 25),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(
              start: 2,
              end: 2,
              bottom: 11,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          color: Colors.white,
                          fontFamily: 'ThmanyahSans',
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        description,
                        style: const TextStyle(
                          color: AppColors.textSecondary,
                          fontFamily: 'ThmanyahSans',
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  '${options.length}',
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontFamily: 'ThmanyahSans',
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          Container(
            decoration: BoxDecoration(
              color: const Color(0xFF121418),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFF25282E)),
            ),
            child: Column(
              children: [
                for (var index = 0; index < options.length; index++) ...[
                  _buildOption(options[index]),
                  if (index < options.length - 1)
                    const Padding(
                      padding: EdgeInsetsDirectional.only(start: 64, end: 14),
                      child: Divider(height: 1, color: Color(0xFF282B31)),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOption(_HomeSectionOption option) {
    final visible = !_preferences.isHidden(option.id);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => unawaited(_setVisible(option, !visible)),
        borderRadius: BorderRadius.circular(15),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(14, 11, 9, 11),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.055),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.04),
                  ),
                ),
                child: Icon(option.icon, color: Colors.white70, size: 18),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      option.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontFamily: 'ThmanyahSans',
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        height: 1.25,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 7),
              CupertinoSwitch(
                value: visible,
                onChanged: (value) => unawaited(_setVisible(option, value)),
                activeTrackColor: Colors.white70,
                inactiveTrackColor: const Color(0xFF34373E),
                thumbColor: Colors.white,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HomeSectionOption {
  const _HomeSectionOption({
    required this.id,
    required this.title,
    required this.icon,
  });

  final String id;
  final String title;
  final IconData icon;
}
