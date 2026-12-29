import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:ui';
import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/utils/scroll_state.dart';
import 'package:fasel_plus/core/widgets/app_cached_image.dart';
import 'package:fasel_plus/core/widgets/app_loader.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/features/search/search_page.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/services/cloud_account.dart';
import 'package:fasel_plus/services/subscription_access.dart';
import 'package:fasel_plus/services/subscription_status_service.dart';
import 'package:fasel_plus/services/local_backup_service.dart';
import 'package:fasel_plus/services/admin_sync_mode.dart';
import 'package:fasel_plus/core/utils/top_notification.dart';
import 'package:fasel_plus/services/mirror_stream_service.dart';
import 'package:fasel_plus/features/profile/settings_page.dart';
import 'package:fasel_plus/features/profile/widgets/renew_subscription_sheet.dart';
import 'package:fasel_plus/services/streaming_access.dart';
import 'package:fasel_plus/features/home/explore_page.dart';
import 'package:fasel_plus/features/home/movies_page.dart';
import 'package:fasel_plus/features/home/series_page.dart';
import 'package:fasel_plus/features/home/turkish_series_page.dart';
import 'package:fasel_plus/features/home/anime_page.dart';
import 'package:fasel_plus/features/home/shows_page.dart';
import 'package:fasel_plus/features/home/series_schedule_page.dart';
import 'package:fasel_plus/services/series_schedule_service.dart';
import 'package:fasel_plus/features/home/widgets/series_hero_slider.dart';
import 'package:fasel_plus/core/widgets/shared_movie_card.dart';
import 'package:fasel_plus/features/profile/watchlist_page.dart';
import 'package:fasel_plus/core/constants/app_constants.dart' hide AppColors;
import 'package:fasel_plus/core/extensions/layout_extension.dart';
import 'package:fasel_plus/core/navigation/route_observer.dart';
import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/core/widgets/shimmer_loader.dart';
import 'package:fasel_plus/core/widgets/responsive_widgets.dart';
import 'package:fasel_plus/core/widgets/continue_watching_card.dart';
import 'package:fasel_plus/core/widgets/update_dialog.dart';

class HomePage extends StatefulWidget {
  final FaselService service;
  final UserProfile profile;
  const HomePage({super.key, required this.service, required this.profile});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  final _sessionStatus = SubscriptionStatusService();
  Timer? _sessionTimer;
  bool _checkingSession = false;
  bool _sessionRevoked = false;

  /// One warning per app run: entering the app with an expired subscription
  /// says so once, then the person can keep browsing.
  static bool _expiryAlertShown = false;

  @override
  void initState() {
    super.initState();
    if (!SubscriptionAccess.configured || widget.profile.uuid == 'guest') {
      return;
    }
    WidgetsBinding.instance.addObserver(this);
    _sessionTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => unawaited(_checkSession()),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkSession());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_checkSession());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sessionTimer?.cancel();
    _sessionStatus.close();
    super.dispose();
  }

  Future<void> _checkSession() async {
    if (!mounted || _checkingSession || _sessionRevoked) return;
    _checkingSession = true;
    try {
      final session = await _sessionStatus.load();
      if (!mounted) return;
      if (session.status == SubscriptionStatus.otherDevice) {
        if (!await LocalAccountStore.isSignedIn() || !mounted) return;
        _sessionRevoked = true;
        _sessionTimer?.cancel();
        await LocalAccountStore.signOut(releaseSession: false);
        if (!mounted) return;
        final guestProfile = UserProfile(
          uuid: 'guest',
          name: 'ضيف',
          avatarUrl: '',
        );
        widget.service.auth.setCurrentProfile(null);
        Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(
          MaterialPageRoute(
            builder: (_) =>
                HomePage(service: widget.service, profile: guestProfile),
          ),
          (_) => false,
        );
        return;
      }
      if (ModalRoute.of(context)?.isCurrent == true) {
        final kind = StreamingAccess.kindFor(session);
        unawaited(_warnIfSubscriptionExpired(kind));
      }
    } finally {
      _checkingSession = false;
    }
  }

  Future<void> _warnIfSubscriptionExpired(StreamingAccessKind kind) async {
    if (_expiryAlertShown) return;
    final trial = kind == StreamingAccessKind.trialExpired;
    if (!trial && kind != StreamingAccessKind.expired) return;
    _expiryAlertShown = true;

    final renew = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: CupertinoAlertDialog(
          title: Text(trial ? 'انتهت فترة التجربة' : 'انتهى الاشتراك'),
          content: const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text(
              'جدّد اشتراكك لمشاهدة المحتوى غير المنزَّل. '
              'يمكنك تصفح التطبيق ومشاهدة ما نزّلته الآن.',
              style: TextStyle(
                fontFamily: 'ThmanyahSans',
                fontSize: 13,
                height: 1.6,
              ),
            ),
          ),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('لاحقًا'),
            ),
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('تجديد'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || renew != true) return;
    await _renewFromHome();
  }

  Future<void> _renewFromHome() async {
    final access = StreamingAccess();
    final renewed = await showRenewSubscriptionSheet(
      context,
      onSubmit: (code) => access.redeemSnapshot(code),
    );
    access.close();
    if (!mounted) return;
    if (renewed == true) {
      TopNotification.show(
        context,
        title: 'تم التجديد',
        message: 'اشتراكك ساري الآن.',
        type: NotificationType.success,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // Subscription is enforced where it matters: starting a network stream
    // (see the player's blocked screen). Browsing and downloaded files stay
    // open, so the home tab never waits on a gate.
    return _HomeContent(service: widget.service, profile: widget.profile);
  }
}

class _HomeContent extends StatefulWidget {
  const _HomeContent({required this.service, required this.profile});

  final FaselService service;
  final UserProfile profile;

  @override
  State<_HomeContent> createState() => _HomeContentState();
}

class _HomeContentState extends State<_HomeContent>
    with SingleTickerProviderStateMixin, RouteAware, WidgetsBindingObserver {
  bool _isHomeLoading = true;
  String? _homeError;
  List<SliderSection> _homeSections = [];
  final Map<String, List<Movie>> _homeSectionMovies = {};
  final Queue<({SliderSection section, int loadId})> _homeSectionQueue =
      Queue();
  final Set<String> _scheduledHomeSections = {};
  int _activeHomeSectionLoads = 0;
  static const int _maxHomeSectionLoads = 2;
  List<FeaturedContent> _featuredContent = [];
  final HomeSectionPreferences _homeSectionPreferences =
      HomeSectionPreferences.instance;
  final Map<ShoofliveSeriesCategory, List<Movie>> _seriesByCategory = {};
  final Set<ShoofliveSeriesCategory> _requestedSeriesCategories = {};
  final Set<ShoofliveSeriesCategory> _loadedSeriesCategories = {};
  final Set<ShoofliveSeriesCategory> _loadingSeriesCategories = {};
  final Set<ShoofliveSeriesCategory> _failedSeriesCategories = {};
  final Queue<({ShoofliveSeriesCategory category, int loadId})>
  _seriesCategoryQueue = Queue();
  final Set<ShoofliveSeriesCategory> _queuedSeriesCategories = {};
  static const int _maxSeriesCategoryLoads = 2;
  int _activeSeriesCategoryLoads = 0;
  int _homeLoadId = 0;
  StreamSubscription<void>? _resumeSubscription;

  // Tabs: 0=Home, 1=Series, 2=Movies, 3=Explore, 4=Settings
  int _selectedTab = 0;
  final Set<int> _visitedIndices = {0};
  late UserProfile _currentProfile;
  double _scrollOffset = 0.0;
  final Map<int, double> _tabScrollOffsets = {};

  // "المزيد" dropdown overlay
  AnimationController? _moreMenuController;
  Animation<double>? _moreMenuAnim;
  OverlayEntry? _moreOverlay;
  bool _moreMenuOpen = false;
  final GlobalKey _moreButtonKey = GlobalKey();

  void _onHomeSectionPreferencesChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _homeSectionPreferences.addListener(_onHomeSectionPreferencesChanged);
    unawaited(_homeSectionPreferences.load());
    _currentProfile = widget.profile;
    _initializeData();
    _resumeSubscription = ResumeStore.changes.listen((_) {
      unawaited(_loadLocalResume());
    });
    _loadLocalResume();
    unawaited(CloudAccount.instance.hydratePlayback());
    unawaited(LocalBackupService.instance.backupNow());
    unawaited(_applyAdminMode());

    _moreMenuController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    );
    _moreMenuAnim = CurvedAnimation(
      parent: _moreMenuController!,
      curve: Curves.easeOutBack,
      reverseCurve: Curves.easeInCubic,
    );

    // Update check once the first frame is up: it alerts (if a newer build is
    // published) without delaying the home content.
    WidgetsBinding.instance.addPostFrameCallback((_) => _autoCheckUpdate());
  }

  bool _adminNoticeInProgress = false;

  Future<void> _applyAdminMode() async {
    if (_adminNoticeInProgress) return;
    _adminNoticeInProgress = true;
    try {
      await AdminSyncMode.instance.refresh();
      if (!mounted || !AdminSyncMode.instance.enabled.value) return;
      final account = await LocalAccountStore.current();
      if (account == null) return;
      final text = AdminSyncMode.instance.message.value.trim();
      final notice = text.isEmpty ? 'وضع الحفظ المحلي مفعّل مؤقتًا' : text;
      final receipt = sha256.convert(
        utf8.encode(jsonEncode([account.email.trim().toLowerCase(), notice])),
      );
      final key = 'admin_notice_read_$receipt';
      final prefs = await SharedPreferences.getInstance();
      if (!mounted || prefs.getBool(key) == true) return;
      if (await _showAdminNotice(notice) == true) {
        await prefs.setBool(key, true);
      }
    } finally {
      _adminNoticeInProgress = false;
    }
  }

  Future<bool?> _showAdminNotice(String notice) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: CupertinoAlertDialog(
          title: const Text(
            'تنبيه الإدارة',
            style: TextStyle(fontFamily: 'ThmanyahSans'),
          ),
          content: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              notice,
              style: const TextStyle(
                fontFamily: 'ThmanyahSans',
                fontSize: 13,
                height: 1.6,
              ),
            ),
          ),
          actions: [
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text(
                'حسنًا',
                style: TextStyle(fontFamily: 'ThmanyahSans'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Automatic update check on launch and on every return to the app.
  ///
  /// Throttled to one request per few hours and shown at most once per
  /// published build, so a dismissed dialog does not nag on every reopen.
  Future<void> _autoCheckUpdate() async {
    if (_updateCheckRunning) return;
    _updateCheckRunning = true;
    try {
      final update = await UpdateService.instance.autoCheck();
      if (update == null || !mounted) return;
      await showAppUpdateDialog(context, update);
      await UpdateService.instance.markNotified(update);
    } finally {
      _updateCheckRunning = false;
    }
  }

  bool _updateCheckRunning = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_autoCheckUpdate());
      unawaited(CloudAccount.instance.hydratePlayback());
      unawaited(LocalBackupService.instance.backupNow());
      unawaited(_applyAdminMode());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute) routeObserver.subscribe(this, route);
  }

  /// Fires when the player (or the details page) is popped back to home.
  ///
  /// Without this the «متابعة المشاهدة» row was built once in initState and only
  /// refreshed after a full restart, so a title just watched never appeared.
  @override
  void didPopNext() {
    unawaited(_loadLocalResume());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    routeObserver.unsubscribe(this);
    _homeSectionPreferences.removeListener(_onHomeSectionPreferencesChanged);
    unawaited(_resumeSubscription?.cancel());
    _moreMenuController?.dispose();
    _moreOverlay?.remove();
    _moreOverlay = null;
    super.dispose();
  }

  // ─── More Menu ────────────────────────────────────────────────────
  void _openMoreMenu() {
    if (_moreMenuOpen) {
      _closeMoreMenu();
      return;
    }
    setState(() {
      _moreMenuOpen = true;
    });
    _moreMenuController?.forward(from: 0);

    final renderBox =
        _moreButtonKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null) return;
    final ancestor = context.findRenderObject() as RenderBox?;
    final offset = renderBox.localToGlobal(Offset.zero, ancestor: ancestor);
    final size = renderBox.size;

    _moreOverlay = OverlayEntry(
      builder: (_) => _MoreMenuOverlay(
        anchorOffset: offset,
        anchorSize: size,
        animation: _moreMenuAnim!,
        onDismiss: _closeMoreMenu,
        items: [
          _MoreMenuItem(
            icon: CupertinoIcons.film_fill,
            label: 'أنمي',
            onTap: () {
              _closeMoreMenu();
              Navigator.push(
                context,
                CupertinoPageRoute(
                  builder: (_) => AnimePage(
                    service: widget.service,
                    embedded: false,
                    profile: _currentProfile,
                  ),
                ),
              );
            },
          ),
          _MoreMenuItem(
            icon: CupertinoIcons.desktopcomputer,
            label: 'عروض تلفزيونية',
            onTap: () {
              _closeMoreMenu();
              Navigator.push(
                context,
                CupertinoPageRoute(
                  builder: (_) => ShowsPage(
                    service: widget.service,
                    embedded: false,
                    profile: _currentProfile,
                  ),
                ),
              );
            },
          ),
          _MoreMenuItem(
            icon: CupertinoIcons.calendar,
            label: 'مواعيد الحلقات',
            onTap: () {
              _closeMoreMenu();
              final scheduleService = SeriesScheduleService(
                shoofliveService: widget.service.shooflive,
              );
              final prefetchedEntries = scheduleService
                  .prefetchWeeklySchedule();
              unawaited(
                prefetchedEntries.then<void>((_) {}, onError: (Object _) {}),
              );
              Navigator.push(
                context,
                CupertinoPageRoute(
                  builder: (_) => SeriesSchedulePage(
                    service: widget.service,
                    profile: _currentProfile,
                    scheduleService: scheduleService,
                    prefetchedEntries: prefetchedEntries,
                  ),
                ),
              );
            },
          ),
          _MoreMenuItem(
            icon: CupertinoIcons.tv,
            label: 'مسلسلات تركية مترجمة',
            onTap: () {
              _closeMoreMenu();
              _openTurkishSeries();
            },
          ),
        ],
      ),
    );
    Overlay.of(context).insert(_moreOverlay!);
  }

  void _closeMoreMenu() {
    if (!_moreMenuOpen) return;
    setState(() {
      _moreMenuOpen = false;
    });
    if (_moreMenuController != null) {
      _moreMenuController!.reverse().then((_) {
        _moreOverlay?.remove();
        _moreOverlay = null;
      });
    } else {
      _moreOverlay?.remove();
      _moreOverlay = null;
    }
  }

  void _openTurkishSeries() {
    Navigator.push(
      context,
      CupertinoPageRoute(
        builder: (_) => TurkishSeriesPage(
          service: widget.service,
          profile: _currentProfile,
        ),
      ),
    );
  }

  void _openSeriesCategory(ShoofliveSeriesCategory category) {
    Navigator.push(
      context,
      CupertinoPageRoute(
        builder: (_) => ShoofliveSeriesPage(
          service: widget.service,
          profile: _currentProfile,
          initialCategory: category,
        ),
      ),
    );
  }

  // ─── Data Loading ─────────────────────────────────────────────────
  Future<void> _initializeData() async {
    final int id = ++_homeLoadId;
    _seriesByCategory.clear();
    _requestedSeriesCategories.clear();
    _loadedSeriesCategories.clear();
    _loadingSeriesCategories.clear();
    _failedSeriesCategories.clear();
    _seriesCategoryQueue.clear();
    _queuedSeriesCategories.clear();
    _activeSeriesCategoryLoads = 0;
    _homeSectionQueue.clear();
    _scheduledHomeSections.clear();
    _activeHomeSectionLoads = 0;
    _homeSectionMovies.clear();
    await Future.wait([_loadFeaturedContent(id), _loadHomeData(id)]);
  }

  void _scheduleSeriesCategoryLoad(ShoofliveSeriesCategory category) {
    if (!_requestedSeriesCategories.add(category)) return;
    final loadId = _homeLoadId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && loadId == _homeLoadId) {
        _enqueueSeriesCategoryLoad(category, loadId);
      }
    });
  }

  void _enqueueSeriesCategoryLoad(
    ShoofliveSeriesCategory category,
    int loadId,
  ) {
    if (!mounted ||
        loadId != _homeLoadId ||
        _loadingSeriesCategories.contains(category) ||
        !_queuedSeriesCategories.add(category)) {
      return;
    }
    _seriesCategoryQueue.add((category: category, loadId: loadId));
    _drainSeriesCategoryQueue();
  }

  void _drainSeriesCategoryQueue() {
    while (mounted &&
        _activeSeriesCategoryLoads < _maxSeriesCategoryLoads &&
        _seriesCategoryQueue.isNotEmpty) {
      final next = _seriesCategoryQueue.removeFirst();
      _queuedSeriesCategories.remove(next.category);
      if (next.loadId != _homeLoadId ||
          _loadingSeriesCategories.contains(next.category)) {
        continue;
      }
      _activeSeriesCategoryLoads++;
      unawaited(
        _loadSeriesCategory(next.category, next.loadId).whenComplete(() {
          if (!mounted || next.loadId != _homeLoadId) return;
          _activeSeriesCategoryLoads--;
          _drainSeriesCategoryQueue();
        }),
      );
    }
  }

  Future<void> _loadSeriesCategory(
    ShoofliveSeriesCategory category,
    int loadId,
  ) async {
    if (!mounted ||
        loadId != _homeLoadId ||
        !_loadingSeriesCategories.add(category)) {
      return;
    }
    setState(() {
      _loadedSeriesCategories.remove(category);
      _failedSeriesCategories.remove(category);
    });
    List<Movie> series = const [];
    var failed = false;
    try {
      series = await widget.service.fetchSeriesCategory(category);
    } catch (error) {
      failed = true;
      if (kDebugMode) {
        debugPrint(
          '[ShoofLive] Category ${category.slug} load failed: '
          '${error.runtimeType}',
        );
      }
    }
    if (!mounted || loadId != _homeLoadId) return;
    setState(() {
      _loadingSeriesCategories.remove(category);
      _seriesByCategory[category] = series;
      _loadedSeriesCategories.add(category);
      if (failed) {
        _failedSeriesCategories.add(category);
      } else {
        _failedSeriesCategories.remove(category);
      }
    });
  }

  Future<void> _loadFeaturedContent(int loadId) async {
    final shoofliveFuture = widget.service
        .fetchShoofliveHomeFeaturedContent()
        .catchError((Object _) => <FeaturedContent>[]);

    // Publish Shooflive as soon as its own request completes instead of making
    // it wait for the unrelated home catalogue request.
    unawaited(_prependShoofliveFeaturedContent(loadId, shoofliveFuture));

    try {
      final featured = await widget.service.fetchHomeFeaturedContent();
      if (mounted && loadId == _homeLoadId) {
        setState(() {
          // Keep every Shooflive slide if its request won the race, then append
          // every distinct item from the regular home source.
          final shoofliveItems = _featuredContent
              .where((item) => item.source == ContentSource.shooflive)
              .toList(growable: false);
          final seenUrls = shoofliveItems
              .map((item) => item.contentUrl)
              .toSet();
          _featuredContent = [
            ...shoofliveItems,
            ...featured.where((item) => seenUrls.add(item.contentUrl)),
          ];
        });
      }
    } catch (_) {}
  }

  Future<void> _prependShoofliveFeaturedContent(
    int loadId,
    Future<List<FeaturedContent>> featuredFuture,
  ) async {
    try {
      final featured = await featuredFuture;
      if (featured.isEmpty || !mounted || loadId != _homeLoadId) return;

      final seenUrls = <String>{};
      final shoofliveItems = featured
          .where((item) => seenUrls.add(item.contentUrl))
          .toList(growable: false);
      if (shoofliveItems.isEmpty) return;

      setState(() {
        _featuredContent = [
          ...shoofliveItems,
          ..._featuredContent.where((item) => seenUrls.add(item.contentUrl)),
        ];
      });
    } catch (_) {}
  }

  Future<void> _loadHomeData(int loadId) async {
    setState(() {
      _isHomeLoading = true;
      _homeError = null;
    });
    try {
      final fetchedSections = await widget.service.fetchHomeData();
      final sections = fetchedSections
          .where((s) => !s.title.contains('قائمتي المفضلة'))
          .toList();
      if (mounted && loadId == _homeLoadId) {
        setState(() {
          _homeSections = sections;
          _isHomeLoading = false;
        });
      }
      // Prime just the first visible rows. Other sections start when the
      // scrolling list actually builds them, avoiding a burst of /api/more.
      _primeSections(sections, loadId);
    } catch (e) {
      if (mounted && loadId == _homeLoadId) {
        setState(() {
          _isHomeLoading = false;
          _homeError = 'حدث خطأ أثناء تحميل البيانات: $e';
        });
      }
    }
  }

  /// Load the first visible rows promptly; the remaining sections are loaded
  /// when ListView builds them rather than all at once during startup.
  void _primeSections(List<SliderSection> sections, int loadId) {
    if (!mounted || loadId != _homeLoadId) return;
    final ready = <String, List<Movie>>{
      for (final section in sections)
        if (section.initialMovies.isNotEmpty)
          section.requestKey: section.initialMovies,
    };
    if (ready.isNotEmpty) {
      setState(() => _homeSectionMovies.addAll(ready));
    }
    final visible = sections.where((section) {
      if (_isContinueWatching(section)) return true;
      return !_homeSectionPreferences.isHidden(
        HomeSectionPreferences.sliderSectionId(
          title: section.title,
          requestKey: section.requestKey,
        ),
      );
    });
    for (final section
        in visible.where((s) => s.initialMovies.isEmpty).take(2)) {
      _enqueueHomeSection(section, loadId);
    }
  }

  void _enqueueHomeSection(SliderSection section, int loadId) {
    if (!mounted ||
        loadId != _homeLoadId ||
        _homeSectionMovies.containsKey(section.requestKey) ||
        !_scheduledHomeSections.add(section.requestKey)) {
      return;
    }
    _homeSectionQueue.add((section: section, loadId: loadId));
    _drainHomeSections();
  }

  void _drainHomeSections() {
    while (mounted &&
        _activeHomeSectionLoads < _maxHomeSectionLoads &&
        _homeSectionQueue.isNotEmpty) {
      final next = _homeSectionQueue.removeFirst();
      if (next.loadId != _homeLoadId) continue;
      _activeHomeSectionLoads++;
      unawaited(_fetchHomeSection(next.section, next.loadId));
    }
  }

  Future<void> _fetchHomeSection(SliderSection section, int loadId) async {
    List<Movie> movies;
    try {
      movies = await widget.service.fetchSectionContent(section.requestKey);
    } catch (_) {
      movies = <Movie>[];
    }
    if (!mounted || loadId != _homeLoadId) return;
    setState(() => _homeSectionMovies[section.requestKey] = movies);
    _activeHomeSectionLoads--;
    _drainHomeSections();
  }

  void _onTabSelected(int index) {
    if (_selectedTab == index) return;
    if (_moreMenuOpen) _closeMoreMenu();
    setState(() {
      _selectedTab = index;
      _visitedIndices.add(index);
      _scrollOffset = _tabScrollOffsets[index] ?? 0.0;
    });
  }

  // ─── Build Section ────────────────────────────────────────────────
  bool _isContinueWatching(SliderSection section) =>
      HomeSectionPreferences.isContinueWatchingSection(
        title: section.title,
        requestKey: section.requestKey,
      );

  Widget _buildSection(SliderSection section) {
    final isContinueWatching = _isContinueWatching(section);
    final movies = _homeSectionMovies[section.requestKey];
    if (movies == null) _enqueueHomeSection(section, _homeLoadId);
    // Continue watching is not just a server list: local resume records are
    // merged into it. Hiding it whenever the *server* row was empty removed the
    // whole section even though this device had positions to offer.
    if (movies != null && movies.isEmpty && !isContinueWatching) {
      return const SizedBox.shrink();
    }

    if (isContinueWatching) {
      return _buildContinueWatchingSection(section, movies);
    }

    final width = AppSizes.rowPosterWidth(context);
    final height = AppSizes.rowPosterHeight(context);
    final sectionHeight = AppSizes.posterSectionHeight(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(title: section.title),
        SizedBox(
          height: sectionHeight,
          child: movies == null
              ? ListView.builder(
                  scrollDirection: Axis.horizontal,
                  physics: const NeverScrollableScrollPhysics(),
                  padding: EdgeInsetsDirectional.only(
                    start: context.dp(16.0),
                    end: context.dp(8.0),
                  ),
                  itemCount: 4,
                  itemBuilder: (context, index) =>
                      _buildSkeletonCard(width, height),
                )
              : ListView.builder(
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  padding: EdgeInsetsDirectional.only(
                    start: context.dp(16.0),
                    end: context.dp(8.0),
                  ),
                  itemCount: movies.length,
                  itemBuilder: (context, index) {
                    final showTitle =
                        section.title.contains('حلقات') ||
                        section.title.contains('الحلقات') ||
                        section.requestKey.contains('episode');
                    return Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: context.posterRowSpacing / 2,
                      ),
                      child: SharedMovieCard(
                        movie: movies[index],
                        service: widget.service,
                        profile: _currentProfile,
                        showTitleOverlay: showTitle,
                        forcePlayer: showTitle,
                        customWidth: width,
                        customHeight: height,
                        ratio: AppSizes.rowPosterAspectRatio,
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildSeriesCategorySection(ShoofliveSeriesCategory category) {
    _scheduleSeriesCategoryLoad(category);
    // Shooflive artwork is a horizontal 16:9 card, including its row slot.
    final width = AppSizes.rowPosterWidth(context) * 1.15;
    final height = width / PosterCard.landscapeAspectRatio;
    final series = _seriesByCategory[category] ?? const <Movie>[];
    final loaded = _loadedSeriesCategories.contains(category);
    final failed = _failedSeriesCategories.contains(category);
    final title = 'مسلسلات ${category.label}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          button: true,
          label: 'عرض جميع $title',
          child: InkWell(
            onTap: () => _openSeriesCategory(category),
            child: Stack(
              alignment: AlignmentDirectional.centerEnd,
              children: [
                SectionHeader(title: title),
                Padding(
                  padding: EdgeInsetsDirectional.only(end: context.dp(16)),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'عرض الكل',
                        style: TextStyle(
                          color: Colors.white70,
                          fontFamily: 'ThmanyahSans',
                          fontSize: 12,
                        ),
                      ),
                      SizedBox(width: 4),
                      Icon(
                        CupertinoIcons.chevron_left,
                        size: 12,
                        color: Colors.white70,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (!loaded || series.isNotEmpty)
          SizedBox(
            height: height + context.dp(24.0).clamp(16.0, 40.0),
            child: !loaded
                ? ListView.builder(
                    scrollDirection: Axis.horizontal,
                    physics: const NeverScrollableScrollPhysics(),
                    padding: EdgeInsetsDirectional.only(
                      start: context.dp(16.0),
                      end: context.dp(8.0),
                    ),
                    itemCount: 4,
                    itemBuilder: (context, index) =>
                        _buildSkeletonCard(width, height),
                  )
                : ListView.builder(
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
                    padding: EdgeInsetsDirectional.only(
                      start: context.dp(16.0),
                      end: context.dp(8.0),
                    ),
                    itemCount: series.length,
                    itemBuilder: (context, index) => Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: context.posterRowSpacing / 2,
                      ),
                      child: SharedMovieCard(
                        movie: series[index],
                        service: widget.service,
                        profile: _currentProfile,
                        showTitleOverlay: true,
                        customWidth: width,
                        customHeight: height,
                        ratio: PosterCard.landscapeAspectRatio,
                      ),
                    ),
                  ),
          )
        else
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              context.dp(20),
              4,
              context.dp(16),
              20,
            ),
            child: Center(
              child: Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 4,
                runSpacing: 0,
                children: [
                  Text(
                    failed
                        ? 'تعذّر تحميل القائمة الآن.'
                        : 'لا توجد مسلسلات للعرض حاليًا.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white60,
                      fontFamily: 'ThmanyahSans',
                      fontSize: 13,
                    ),
                  ),
                  if (failed)
                    TextButton.icon(
                      onPressed: () =>
                          _enqueueSeriesCategoryLoad(category, _homeLoadId),
                      icon: const Icon(CupertinoIcons.refresh, size: 14),
                      label: const Text('إعادة المحاولة'),
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.primary,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(0, 36),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    )
                  else
                    TextButton(
                      onPressed: () => _openSeriesCategory(category),
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.primary,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(0, 36),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text('تصفح المسلسلات'),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  // ─── Continue Watching Section ────────────────────────────────────

  /// Local resume entries, newest first. Local records win over the server
  /// list, so pausing on this device always shows up here immediately.
  List<ResumeEntry> _localResume = const [];

  /// Titles the viewer removed with the X on a continue-watching card. Kept in
  /// memory so a server list cannot put the card back before the next refresh.
  final Set<String> _hiddenContinueWatching = <String>{};

  Future<void> _removeContinueWatching(Movie movie, ResumeEntry? resume) async {
    if (resume != null) {
      await ResumeStore.remove(resume.key);
    } else {
      await widget.service.removeMovieFromHistory(movie);
    }
    if (!mounted) return;
    setState(() {
      _hiddenContinueWatching.add(_continueWatchingKey(movie));
      if (resume != null) {
        _localResume = _localResume
            .where((entry) => entry.key != resume.key)
            .toList(growable: false);
      }
    });
  }

  String _continueWatchingKey(Movie movie) =>
      movie.contentUrl.isNotEmpty ? movie.contentUrl : movie.title;

  Future<void> _loadLocalResume() async {
    final list = await ResumeStore.all();
    if (!mounted) return;
    setState(() => _localResume = list);
  }

  /// Merges local resume records with the server cards.
  ///
  /// A local record without a matching server card is still shown, using its
  /// own title and poster, so a fresh position never disappears.
  List<({Movie movie, ResumeEntry? resume})> _mergedContinueWatching(
    List<Movie>? serverMovies,
  ) {
    // Compare works, not raw card titles: a server card usually carries
    // "X - الموسم 2 الحلقة 5" while the local record is "X", and the old exact
    // key made both appear. Tapping the server copy then played from zero.
    String titleKey(String title) => ResumeStore.buildKey(
      MirrorStreamService.searchTitleFrom(title),
      null,
      null,
    );
    final latestLocal = ResumeStore.latestPerTitle(_localResume);
    final localTitles = {
      for (final entry in _localResume) titleKey(entry.title),
    };
    return [
      for (final entry in latestLocal)
        if (!_hiddenContinueWatching.contains(entry.watchUrl ?? ''))
          (
            resume: entry,
            movie: Movie(
              title: entry.title,
              imageUrl: entry.posterUrl ?? '',
              // Keep the playable URL: without it the card could only open the
              // details page instead of resuming the exact position.
              contentUrl: entry.watchUrl ?? '',
              resumePercentage: entry.fraction,
              dataType: entry.isSeries ? 'series' : 'movie',
              dataEpisode: entry.episode?.toString(),
            ),
          ),
      for (final movie in serverMovies ?? const <Movie>[])
        if (!localTitles.contains(titleKey(movie.title)) &&
            !_hiddenContinueWatching.contains(_continueWatchingKey(movie)))
          (movie: movie, resume: null),
    ];
  }

  Widget _buildContinueWatchingSection(
    SliderSection section,
    List<Movie>? movies,
  ) {
    final rows = _mergedContinueWatching(movies);
    final loaded = movies != null || rows.isNotEmpty;
    if (rows.isEmpty && loaded) return const SizedBox.shrink();
    final screenW = MediaQuery.sizeOf(context).width;
    final cardWidth = screenW < 600
        ? (screenW * 0.46).clamp(150.0, 200.0)
        : screenW < 1024
        ? 220.0
        : screenW < 1440
        ? 270.0
        : 310.0;
    final cardHeight = cardWidth / 16 * 9;
    final sectionHeight = cardHeight + 7 + 16 + 4 + 14 + 6;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildContinueWatchingHeader(section.title),
        SizedBox(
          height: sectionHeight,
          child: !loaded
              ? ListView.builder(
                  scrollDirection: Axis.horizontal,
                  physics: const NeverScrollableScrollPhysics(),
                  padding: const EdgeInsets.only(left: 16, right: 8),
                  itemCount: 3,
                  itemBuilder: (context, index) => Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: ContinueWatchingCardSkeleton(width: cardWidth),
                  ),
                )
              : Builder(
                  builder: (_) {
                    return ListView.builder(
                      scrollDirection: Axis.horizontal,
                      physics: const BouncingScrollPhysics(),
                      padding: const EdgeInsets.only(left: 16, right: 8),
                      itemCount: rows.length,
                      itemBuilder: (_, index) => Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: ContinueWatchingCard(
                          movie: rows[index].movie,
                          resume: rows[index].resume,
                          service: widget.service,
                          profile: _currentProfile,
                          width: cardWidth,
                          onRemove: () => _removeContinueWatching(
                            rows[index].movie,
                            rows[index].resume,
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildContinueWatchingHeader(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const Icon(
            CupertinoIcons.play_circle_fill,
            color: Colors.white,
            size: 16,
          ),
          const SizedBox(width: 7),
          Text(
            title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w700,
              height: 1.2,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSkeletonCard(double width, double height) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: context.dp(4.0)),
      child: ShimmerLoader(
        width: width,
        height: height,
        borderRadius: AppRadius.md,
      ),
    );
  }

  // ─── Home Content ─────────────────────────────────────────────────
  Widget _buildHomeContent() {
    // top padding = header height ~60 + safe area
    final topPad = MediaQuery.paddingOf(context).top + 60.0;
    final hasFeaturedContent = _featuredContent.isNotEmpty;
    final visibleCategories = ShoofliveSeriesCategory.values
        .where(
          (category) => !_homeSectionPreferences.isHidden(
            HomeSectionPreferences.shoofliveCategoryId(category.slug),
          ),
        )
        .toList();
    final visibleHomeSections = _homeSections.where((section) {
      // Continue watching stays available; its visibility is not customizable.
      if (_isContinueWatching(section)) return true;
      final id = HomeSectionPreferences.sliderSectionId(
        title: section.title,
        requestKey: section.requestKey,
      );
      return !_homeSectionPreferences.isHidden(id);
    }).toList();
    final continueWatchingSections = visibleHomeSections
        .where(_isContinueWatching)
        .toList();
    final otherHomeSections = visibleHomeSections
        .where((section) => !_isContinueWatching(section))
        .toList();
    final hasResume = _localResume.isNotEmpty;
    final fallbackResume = hasResume && continueWatchingSections.isEmpty;
    final allSectionsHidden =
        !hasFeaturedContent &&
        visibleCategories.isEmpty &&
        otherHomeSections.isEmpty &&
        continueWatchingSections.isEmpty &&
        !hasResume;
    final showHomeStatus =
        (_homeSections.isEmpty && !hasFeaturedContent && !hasResume) ||
        allSectionsHidden;

    // Keep each Shooflive category section independent from the Fasel home
    // request so its loading and retry states remain discoverable.
    return RefreshIndicator(
      color: Colors.white,
      backgroundColor: Colors.black54,
      onRefresh: () async {
        widget.service.invalidateCataloguePage('home');
        widget.service.invalidateSeriesCategoryCache();
        await Future.wait([
          _initializeData(),
          CloudAccount.instance.hydratePlayback(force: true),
        ]);
      },
      child: ListView.builder(
        padding: const EdgeInsets.only(bottom: 100),
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        itemCount:
            1 +
            continueWatchingSections.length +
            (fallbackResume ? 1 : 0) +
            visibleCategories.length +
            otherHomeSections.length +
            (showHomeStatus ? 1 : 0),
        itemBuilder: (context, index) {
          if (index == 0) {
            if (!hasFeaturedContent) return SizedBox(height: topPad);
            return Column(
              children: [
                // Hero overlaps header → no extra top pad here
                SeriesHeroSlider(
                  featuredContent: _featuredContent,
                  service: widget.service,
                  profile: _currentProfile,
                ),
                const SizedBox(height: 4),
              ],
            );
          }

          var nextIndex = 1;
          if (index < nextIndex + continueWatchingSections.length) {
            return _buildSection(continueWatchingSections[index - nextIndex]);
          }
          nextIndex += continueWatchingSections.length;

          if (fallbackResume && index == nextIndex) {
            return _buildContinueWatchingSection(
              SliderSection(
                title: 'أكمل المشاهدة',
                requestKey: 'continue-local',
              ),
              const [],
            );
          }
          if (fallbackResume) nextIndex++;

          if (index < nextIndex + visibleCategories.length) {
            return _buildSeriesCategorySection(
              visibleCategories[index - nextIndex],
            );
          }
          nextIndex += visibleCategories.length;

          if (index < nextIndex + otherHomeSections.length) {
            return _buildSection(otherHomeSections[index - nextIndex]);
          }
          nextIndex += otherHomeSections.length;

          if (showHomeStatus && index == nextIndex) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 36),
              child: Center(
                child: _isHomeLoading
                    ? const AppLoader()
                    : Column(
                        children: [
                          Text(
                            allSectionsHidden
                                ? 'أخفيت جميع أقسام الواجهة الرئيسية.'
                                : _homeError ?? 'لا يوجد محتوى آخر حاليًا',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white60),
                          ),
                          const SizedBox(height: 8),
                          CupertinoButton(
                            onPressed: allSectionsHidden
                                ? () => _onTabSelected(4)
                                : _initializeData,
                            child: Text(
                              allSectionsHidden
                                  ? 'تخصيص الواجهة الرئيسية'
                                  : 'إعادة المحاولة',
                            ),
                          ),
                        ],
                      ),
              ),
            );
          }
          return const SizedBox.shrink();
        },
      ),
    );
  }

  // ─── Tab children ─────────────────────────────────────────────────
  List<Widget> _buildTabChildren() {
    return [
      // 0 — Home
      _buildHomeContent(),

      // 1 — مسلسلات
      _visitedIndices.contains(1)
          ? SeriesPage(
              service: widget.service,
              embedded: true,
              profile: _currentProfile,
            )
          : const SizedBox(),

      // 2 — أفلام
      _visitedIndices.contains(2)
          ? MoviesPage(
              service: widget.service,
              embedded: true,
              profile: _currentProfile,
            )
          : const SizedBox(),

      // 3 — تصفح (Explore)
      _visitedIndices.contains(3)
          ? ExplorePage(
              service: widget.service,
              embedded: true,
              profile: _currentProfile,
            )
          : const SizedBox(),

      // 4 — الإعدادات
      _visitedIndices.contains(4)
          ? SettingsPage(
              service: widget.service,
              profile: _currentProfile,
              embedded: true,
              homeSections: _homeSections,
              onProfileChanged: (updatedProfile) {
                setState(() {
                  _currentProfile = updatedProfile;
                });
              },
            )
          : const SizedBox(),
    ];
  }

  // ─── Bottom Navigation Bar ────────────────────────────────────────
  Widget _buildBottomNav() {
    final bottomPadding = MediaQuery.paddingOf(context).bottom;

    // Order: الرئيسية | مسلسلات | أفلام | إعدادات | المزيد
    final items = [
      _NavItem(icon: CupertinoIcons.house_fill, label: 'الرئيسية', index: 0),
      _NavItem(icon: CupertinoIcons.tv, label: 'مسلسلات', index: 1),
      _NavItem(icon: CupertinoIcons.film, label: 'أفلام', index: 2),
      _NavItem(icon: CupertinoIcons.settings, label: 'إعدادات', index: 4),
      _NavItem(
        icon: CupertinoIcons.ellipsis_circle,
        label: 'المزيد',
        isMore: true,
      ),
    ];

    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.80),
            border: Border(
              top: BorderSide(
                color: Colors.white.withValues(alpha: 0.09),
                width: 0.5,
              ),
            ),
          ),
          padding: EdgeInsets.only(
            top: 10,
            bottom: bottomPadding > 0 ? bottomPadding : 12,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: items.map((item) {
              final isSelected = item.isMore
                  ? _moreMenuOpen
                  : _selectedTab == item.index;
              return GestureDetector(
                key: item.isMore ? _moreButtonKey : null,
                onTap: () {
                  if (item.isMore) {
                    _openMoreMenu();
                    return;
                  }
                  if (_moreMenuOpen) _closeMoreMenu();
                  _onTabSelected(item.index!);
                },
                behavior: HitTestBehavior.opaque,
                child: SizedBox(
                  width: context.isPhone ? 60 : 84,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? Colors.white.withValues(alpha: 0.14)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          item.icon,
                          size: context.isPhone ? 22 : 27,
                          color: isSelected ? Colors.white : Colors.white38,
                        ),
                      ),
                      const SizedBox(height: 3),
                      AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 200),
                        style: TextStyle(
                          fontSize: context.isPhone ? 10 : 12,
                          fontWeight: isSelected
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: isSelected ? Colors.white : Colors.white38,
                          fontFamily: 'ThmanyahSans',
                        ),
                        child: Text(item.label, textAlign: TextAlign.center),
                      ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
        ),
      ),
    );
  }

  // ─── Top Floating Header (always visible) ─────────────────────────
  Widget _buildTopHeader() {
    final targetProgress = (_selectedTab == 4)
        ? (_scrollOffset / 40.0).clamp(0.0, 1.0)
        : (_scrollOffset / 80.0).clamp(0.0, 1.0);

    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0.0, end: targetProgress),
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeInOutCubic,
        builder: (context, progress, child) {
          if (_selectedTab == 4 && progress == 0.0) {
            return const SizedBox.shrink();
          }

          final double blurSigma = progress * 12.0;
          final Color backgroundColor = Colors.black.withValues(
            alpha: progress * 0.55,
          );

          return ClipRect(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
              child: Container(
                color: backgroundColor,
                child: SafeArea(
                  bottom: false,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 400),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, animation) {
                      final slide =
                          Tween<Offset>(
                            begin: const Offset(0, -0.2),
                            end: Offset.zero,
                          ).animate(
                            CurvedAnimation(
                              parent: animation,
                              curve: Curves.easeOutCubic,
                            ),
                          );
                      return FadeTransition(
                        opacity: animation,
                        child: SlideTransition(position: slide, child: child),
                      );
                    },
                    child: _selectedTab == 4
                        ? Opacity(
                            opacity: progress,
                            child: Container(
                              key: const ValueKey('settings_title_header'),
                              height: 56,
                              alignment: Alignment.center,
                              child: const Text(
                                'الإعدادات',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 17,
                                  fontWeight: FontWeight.bold,
                                  fontFamily: 'ThmanyahSans',
                                ),
                              ),
                            ),
                          )
                        : Padding(
                            key: const ValueKey('welcome_header'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                            child: Row(
                              children: [
                                // ── Left: Avatar ──
                                // Display only: tapping it no longer opens the
                                // profile/name editor. Profile editing lives in
                                // Settings → «البروفايل».
                                Container(
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: Colors.white30,
                                      width: 1.5,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withValues(
                                          alpha: 0.3,
                                        ),
                                        blurRadius: 6,
                                        offset: const Offset(0, 2),
                                      ),
                                    ],
                                  ),
                                  child: _currentProfile.avatarUrl.isEmpty
                                      ? const CircleAvatar(
                                          radius: 17,
                                          backgroundColor: AppColors.surface,
                                          child: Icon(
                                            CupertinoIcons.person,
                                            size: 18,
                                            color: Colors.white54,
                                          ),
                                        )
                                      : ClipOval(
                                          child: SizedBox(
                                            width: 34,
                                            height: 34,
                                            child: AppCachedImage(
                                              imageUrl:
                                                  _currentProfile.avatarUrl,
                                              fit: BoxFit.cover,
                                            ),
                                          ),
                                        ),
                                ),
                                const SizedBox(width: 10),

                                // ── Title ──
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.baseline,
                                  textBaseline: TextBaseline.alphabetic,
                                  children: [
                                    const Text(
                                      'مرحبًا، ',
                                      style: TextStyle(
                                        color: Colors.white70,
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                        fontFamily: 'ThmanyahSans',
                                      ),
                                    ),
                                    _AnimatedGradientText(
                                      text: _currentProfile.name,
                                      style: const TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.bold,
                                        fontFamily: 'ThmanyahSans',
                                      ),
                                    ),
                                  ],
                                ),

                                const Spacer(),

                                // ── قائمتي ──
                                _HeaderIconButton(
                                  icon: CupertinoIcons.bookmark,
                                  onTap: () {
                                    if (_moreMenuOpen) _closeMoreMenu();
                                    Navigator.push(
                                      context,
                                      CupertinoPageRoute(
                                        builder: (_) => WatchlistPage(
                                          service: widget.service,
                                          profile: _currentProfile,
                                        ),
                                      ),
                                    );
                                  },
                                ),
                                const SizedBox(width: 8),

                                // ── تصفح ──
                                _HeaderIconButton(
                                  icon: CupertinoIcons.compass,
                                  active: _selectedTab == 3,
                                  onTap: () {
                                    if (_moreMenuOpen) _closeMoreMenu();
                                    _onTabSelected(3);
                                  },
                                ),
                                const SizedBox(width: 8),

                                _HeaderIconButton(
                                  icon: CupertinoIcons.search,
                                  onTap: () {
                                    if (_moreMenuOpen) _closeMoreMenu();
                                    Navigator.push(
                                      context,
                                      CupertinoPageRoute(
                                        builder: (_) =>
                                            SearchPage(service: widget.service),
                                      ),
                                    );
                                  },
                                ),
                              ],
                            ),
                          ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          // ── Main content ──
          NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification.depth != 0 ||
                  notification.metrics.axis != Axis.vertical) {
                return false;
              }

              final pixels = notification.metrics.pixels;
              if (pixels == _scrollOffset) return false;

              void apply() {
                if (!mounted || pixels == _scrollOffset) return;
                setState(() {
                  _scrollOffset = pixels;
                  _tabScrollOffsets[_selectedTab] = pixels;
                });
              }

              runOutsideLayout(apply);
              return false;
            },
            // Keep the same element tree when the player changes orientation.
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: context.maxContentWidth),
                child: IndexedStack(
                  index: _selectedTab,
                  children: _buildTabChildren(),
                ),
              ),
            ),
          ),

          // ── Top header (always visible on all tabs) ──
          // Must stay a direct Stack child: `_buildTopHeader` returns a
          // Positioned, and a Positioned may only be mounted straight inside a
          // Stack. Wrapping it in Center/ConstrainedBox is a hard error.
          _buildTopHeader(),

          // ── Bottom nav ──
          // Full width on every size: its backdrop blur has to cover the screen
          // edges, so constraining it would leave unblurred strips at the sides.
          Positioned(bottom: 0, left: 0, right: 0, child: _buildBottomNav()),
        ],
      ),
    );
  }
}

// ─── Nav Item Model ───────────────────────────────────────────────────────────
class _NavItem {
  final IconData icon;
  final String label;
  final int? index;
  final bool isMore;
  const _NavItem({
    required this.icon,
    required this.label,
    this.index,
    this.isMore = false,
  });
}

// ─── Header Icon Button ───────────────────────────────────────────────────────
class _HeaderIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final bool active;

  const _HeaderIconButton({
    required this.icon,
    required this.onTap,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        // Tablet chrome: a 36 px circle reads as a dot on an 834 px screen.
        width: context.isPhone ? 36 : 46,
        height: context.isPhone ? 36 : 46,
        decoration: BoxDecoration(
          color: active
              ? Colors.white.withValues(alpha: 0.20)
              : Colors.black.withValues(alpha: 0.35),
          shape: BoxShape.circle,
          border: Border.all(
            color: Colors.white.withValues(alpha: active ? 0.25 : 0.08),
            width: 0.8,
          ),
        ),
        child: Center(
          child: Icon(
            icon,
            color: Colors.white,
            size: context.isPhone ? 19 : 24,
          ),
        ),
      ),
    );
  }
}

// ─── More Menu Overlay ────────────────────────────────────────────────────────
class _MoreMenuItem {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _MoreMenuItem({
    required this.icon,
    required this.label,
    required this.onTap,
  });
}

class _MoreMenuOverlay extends StatelessWidget {
  final Offset anchorOffset;
  final Size anchorSize;
  final Animation<double> animation;
  final VoidCallback onDismiss;
  final List<_MoreMenuItem> items;

  const _MoreMenuOverlay({
    required this.anchorOffset,
    required this.anchorSize,
    required this.animation,
    required this.onDismiss,
    required this.items,
  });

  @override
  Widget build(BuildContext context) {
    final scaleFactor = context.isPhone ? 0.95 : context.scale;
    final screenSize = MediaQuery.sizeOf(context);
    final screenWidth = screenSize.width;
    final menuGap = (8.0 * scaleFactor).clamp(6.0, 12.0);
    final showAbove = anchorOffset.dy > screenSize.height / 2;
    final menuTop = anchorOffset.dy + anchorSize.height + menuGap;
    final menuBottom = screenSize.height - anchorOffset.dy + menuGap;
    final menuWidth = (185.0 * scaleFactor).clamp(185.0, 230.0);

    final showOnLeft = anchorOffset.dx < screenWidth / 2;

    // Material removes the yellow debug underline inside the OverlayEntry.
    return Material(
      type: MaterialType.transparency,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(
          children: [
            // Dismiss area
            Positioned.fill(
              child: GestureDetector(
                onTap: onDismiss,
                behavior: HitTestBehavior.translucent,
                child: const SizedBox.expand(),
              ),
            ),

            // Menu panel
            Positioned(
              top: showAbove ? null : menuTop,
              bottom: showAbove ? menuBottom : null,
              left: showOnLeft ? anchorOffset.dx : null,
              right: showOnLeft
                  ? null
                  : screenWidth - anchorOffset.dx - anchorSize.width,
              child: Directionality(
                textDirection: TextDirection.rtl,
                child: AnimatedBuilder(
                  animation: animation,
                  builder: (_, child) => FadeTransition(
                    opacity: animation,
                    child: ScaleTransition(
                      scale: Tween<double>(
                        begin: 0.85,
                        end: 1.0,
                      ).animate(animation),
                      alignment: showAbove
                          ? (showOnLeft
                                ? Alignment.bottomLeft
                                : Alignment.bottomRight)
                          : (showOnLeft
                                ? Alignment.topLeft
                                : Alignment.topRight),
                      child: child,
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 40, sigmaY: 40),
                      child: Container(
                        width: menuWidth,
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.50),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.15),
                            width: 0.8,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.55),
                              blurRadius: 25,
                              offset: const Offset(0, 10),
                            ),
                          ],
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (int i = 0; i < items.length; i++) ...[
                              _buildItem(context, items[i], scaleFactor),
                              if (i < items.length - 1)
                                Divider(
                                  height: 1,
                                  thickness: 0.5,
                                  color: Colors.white.withValues(alpha: 0.08),
                                  indent: 14,
                                  endIndent: 14,
                                ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildItem(
    BuildContext context,
    _MoreMenuItem item,
    double scaleFactor,
  ) {
    final itemHPad = (16.0 * scaleFactor).clamp(14.0, 20.0);
    final itemVPad = (12.0 * scaleFactor).clamp(10.0, 16.0);
    final iconBoxSize = (22.0 * scaleFactor).clamp(20.0, 26.0);
    final iconImageSize = (18.0 * scaleFactor).clamp(16.0, 22.0);
    final fontSize = (14.0 * scaleFactor).clamp(13.0, 17.0);
    final spacing = (12.0 * scaleFactor).clamp(10.0, 16.0);

    return GestureDetector(
      onTap: item.onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: itemHPad, vertical: itemVPad),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            // Icon (In RTL, this renders on the right; in LTR, on the left)
            SizedBox(
              width: iconBoxSize,
              height: iconBoxSize,
              child: Center(
                child: Icon(
                  item.icon,
                  color: Colors.white70,
                  size: iconImageSize,
                ),
              ),
            ),
            SizedBox(width: spacing),
            // Text (In RTL, this renders on the left, aligned right; in LTR, on the right)
            Expanded(
              child: Text(
                item.label,
                textAlign: TextAlign.start,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: fontSize,
                  fontWeight: FontWeight.w500,
                  fontFamily: 'ThmanyahSans',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Animated Gradient Text Widget ───────────────────────────────────────────
class _AnimatedGradientText extends StatefulWidget {
  final String text;
  final TextStyle style;

  const _AnimatedGradientText({required this.text, required this.style});

  @override
  State<_AnimatedGradientText> createState() => _AnimatedGradientTextState();
}

class _AnimatedGradientTextState extends State<_AnimatedGradientText>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return ShaderMask(
          shaderCallback: (bounds) {
            return LinearGradient(
              colors: const [
                Color(0xFFBFC2C8),
                Colors.white,
                Color(0xFFBFC2C8),
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              tileMode: TileMode.repeated,
              transform: _SlidingGradientTransform(
                slidePercent: _controller.value,
              ),
            ).createShader(bounds);
          },
          child: Text(
            widget.text,
            style: widget.style.copyWith(color: Colors.white),
          ),
        );
      },
    );
  }
}

class _SlidingGradientTransform extends GradientTransform {
  final double slidePercent;
  const _SlidingGradientTransform({required this.slidePercent});

  @override
  Matrix4? transform(Rect bounds, {TextDirection? textDirection}) {
    // Slide horizontally
    return Matrix4.translationValues(bounds.width * slidePercent, 0.0, 0.0);
  }
}
