import 'dart:async';
import 'dart:io';
import 'dart:ui' hide TextStyle, Gradient;
import 'dart:math' as math;
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/core/models/watch_data.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/services/cloud_account.dart';
import 'package:fasel_plus/services/mirror_stream_service.dart';
import 'package:fasel_plus/services/playback_sync_policy.dart';
import 'package:fasel_plus/core/utils/top_notification.dart';
import 'package:fasel_plus/core/utils/video_logger.dart';
import 'package:fasel_plus/core/utils/html_parser.dart';
import 'package:fasel_plus/core/widgets/app_back_button.dart';
import 'package:fasel_plus/features/profile/downloads_page.dart';
import 'package:fasel_plus/features/profile/login_page.dart';
import 'package:fasel_plus/features/profile/sign_up_page.dart';
import 'package:fasel_plus/features/profile/subscription_activation_page.dart';
import 'package:fasel_plus/features/player/playback_recovery.dart';
import 'package:fasel_plus/features/player/source_player_fallback.dart';
import 'package:fasel_plus/features/player/shooflive_player_page.dart';
import 'package:fasel_plus/features/player/episode_display_label.dart';
import 'package:fasel_plus/features/player/video_fit_mode.dart';
import 'package:fasel_plus/features/player/airplay_route_picker.dart';
import 'package:fasel_plus/features/player/playback_quality_links.dart';
import 'package:fasel_plus/services/streaming_access.dart';
import 'package:fasel_plus/services/subscription_access.dart';
import 'package:fasel_plus/features/profile/widgets/streaming_blocked_view.dart';
import 'package:fasel_plus/core/widgets/app_cached_image.dart';
import 'package:fasel_plus/core/widgets/app_loader.dart';
import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/core/extensions/layout_extension.dart';
import 'package:fasel_plus/core/constants/app_constants.dart' hide AppColors;
part 'video_player_components.dart';

/// A premium video player page inspired by the Fasel+ web player.
/// Features: skip-intro, next-episode, autoplay countdown, double-tap seek,
/// glassmorphism controls, and smooth animations.
class VideoPlayerPage extends StatefulWidget {
  final FaselService service;
  final String watchUrl;
  final String? title;
  final String? subtitle;
  final String? posterUrl;
  final bool isLocalPage;
  final String? dataType;
  final Movie? fallbackMovie;
  final bool isAutoNext;

  /// Optional already-resolved media URL. When set, skips the Fasel resolver
  /// while retaining the episode URL as the resume/history identity.
  final String? directStreamUrl;
  final Map<String, String> directStreamHeaders;

  /// Ephemeral, pre-resolved Shooflive server/quality URLs for this episode.
  /// Kept in memory only; not written to resume/history or shared with Fasel.
  final List<ShoofliveServer> directStreamServers;

  /// Route-local updates while other providers finish resolving. Not persisted.
  final ValueListenable<List<ShoofliveServer>>? directStreamServerUpdates;

  /// Season and episode numbers of what is playing.
  ///
  /// Passed explicitly by the caller that knows them (`episodes_section`), so
  /// the mirror is asked for *that* episode and the header can show it. The
  /// watch page itself carries no episode labels.
  final int? season;
  final int? episode;
  final List<Episode> seasonEpisodes;

  const VideoPlayerPage({
    super.key,
    required this.service,
    required this.watchUrl,
    this.title,
    this.subtitle,
    this.posterUrl,
    this.isLocalPage = false,
    this.dataType,
    this.fallbackMovie,
    this.isAutoNext = false,
    this.directStreamUrl,
    this.directStreamHeaders = const {},
    this.directStreamServers = const [],
    this.directStreamServerUpdates,
    this.season,
    this.episode,
    this.seasonEpisodes = const [],
  });

  @override
  State<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends State<VideoPlayerPage>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  // Native player core (video_player → AVPlayer on iOS).
  VideoPlayerController? _controller;
  WatchPageData? _watchData;
  Future<WatchPageData?>? _fullWatchDataFuture;
  final Set<String> _savedWatchHistoryActions = {};

  bool _isLoading = true;
  bool _hasError = false;
  String _errorMessage = '';
  bool _authorizationFailureSeen = false;
  bool _useSourcePlayerFallback = false;
  String? _sourcePlayerFallbackUrl;
  String? _sourcePlayerFallbackReferer;

  // Granular notifiers — only rebuild the widgets that listen to them
  final ValueNotifier<Duration> _positionNotifier = ValueNotifier(
    Duration.zero,
  );
  final ValueNotifier<Duration> _durationNotifier = ValueNotifier(
    Duration.zero,
  );
  final ValueNotifier<bool> _bufferingNotifier = ValueNotifier(false);
  final ValueNotifier<bool> _playingNotifier = ValueNotifier(false);
  final ValueNotifier<bool> _endedNotifier = ValueNotifier(false);

  /// `video_player` polls AVPlayer's position every 100 ms. The chrome only
  /// needs ~10 ticks/s, and each push rebuilds the time row and seek bar.
  DateTime _lastPositionPush = DateTime.fromMillisecondsSinceEpoch(0);
  static const Duration _positionPushInterval = Duration(milliseconds: 100);

  // Stale async guard: increments on every _loadVideo call
  int _loadId = 0;
  int _playerInitId = 0; // Guard for double initialization

  /// Guards against stacking two copies of the episodes sheet.
  bool _episodesSheetOpen = false;
  bool _playerSettingsOpen = false;

  /// Whether the season/episode list was already recovered from the title page.
  ///
  /// One attempt only: the recovery is what fills a multi-season list when the
  /// player was opened from a hero slider, and repeating it on every menu open
  /// would hammer the title endpoint.
  bool _seriesMetadataTried = false;

  /// Watchlist state for the player's heart button.
  bool _inWatchlist = false;
  bool _watchlistBusy = false;

  /// Guards the one-time "mark as finished" write.
  bool _finishedMarked = false;

  /// Record found by watch URL when the title/season/episode spellings did not
  /// match. Subsequent saves reuse its identity so a second record is not
  /// created next to the real one.
  ResumeEntry? _resumeFallback;

  /// True while a player panel (episodes/settings) is preparing its data.
  bool _panelLoading = false;

  // Controls visibility
  bool _showControls = true;
  bool _restoreAllOrientations = false;
  final FocusNode _playerFocusNode = FocusNode(debugLabel: 'Player remote');

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Match the startup orientation policy: large displays (including TVs)
    // permit landscape, while phones return to portrait after fullscreen.
    _restoreAllOrientations = MediaQuery.sizeOf(context).shortestSide > 600;
  }

  Timer? _hideControlsTimer;

  // Skip intro
  bool _showSkipIntro = false;

  // Next episode
  bool _showNextEpisode = false;

  // Autoplay countdown
  bool _showAutoplay = false;
  int _autoplayCountdown = 6;
  int _autoplayCountdownTotal = 6;
  Timer? _autoplayTimer;
  bool _autoplayCancelled = false;

  // Seeking
  bool _isSeeking = false;
  double _seekPosition = 0;

  // Volume
  double _currentVolume = 1.0;

  // Animation controllers
  late AnimationController _controlsAnimController;
  late Animation<double> _controlsOpacity;
  late AnimationController _skipIntroAnimController;
  late AnimationController _nextEpAnimController;

  // Double tap seek
  bool _showForwardSeek = false;
  bool _showBackwardSeek = false;
  Timer? _seekAnimTimer;

  // Locked controls
  bool _isLocked = false;

  /// How the stream fills the player. `original` is the default so the episode
  /// keeps its real frame instead of being stretched over the whole screen.
  VideoFitMode _videoFitMode = VideoFitMode.original;

  // Playback speed
  double _playbackSpeed = 1.0;

  // Quality switch
  bool _isChangingQuality = false;
  String _currentQualityLabel = 'تلقائي';

  // Only the current playback route owns its signed quality URLs. Never persist
  // or share them across episodes; a new resolution clears the old lease first.
  final PlaybackQualityLinks _qualityLinks = PlaybackQualityLinks();
  bool _qualityLookupAttempted = false;
  ShoofliveServer? _activeShoofliveServer;
  String _activeShoofliveQuality = 'تلقائي';

  List<ShoofliveServer> get _shoofliveServers =>
      widget.directStreamServerUpdates?.value ?? widget.directStreamServers;

  void _onShoofliveServersChanged() {
    if (!mounted || _isDisposed) return;
    final selected = _activeShoofliveServer;
    if (selected != null) {
      for (final server in _shoofliveServers) {
        if (server.name == selected.name && server.url == selected.url) {
          _activeShoofliveServer = server;
          break;
        }
      }
    }
    setState(() {});
  }

  /// Label shown in the switch badge, and whether the switch failed.
  String _qualityBadgeLabel = '';
  bool _qualityBadgeFailed = false;
  bool _qualityBadgeDone = false;

  /// A stream swap is running. Separate from [_isChangingQuality], which also
  /// stays true while the short "done" badge is visible, so a second pick is not
  /// silently ignored during that confirmation window.
  bool _qualitySwitching = false;
  int _qualitySwitchId = 0;

  // Watch Progress throttling
  double _lastSentPosition = -1;
  int _lastSentPercent = -1;
  DateTime _lastSentTime = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _localSaveTimer;

  /// Safety checkpoint for a very long continuous play. The cloud copy is
  /// otherwise refreshed only when playback stops or the app leaves the
  /// foreground; the local record itself is written every few seconds.
  Timer? _checkpointTimer;
  bool _isDisposed = false;
  bool _isTransitioningToNext = false;
  bool _smartDownloadTriggered = false;
  String? _currentResolvedStreamUrl;
  final Set<String> _loadingEpisodeDownloads = {};

  /// Seeking preview: a second, paused player renders the frame under the thumb
  /// (Netflix-style). It is created only when a drag starts and released shortly
  /// after the drag ends, so normal playback never pays for it.
  VideoPlayerController? _previewController;
  String? _previewUrl;
  Map<String, String>? _previewHeaders;
  Timer? _previewDisposeTimer;
  bool _previewLoading = false;
  bool _previewSeeking = false;
  Duration? _previewTarget;
  DateTime _lastPreviewSeek = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    for (final server in _shoofliveServers) {
      if (server.url == widget.directStreamUrl) {
        _activeShoofliveServer = server;
        break;
      }
    }
    widget.directStreamServerUpdates?.addListener(_onShoofliveServersChanged);
    CastService().addListener(_onCastServiceChanged);

    // Enter portrait first: the subscription check (and its code card) happens
    // before playback, and reading/typing a code in the player's landscape
    // layout was awkward. Landscape is locked only once playback may start.
    // Do not rotate large displays/TVs to portrait during access checks.
    final platformViews = WidgetsBinding.instance.platformDispatcher.views;
    if (platformViews.isNotEmpty) {
      final shortestSide =
          platformViews.first.physicalSize.shortestSide /
          platformViews.first.devicePixelRatio;
      _restoreAllOrientations = shortestSide > 600;
      if (!_restoreAllOrientations) {
        SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
      }
    }
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

    _controlsAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _controlsOpacity = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(parent: _controlsAnimController, curve: Curves.easeInOut),
    );
    _controlsAnimController.value = 1.0;

    _skipIntroAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
    );

    _nextEpAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
    );

    // Enable wakelock so screen doesn't sleep during playback
    WakelockPlus.enable();

    _localSaveTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(_saveAndSyncProgress(localOnly: true)),
    );
    _checkpointTimer = Timer.periodic(
      PlaybackSyncPolicy.checkpoint,
      (_) => _playbackCheckpoint(),
    );
    WidgetsBinding.instance.addObserver(this);

    _beginPlayback();
  }

  /// Downloaded files bypass both gates. Network playback first requires the
  /// viewer's local account, then asks the subscription server for permission.
  Future<void> _beginPlayback() async {
    if (_isLocalPlayback) {
      await _enterPlayerLandscape();
      if (!mounted || _isDisposed) return;
      _loadVideo();
      return;
    }
    if (!mounted) return;
    setState(() {
      _accessChecking = true;
      _needsSignIn = false;
      _needsActivation = false;
      _accessKind = null;
    });
    // The silent content transport has its own identity. Only the viewer's
    // local session grants permission to attempt a network stream.
    final signedIn = await LocalAccountStore.isSignedIn();
    if (!mounted || _isDisposed) return;
    if (!signedIn) {
      setState(() {
        _accessChecking = false;
        _needsSignIn = true;
      });
      return;
    }
    final account = await LocalAccountStore.current();
    if (!mounted || _isDisposed) return;
    if (account == null || !account.activated) {
      setState(() {
        _accessChecking = false;
        _needsActivation = true;
      });
      return;
    }
    final access = StreamingAccess();
    final result = await access.check();
    access.close();
    if (!mounted || _isDisposed) return;
    if (!await LocalAccountStore.isSignedIn()) {
      if (!mounted || _isDisposed) return;
      setState(() {
        _accessChecking = false;
        _needsSignIn = true;
      });
      return;
    }
    if (!mounted || _isDisposed) return;
    final currentAccount = await LocalAccountStore.current();
    if (!mounted || _isDisposed) return;
    if (currentAccount == null || !currentAccount.activated) {
      setState(() {
        _accessChecking = false;
        _needsActivation = true;
      });
      return;
    }
    if (!result.isAllowed) {
      _stopAccessWatchers();
      setState(() {
        _accessChecking = false;
        _accessKind = result.kind;
      });
      return;
    }
    setState(() => _accessChecking = false);
    await _enterPlayerLandscape();
    if (!mounted || _isDisposed) return;
    _scheduleAccessWatchers(result.expiresAt);
    _loadVideo();
  }

  Future<bool> _acquireStreamLease() async {
    if (_isLocalPlayback) return true;
    final releasing = _streamLeaseRelease;
    if (releasing != null) await releasing;
    if (_streamLeaseId != null) return true;
    final pending = _streamLeaseStart;
    if (pending != null) return pending;
    final operation = _requestStreamLease();
    _streamLeaseStart = operation;
    return operation.whenComplete(() {
      if (identical(_streamLeaseStart, operation)) _streamLeaseStart = null;
    });
  }

  Future<bool> _requestStreamLease() async {
    final user = CloudAccount.instance.auth.currentUser;
    if (user == null) return false;
    final access = SubscriptionAccess();
    StreamLeaseResult result;
    try {
      result = await access.startStream(user);
    } finally {
      access.close();
    }
    final leaseId = result.leaseId;
    if (!result.allowed || leaseId == null) return false;
    if (!mounted || _isDisposed) {
      final cleanup = SubscriptionAccess();
      try {
        await cleanup.stopStream(user, leaseId);
      } finally {
        cleanup.close();
      }
      return false;
    }
    _streamLeaseId = leaseId;
    _streamLeaseTimer?.cancel();
    _streamLeaseTimer = Timer.periodic(
      const Duration(seconds: 25),
      (_) => unawaited(_renewStreamLease()),
    );
    return true;
  }

  Future<void> _renewStreamLease() async {
    final leaseId = _streamLeaseId;
    if (leaseId == null || _streamLeaseRenewing || _isDisposed) return;
    final user = CloudAccount.instance.auth.currentUser;
    if (user == null) {
      await _loseStreamLease(leaseId);
      return;
    }
    _streamLeaseRenewing = true;
    var renewed = false;
    final access = SubscriptionAccess();
    try {
      renewed = await access.renewStream(user, leaseId);
    } finally {
      access.close();
      _streamLeaseRenewing = false;
    }
    if (_streamLeaseId != leaseId || _isDisposed) return;
    if (!renewed) await _loseStreamLease(leaseId);
  }

  Future<void> _loseStreamLease(String leaseId) async {
    if (_streamLeaseId != leaseId) return;
    _streamLeaseId = null;
    _streamLeaseTimer?.cancel();
    _streamLeaseTimer = null;
    try {
      await _controller?.pause();
    } catch (_) {}
    final user = CloudAccount.instance.auth.currentUser;
    if (user != null) {
      final access = SubscriptionAccess();
      try {
        await access.stopStream(user, leaseId);
      } finally {
        access.close();
      }
    }
    if (mounted && !_isDisposed) {
      _stopAccessWatchers();
      setState(() => _accessKind = StreamingAccessKind.otherDevice);
    }
  }

  Future<void> _releaseStreamLease() {
    final pending = _streamLeaseRelease;
    if (pending != null) return pending;
    final operation = _releaseStreamLeaseImpl();
    _streamLeaseRelease = operation;
    return operation.whenComplete(() {
      if (identical(_streamLeaseRelease, operation)) {
        _streamLeaseRelease = null;
      }
    });
  }

  Future<void> _releaseStreamLeaseImpl() async {
    final pendingStart = _streamLeaseStart;
    if (pendingStart != null) {
      try {
        await pendingStart;
      } catch (_) {}
    }
    final leaseId = _streamLeaseId;
    _streamLeaseId = null;
    _streamLeaseTimer?.cancel();
    _streamLeaseTimer = null;
    if (leaseId == null) return;
    final user = CloudAccount.instance.auth.currentUser;
    if (user == null) return;
    final access = SubscriptionAccess();
    try {
      await access.stopStream(user, leaseId);
    } finally {
      access.close();
    }
  }

  /// Enters the immersive player presentation.
  ///
  /// Phones still lock to landscape so the video gets a consistent fullscreen
  /// surface. iPads and TVs keep the user's current orientation: forcing an
  /// iPad to rotate breaks portrait playback and can dismiss Split View.
  Future<void> _enterPlayerLandscape() async {
    if (_restoreAllOrientations) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      if (mounted && !_isDisposed) setState(() {});
      return;
    }

    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    await Future<void>.delayed(const Duration(milliseconds: 220));
    if (!mounted || _isDisposed) return;
    // Rebuild with the landscape MediaQuery after the rotation.
    setState(() {});
  }

  /// Called from the blocked screen: verify again and start when allowed.
  Future<void> _retryAccess() async {
    if (_accessChecking) return;
    _accessKind = null;
    await _beginPlayback();
  }

  void _scheduleAccessWatchers(DateTime? expiresAt) {
    _scheduleAccessExpiry(expiresAt);
    _accessRecheckTimer?.cancel();
    _accessRecheckTimer = Timer.periodic(
      _accessRecheckInterval,
      (_) => unawaited(_refreshAccessSilently()),
    );
  }

  void _stopAccessWatchers() {
    _accessExpiryTimer?.cancel();
    _accessRecheckTimer?.cancel();
  }

  /// Pauses and blocks when the server no longer allows the stream. Used on a
  /// timer (clock tampering / late revocation) and when the app comes back.
  Future<void> _refreshAccessSilently() async {
    if (!mounted ||
        _isDisposed ||
        _isLocalPlayback ||
        _accessChecking ||
        _needsSignIn ||
        _needsActivation) {
      return;
    }
    if (!await LocalAccountStore.isSignedIn()) {
      if (!mounted || _isDisposed) return;
      _stopAccessWatchers();
      await _controller?.pause();
      await _releaseStreamLease();
      if (!mounted || _isDisposed) return;
      unawaited(_saveAndSyncProgress(forced: true, localOnly: true));
      setState(() {
        _accessKind = null;
        _needsSignIn = true;
      });
      return;
    }
    if (!mounted || _isDisposed) return;
    final account = await LocalAccountStore.current();
    if (!mounted || _isDisposed) return;
    if (account == null || !account.activated) {
      _stopAccessWatchers();
      await _controller?.pause();
      await _releaseStreamLease();
      if (!mounted || _isDisposed) return;
      unawaited(_saveAndSyncProgress(forced: true, localOnly: true));
      setState(() {
        _accessKind = null;
        _needsActivation = true;
      });
      return;
    }
    final access = StreamingAccess();
    StreamingAccessResult result;
    try {
      result = await access.check();
    } finally {
      access.close();
    }
    if (!mounted || _isDisposed) return;
    if (result.isAllowed) {
      _scheduleAccessExpiry(result.expiresAt);
      return;
    }
    _stopAccessWatchers();
    await _controller?.pause();
    await _releaseStreamLease();
    if (!mounted || _isDisposed) return;
    unawaited(_saveAndSyncProgress(forced: true, localOnly: true));
    setState(() => _accessKind = result.kind);
  }

  /// Pause exactly at the end of the granted time and re-check, so a stream
  /// cannot keep running on an expired subscription.
  void _scheduleAccessExpiry(DateTime? expiresAt) {
    _accessExpiryTimer?.cancel();
    final end = expiresAt?.toLocal();
    if (end == null) return;
    final remaining = end.difference(DateTime.now());
    if (remaining <= Duration.zero) return;
    _accessExpiryTimer = Timer(remaining, () async {
      if (!mounted || _isDisposed) return;
      await _refreshAccessSilently();
    });
  }

  Future<void> _pauseAndReleaseForBackground() async {
    if (CastService().isCasting) CastService().disconnect();
    try {
      await _controller?.pause();
    } catch (_) {}
    await _releaseStreamLease();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      if (state == AppLifecycleState.paused && !_isLocalPlayback) {
        // A suspended app cannot guarantee heartbeat delivery. Stop owned local
        // and Cast playback before releasing the server lock; user play resumes
        // only after the listener reacquires a lease.
        unawaited(_pauseAndReleaseForBackground());
      }
      // The viewer is leaving the foreground: this is exactly the moment the
      // saved time should reach the cloud (the local write is already durable).
      unawaited(
        _saveAndSyncProgress(forced: true, pushCloud: true, urgent: true),
      );
      // Background time must not count against the start-up watchdog: iOS
      // suspends the app, so a 20 s budget could expire while the user is away.
      _stallTimer?.cancel();
    } else if (state == AppLifecycleState.resumed) {
      // Validate both the subscription and its exclusive stream lease after
      // background suspension; a missed heartbeat must fail closed.
      if (!_isLocalPlayback) {
        unawaited(_refreshAccessSilently());
        unawaited(_renewStreamLease());
      }
      if (_isLoading && !_hasError && _controller != null) {
        // A still-starting stream gets a fresh full budget after returning.
        _startStallWatchdog(_playerInitId, _playbackRecovery.generation);
      }
    }
  }

  // ==============================================================
  final Stopwatch _loadStopwatch = Stopwatch();
  bool _firstFrameLogged = false;

  /// Last error text the engine reported, shown when playback cannot start.
  String? _lastPlayerError;

  /// Fails the load when no frame arrives, instead of spinning forever.
  Timer? _stallTimer;

  /// True once the master/auto playlist has been tried after a stream error.
  ///
  /// A resolved quality URL can fail while the master playlist plays fine (the
  /// exact split the user saw: episodes on auto worked, movies resolved to a
  /// variant that did not). One bounded retry on the master URL fixes that.
  bool _masterFallbackTried = false;

  /// Header session for the link, obtained once per page from the service that
  /// minted it. `video_player` copies it into every request AVFoundation makes,
  /// so the playlist and each segment are fetched as the client that owns the
  /// signature and the clearance cookie.

  /// Tracks bounded URL fallback, one renewal and buffering-stall grace per load.
  final PlaybackRecovery _playbackRecovery = PlaybackRecovery();

  /// Guards the one-shot "ended" reaction so a completed stream only fires once.
  bool _completedHandled = false;

  /// Guards the one-shot runtime-error reaction so a persistent `hasError` state
  /// only surfaces a single error (and at most one master retry).
  bool _errorHandled = false;

  bool _resumeApplied = false;

  /// Network playback waits for a subscription answer; local files never do.
  bool _accessChecking = false;
  bool _needsSignIn = false;
  String? _streamLeaseId;
  Future<bool>? _streamLeaseStart;
  Future<void>? _streamLeaseRelease;
  Timer? _streamLeaseTimer;
  bool _streamLeaseRenewing = false;
  bool _leasePlayPending = false;
  bool _needsActivation = false;
  StreamingAccessKind? _accessKind;
  Timer? _accessExpiryTimer;
  Timer? _accessRecheckTimer;

  /// Re-asking the server while a stream runs closes the two openings a local
  /// deadline cannot: a device clock moved back, or a subscription revoked
  /// mid-play. Five minutes is a server call, not a heartbeat.
  static const Duration _accessRecheckInterval = Duration(minutes: 5);

  bool get _isLocalPlayback => widget.watchUrl.startsWith('file://');

  // VIDEO LOADING
  // ==============================================================

  Future<void> _loadVideo({bool isAutoRetry = false}) async {
    _loadStopwatch.reset();
    _loadStopwatch.start();
    VideoLogger.log(PlayerOp.init, 'Loading Video Flow Started (t=0ms)');
    VideoLogger.log(
      PlayerOp.init,
      'Hint: s=${widget.season} e=${widget.episode} type=${widget.dataType}',
    );
    final currentLoadId = ++_loadId;
    final qualityGeneration = _qualityLinks.reset();
    _qualityLookupAttempted = false;
    if (!isAutoRetry) _playbackRecovery.resetAutomaticRetries();
    _playbackRecovery.startLoad();

    // Cancel timers from previous load
    _hideControlsTimer?.cancel();
    _autoplayTimer?.cancel();
    _autoplayTimer = null;
    _seekAnimTimer?.cancel();
    _stallTimer?.cancel();

    // Stop previous playback (fire-and-forget on first load)
    unawaited(_controller?.pause());

    // Reset ALL transient playback state so nothing leaks from previous episode
    _watchData = null;
    _fullWatchDataFuture = null;
    _authorizationFailureSeen = false;
    _useSourcePlayerFallback = false;
    _sourcePlayerFallbackUrl = null;
    _sourcePlayerFallbackReferer = null;
    _hasError = false;
    _errorMessage = '';
    _showSkipIntro = false;
    _showNextEpisode = false;
    _showAutoplay = false;
    _autoplayCancelled = false;
    _autoplayCountdown = 6;
    _isSeeking = false;
    _seekPosition = 0;
    _showForwardSeek = false;
    _showBackwardSeek = false;
    _isChangingQuality = false;
    _qualitySwitching = false;
    ++_qualitySwitchId;
    _qualityBadgeDone = false;
    _qualityBadgeFailed = false;
    _currentQualityLabel = 'تلقائي';
    // Every new playback starts in the stream's own frame, exactly like an
    // episode; the viewer can still cycle cover/stretch from the player.
    _videoFitMode = VideoFitMode.original;
    _positionNotifier.value = Duration.zero;
    _durationNotifier.value = Duration.zero;
    _bufferingNotifier.value = false;
    _playingNotifier.value = false;
    _endedNotifier.value = false;
    _skipIntroAnimController.reset();
    _nextEpAnimController.reset();
    _lastSentPosition = -1;
    _lastSentPercent = -1;
    _lastSentTime = DateTime.fromMillisecondsSinceEpoch(0);
    _smartDownloadTriggered = false;
    _currentResolvedStreamUrl = null;
    _masterFallbackTried = false;

    try {
      setState(() {
        _isLoading = true;
        _hasError = false;
        _showControls = true;
      });
      _controlsAnimController.value = 1.0;

      if (widget.isLocalPage) {
        setState(() {
          _isLoading = false;
        });
        _initializePlayer(widget.watchUrl, currentLoadId);
        return;
      }

      final directStream = widget.directStreamUrl;
      if (directStream != null && directStream.isNotEmpty) {
        final uri = Uri.tryParse(directStream);
        if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
          setState(() {
            _isLoading = false;
            _hasError = true;
            _errorMessage = 'رابط البث غير صالح أو غير آمن';
          });
          return;
        }
        _initializePlayer(
          directStream,
          currentLoadId,
          headers: widget.directStreamHeaders,
        );
        return;
      }

      widget.service
          .fetchWatchStartupData(
            widget.watchUrl,
            seriesTitleHint: widget.title,
            seasonHint: widget.season,
            episodeHint: widget.episode,
            subtitleHint: widget.subtitle,
            isSeriesHint: _seriesHint(),
          )
          .then((data) {
            if (currentLoadId != _loadId || !mounted) return;

            if (data == null) {
              setState(() {
                _isLoading = false;
                _hasError = true;
                _errorMessage =
                    'الخادم أرجع صفحة غير صالحة أو فشل تحميل البيانات';
              });
              return;
            }

            _qualityLinks.update(data, generation: qualityGeneration);
            setState(() {
              _watchData = data;
            });
            _refreshWatchlistState();
            if (data.isPartial && _seriesHint() == true) {
              unawaited(_ensureFullWatchData());
            }

            _saveWatchHistory(data);

            String? fallbackStream = data.streamUrl;
            if ((fallbackStream == null || fallbackStream.isEmpty) &&
                data.qualities != null &&
                data.qualities!.isNotEmpty) {
              fallbackStream =
                  data.qualities!['auto'] ??
                  data.qualities!['تلقائي'] ??
                  data.qualities!['1080p'] ??
                  data.qualities!.values.first;
              final selectedQuality = data.qualities!.entries
                  .where((entry) => entry.value == fallbackStream)
                  .firstOrNull;
              if (selectedQuality != null) {
                _currentQualityLabel = selectedQuality.key;
              }
              VideoLogger.log(
                PlayerOp.network,
                'Fallback stream selected from available qualities',
              );
            }

            if (fallbackStream != null && fallbackStream.isNotEmpty) {
              VideoLogger.log(PlayerOp.network, 'Starting resolved stream');
              _initializePlayer(fallbackStream, currentLoadId);
            } else if (!_scheduleAutoRetry(currentLoadId)) {
              setState(() {
                _isLoading = false;
                _hasError = true;
                _errorMessage = 'لم يتم العثور على روابط للبث';
              });
            }
          })
          .catchError((e) {
            VideoLogger.error('Video load fetchWatchPageData failed', e);
            if (currentLoadId != _loadId || !mounted) return;
            if (!_scheduleAutoRetry(currentLoadId)) {
              setState(() {
                _isLoading = false;
                _hasError = true;
                _errorMessage = 'حدث خطأ في تحميل الفيديو';
              });
            }
          });
    } catch (e) {
      VideoLogger.error('Video load outer try block failed', e);
    }
  }

  /// Retries the load silently when the first attempt ends without a stream or
  /// when the resolved stream fails to open.
  ///
  /// The mirror resolution is normally warm by the second attempt, and
  /// faselplus' first request is the piece that fails transiently — that is why
  /// tapping "إعادة المحاولة" used to work while the first open did not.
  /// Returns `true` when a retry was scheduled (caller should not show an error).
  bool _scheduleAutoRetry(int loadId) {
    // Shooflive signed URLs can only be refreshed by the Shooflive resolver;
    // never send their episode identity to the Fasel cache or resolver.
    if (widget.directStreamUrl != null) return false;
    if (!_playbackRecovery.tryScheduleAutomaticRetry()) return false;
    VideoLogger.log(
      PlayerOp.network,
      'Auto-retry ${_playbackRecovery.automaticRetriesUsed}/'
      '${PlaybackRecovery.maxAutomaticRetries} after failed load',
    );
    Future.delayed(const Duration(milliseconds: 700), () {
      if (!mounted || loadId != _loadId) return;
      widget.service.invalidateWatchPageCache(widget.watchUrl);
      _loadVideo(isAutoRetry: true);
    });
    return true;
  }

  void _saveWatchHistory(WatchPageData data) {
    final action = data.watchHistoryAction;
    final title = data.watchHistoryTitle;
    if (action == null || action.isEmpty || title == null || title.isEmpty) {
      return;
    }
    final key = [
      action,
      title,
      data.watchHistorySeason ?? '',
      data.watchHistoryEpisode ?? '',
      data.watchHistorySection ?? '',
    ].join('|');
    if (!_savedWatchHistoryActions.add(key)) return;

    unawaited(
      widget.service
          .saveWatchHistory(
            action: action,
            title: title,
            episode: data.watchHistoryEpisode ?? '',
            type: data.watchHistoryType ?? '',
            section: data.watchHistorySection ?? '',
          )
          .catchError((error) {
            VideoLogger.error('Watch history save failed', error);
            return false;
          }),
    );
  }

  Future<WatchPageData?> _ensureFullWatchData() {
    final existing = _fullWatchDataFuture;
    if (existing != null) return existing;
    if (_watchData != null && !_watchData!.isPartial) {
      return Future.value(_watchData);
    }

    final loadId = _loadId;
    final qualityGeneration = _qualityLinks.generation;
    final startingData = _watchData;
    final future = widget.service
        .fetchWatchPageData(
          widget.watchUrl,
          seriesTitleHint: widget.title,
          seasonHint: widget.season,
          episodeHint: widget.episode,
          subtitleHint: widget.subtitle,
          isSeriesHint: _seriesHint(),
        )
        .then((data) {
          if (!mounted || data == null || loadId != _loadId) return data;
          // A stream remint may finish while metadata is loading. Its newer
          // signed URLs and Referer must not be replaced by this older response.
          final current = _watchData;
          final streamChanged =
              current != null &&
              !identical(current, startingData) &&
              (current.qualities != startingData?.qualities ||
                  current.streamUrl != startingData?.streamUrl ||
                  current.streamReferer != startingData?.streamReferer);
          final merged = streamChanged
              ? data.copyWith(
                  streamUrl: current.streamUrl,
                  streamReferer: current.streamReferer,
                  qualities: current.qualities,
                )
              : data;
          setState(() {
            _watchData = merged;
          });
          if (!streamChanged) {
            _qualityLinks.update(data, generation: qualityGeneration);
          }
          _saveWatchHistory(merged);
          _refreshWatchlistState();
          return merged;
        })
        .whenComplete(() {
          if (loadId == _loadId) _fullWatchDataFuture = null;
        });

    _fullWatchDataFuture = future;
    return future;
  }

  /// Releases [controller] (defaults to the active one): detaches the state
  /// listener immediately and defers the platform dispose to a microtask so it
  /// never runs inside the controller's own notification callback.
  void _disposeController([VideoPlayerController? controller]) {
    final target = controller ?? _controller;
    if (target == null) return;
    if (identical(target, _controller)) _controller = null;
    target.removeListener(_onControllerChanged);
    Future.microtask(() {
      try {
        target.dispose();
      } catch (_) {
        // Already disposed or mid-teardown.
      }
    });
  }

  /// Returns whether the active controller accepted the requested speed.
  Future<bool> _applyPlaybackSpeed(double speed) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return false;
    try {
      await controller.setPlaybackSpeed(speed);
      return identical(controller, _controller);
    } catch (e) {
      VideoLogger.error('setPlaybackSpeed($speed) rejected', e);
      return false;
    }
  }

  /// Builds the right controller for a resolved URL: local downloads use
  /// [VideoPlayerController.file], everything else uses a network controller.
  VideoPlayerController _createController(
    String resolvedUrl,
    Map<String, String> headers,
  ) {
    if (resolvedUrl.startsWith('file://')) {
      return VideoPlayerController.file(
        File(Uri.parse(resolvedUrl).toFilePath()),
      );
    }
    return VideoPlayerController.networkUrl(
      Uri.parse(resolvedUrl),
      formatHint: resolvedUrl.contains('m3u8') ? VideoFormat.hls : null,
      httpHeaders: headers,
    );
  }

  /// Remint all quality links only after their playback-scoped lease ages out.
  /// Normal quality changes use memory; a failed remint never reuses old URLs.
  Future<bool> _refreshQualityLinksIfStale(int loadId) async {
    if (!_qualityLinks.isStale(DateTime.now())) return true;
    try {
      final fresh = await widget.service.renewStreamData(
        watchUrl: widget.watchUrl,
        title: widget.title,
        subtitle: widget.subtitle,
        isSeriesHint: _seriesHint(),
        seasonHint: _resumeSeasonNumber(),
        episodeHint: _resumeEpisodeNumber(),
      );
      if (!mounted ||
          loadId != _loadId ||
          fresh == null ||
          !_qualityLinks.update(fresh, generation: _qualityLinks.generation)) {
        return false;
      }
      _watchData = (_watchData ?? fresh).copyWith(
        streamUrl: fresh.streamUrl,
        streamReferer: fresh.streamReferer,
        qualities: fresh.qualities,
      );
      return true;
    } catch (error) {
      VideoLogger.error('Quality links refresh failed (${error.runtimeType})');
      return false;
    }
  }

  /// Bind each native asset to the page that supplied its current playlist.
  Future<Map<String, String>> _headersForPlayback() {
    final raw = _watchData?.streamReferer ?? widget.watchUrl;
    final page = Uri.parse(BaseService.baseUrl).resolve(raw);
    return widget.service.streamRequestHeaders(page, referer: raw);
  }

  Future<void> _gatePlaybackStart(VideoPlayerController controller) async {
    if (_leasePlayPending) return;
    _leasePlayPending = true;
    try {
      await controller.pause();
      if (!mounted || _isDisposed || !identical(controller, _controller)) {
        return;
      }
      final allowed = await _acquireStreamLease();
      if (!mounted || _isDisposed || !identical(controller, _controller)) {
        return;
      }
      if (!allowed) {
        _stopAccessWatchers();
        setState(() {
          _accessChecking = false;
          _accessKind = StreamingAccessKind.otherDevice;
        });
        return;
      }
      await controller.play();
    } catch (_) {
      if (mounted && !_isDisposed) {
        setState(() => _accessKind = StreamingAccessKind.unavailable);
      }
    } finally {
      _leasePlayPending = false;
    }
  }

  /// Single listener for the current controller. Mirrors engine state into the
  /// granular notifiers the chrome already reads, so the control UI and its
  /// animations stay identical to the previous engine.
  void _onControllerChanged() {
    final controller = _controller;
    if (controller == null || !mounted) return;
    final value = controller.value;
    if (!_isLocalPlayback &&
        value.isPlaying &&
        _streamLeaseId == null &&
        !_leasePlayPending) {
      unawaited(_gatePlaybackStart(controller));
      return;
    }
    _playbackRecovery.observePlaybackPosition(
      position: value.position,
      isPlaying: value.isPlaying && !_isLoading,
      generation: _playbackRecovery.generation,
    );

    // Position (throttled to ~10 ticks/s; AVPlayer polls at 100 ms).
    final now = DateTime.now();
    if (now.difference(_lastPositionPush) >= _positionPushInterval) {
      _lastPositionPush = now;
      // At the end, show the full runtime instead of a shorter last frame:
      // HLS metadata can advertise more than the stream's final frame.
      _positionNotifier.value = ResumeStore.savedEndPosition(
        completed: value.isCompleted,
        position: value.position,
        duration: value.duration,
      );
      _onVideoUpdate();
    }

    _durationNotifier.value = value.duration;
    _bufferingNotifier.value = value.isBuffering;
    _playingNotifier.value = value.isPlaying;

    // Completion (fires once per end, then resets when playback moves off it).
    if (value.isCompleted) {
      if (!_completedHandled) {
        _completedHandled = true;
        _onVideoEnded();
      }
    } else if (_completedHandled) {
      _completedHandled = false;
      _endedNotifier.value = false;
    }

    // Runtime error after a successful open (mid-stream failure).
    if (value.hasError) {
      _handlePlaybackError(value.errorDescription);
    }
  }

  /// Handles a runtime error reported after the stream had already opened.
  void _handlePlaybackError(String? message) {
    if (_errorHandled) return;
    _lastPlayerError = message;
    VideoLogger.error(
      _isAuthorizationFailure(message)
          ? 'Player authorization was refused'
          : 'Player reported a media error',
    );
    if (!mounted) return;
    // Already re-minted and refused again: try another quality, then report.
    if (_renewSignature(
      message,
      loadId: _loadId,
      initId: _playerInitId,
      recoveryGeneration: _playbackRecovery.generation,
    )) {
      return;
    }
    // Ignore transient mid-play errors once frames are already advancing.
    if ((_controller?.value.position ?? Duration.zero) > Duration.zero) return;
    // A quality switch deliberately opens a new stream; its failure is handled
    // in _changeQuality (revert to auto), not as a fatal player error.
    if (_isChangingQuality) return;

    // One bounded retry on the master/auto playlist before reporting.
    if (!_masterFallbackTried) {
      final master = _watchData?.streamUrl ?? _watchData?.qualities?['تلقائي'];
      if (master != null &&
          master.isNotEmpty &&
          master != _currentResolvedStreamUrl &&
          !_playbackRecovery.wasAttempted(
            master,
            _playbackRecovery.generation,
          )) {
        _masterFallbackTried = true;
        _errorHandled = true;
        VideoLogger.log(
          PlayerOp.network,
          'Stream failed; trying an unvisited master/auto URL',
        );
        unawaited(_initializePlayer(master, _loadId));
        return;
      }
    }

    // Then a bounded silent reload (invalidate mirror cache + refetch) — the
    // exact steps of the "إعادة المحاولة" button that make the second attempt
    // succeed when the first open was refused by a cold mirror.
    if (_scheduleAutoRetry(_loadId)) {
      _errorHandled = true;
      return;
    }

    if (_retryNextShoofliveServer()) return;

    _errorHandled = true;
    _stallTimer?.cancel();
    setState(() {
      _isLoading = false;
      _hasError = true;
      _errorMessage = _errorText(message);
    });
  }

  /// Handles a stream that failed to open at all ([VideoPlayerController.initialize]
  /// throwing), which is the common "cannot play" path on iOS.
  void _handleOpenFailure(
    Object error, {
    required int loadId,
    required int initId,
    required int recoveryGeneration,
  }) {
    // The same failure reaches the controller listener first (value.hasError),
    // which already handled it. Avoid reacting twice to one failed open.
    if (_errorHandled || _hasError) return;

    _lastPlayerError = error.toString();
    VideoLogger.error('Player open failed (${error.runtimeType})');

    // A refused signature: re-mint once rather than retrying the same URL.
    if (_renewSignature(
      _lastPlayerError,
      loadId: loadId,
      initId: initId,
      recoveryGeneration: recoveryGeneration,
    )) {
      return;
    }

    // One bounded retry on the master/auto playlist before reporting.
    if (!_masterFallbackTried) {
      final master = _watchData?.streamUrl ?? _watchData?.qualities?['تلقائي'];
      if (master != null &&
          master.isNotEmpty &&
          master != _currentResolvedStreamUrl &&
          !_playbackRecovery.wasAttempted(
            master,
            _playbackRecovery.generation,
          )) {
        _masterFallbackTried = true;
        VideoLogger.log(
          PlayerOp.network,
          'Stream failed to open; trying an unvisited master/auto URL',
        );
        unawaited(_initializePlayer(master, _loadId));
        return;
      }
    }

    // Then a bounded silent reload — the mirror is warm by the second attempt,
    // which is why the retry button succeeds when the first open did not.
    if (_scheduleAutoRetry(_loadId)) return;

    if (_retryNextShoofliveServer()) return;

    _stallTimer?.cancel();
    setState(() {
      _isLoading = false;
      _hasError = true;
      _errorMessage = _errorText(null);
    });
  }

  /// Try the next unvisited Shooflive provider after the current one fails.
  ///
  /// Unlike FaselHD signed links, Shooflive's providers have no common renewal
  /// endpoint. Selecting another independently resolved provider is the bounded
  /// recovery for an HTTP refusal, unavailable host, or unsupported media.
  bool _retryNextShoofliveServer() {
    if (widget.directStreamUrl == null) return false;
    final selected = _activeShoofliveServer;
    if (selected == null) return false;
    for (final server in _shoofliveServers) {
      if (server.name == selected.name && server.url == selected.url) continue;
      final url = _activeShoofliveQuality == 'تلقائي'
          ? server.url
          : server.qualities[_activeShoofliveQuality] ?? server.url;
      if (url.isEmpty ||
          _playbackRecovery.wasAttempted(url, _playbackRecovery.generation)) {
        continue;
      }
      _activeShoofliveServer = server;
      _errorHandled = true;
      _stallTimer?.cancel();
      VideoLogger.log(
        PlayerOp.network,
        'Shooflive provider refused stream; trying another provider',
      );
      unawaited(_initializePlayer(url, _loadId, headers: server.headers));
      return true;
    }
    return false;
  }

  /// Failure text for the error screen.
  ///
  /// The engine's own words are kept, because they say what happened ("HTTP 403",
  /// codec, timeout). The framing says *where* it happened: a refused link is the
  /// source's answer, not the phone's fault, so "على هذا الجهاز" only belongs on
  /// errors the device really causes.
  String _errorText(String? message) {
    if (widget.directStreamUrl != null) {
      return 'تعذّر تشغيل رابط البث. ارجع للحلقة وأعد فتحها للحصول على رابط جديد.';
    }
    final detail = (message ?? '').trim();
    if (detail.isEmpty) {
      return 'تعذّر تشغيل الفيديو، تحقّق من اتصالك ثم أعد المحاولة';
    }
    if (_isAuthorizationFailure(detail)) {
      return 'تعذّر تشغيل الفيديو، تعذّر الوصول إلى الخادم\n$detail';
    }
    return 'تعذّر تشغيل الفيديو\n$detail';
  }

  /// True when [message] is the CDN refusing the link, not a codec or device
  /// problem.  ///
  /// iOS reports it as `CoreMediaErrorDomain -12660` (`HTTP 403: Forbidden`) and
  /// Android as `HttpDataSource$InvalidResponseCodeException … 403`. A signed
  /// link is bound to the client IP and dies six hours after minting, so this is
  /// the one failure that a new signature fixes and a plain retry cannot.
  static bool _isAuthorizationFailure(String? message) {
    if (message == null || message.isEmpty) return false;
    return message.contains('12660') ||
        message.contains('403') ||
        message.toLowerCase().contains('forbidden');
  }

  /// Handles authorization failures without entering the generic retry chain.
  /// A single signature renewal is allowed; after it is consumed, recovery moves
  /// to the next quality whose URL has not been attempted in this load.
  bool _renewSignature(
    String? message, {
    required int loadId,
    required int initId,
    required int recoveryGeneration,
  }) {
    if (widget.directStreamUrl != null || !_isAuthorizationFailure(message)) {
      return false;
    }
    if (!_isCurrentPlaybackOperation(loadId, initId, recoveryGeneration)) {
      return true;
    }

    _errorHandled = true;
    _authorizationFailureSeen = true;
    if (_playbackRecovery.tryBeginRenewal(recoveryGeneration)) {
      unawaited(
        _renewAndReopen(
          loadId: loadId,
          initId: initId,
          recoveryGeneration: recoveryGeneration,
        ),
      );
    } else if (!_playbackRecovery.isRenewalInProgress) {
      unawaited(
        _openNextQuality(
          message,
          loadId: loadId,
          initId: initId,
          recoveryGeneration: recoveryGeneration,
        ),
      );
    }
    return true;
  }

  /// Requests one fresh link and reopens it. Errors are terminal after this
  /// bounded attempt; a failed refresh must not leave the loading overlay alive.
  Future<void> _renewAndReopen({
    required int loadId,
    required int initId,
    required int recoveryGeneration,
  }) async {
    VideoLogger.log(PlayerOp.network, 'Authorization refused, renewing once');
    try {
      final data = await _playbackRecovery.withTimeout(
        widget.service.renewStreamData(
          watchUrl: widget.watchUrl,
          title: widget.title,
          subtitle: widget.subtitle,
          isSeriesHint: _seriesHint(),
          seasonHint: _resumeSeasonNumber(),
          episodeHint: _resumeEpisodeNumber(),
        ),
        PlaybackRecovery.streamRenewalTimeout,
      );
      if (!_isCurrentPlaybackOperation(loadId, initId, recoveryGeneration)) {
        return;
      }

      // Release the in-flight guard before opening the returned URL: if that
      // URL also gets a 403, the handler must advance to a unique fallback.
      _playbackRecovery.finishRenewal(recoveryGeneration);
      final refreshed =
          data != null &&
          _qualityLinks.update(data, generation: _qualityLinks.generation);
      if (refreshed) {
        final renewed = data;
        // Renewal only supplies stream fields. Retain episode/title metadata and
        // atomically replace every signed quality URL for this playback.
        _watchData = (_watchData ?? renewed).copyWith(
          streamUrl: renewed.streamUrl,
          streamReferer: renewed.streamReferer,
          qualities: renewed.qualities,
        );
      }
      final url = refreshed
          ? (_qualityLinks.urlFor(_currentQualityLabel) ??
                _qualityLinks.autoUrl)
          : null;
      if (url == null || url.isEmpty) {
        // An authorization failure invalidates the entire old signed map.
        // Never cycle through its expired sibling URLs after remint fails.
        _failPlayback(
          'تعذّر تجديد روابط البث. حاول إعادة المحاولة.',
          loadId: loadId,
          initId: initId,
          recoveryGeneration: recoveryGeneration,
        );
        return;
      }
      await _initializePlayer(url, loadId);
    } catch (error) {
      VideoLogger.error('Stream renewal failed (${error.runtimeType})');
      _failPlayback(
        'تعذّر تجديد روابط البث. حاول إعادة المحاولة.',
        loadId: loadId,
        initId: initId,
        recoveryGeneration: recoveryGeneration,
      );
    } finally {
      _playbackRecovery.finishRenewal(recoveryGeneration);
    }
  }

  /// Opens the next not-yet-tried stream URL, irrespective of its quality label.
  Future<void> _openNextQuality(
    String? failure, {
    required int loadId,
    required int initId,
    required int recoveryGeneration,
  }) async {
    if (!_isCurrentPlaybackOperation(loadId, initId, recoveryGeneration)) {
      return;
    }
    final next = _playbackRecovery.nextUntriedQuality(
      _watchData?.qualities ?? const <String, String>{},
      recoveryGeneration,
    );
    if (next == null) {
      _failPlayback(
        failure,
        loadId: loadId,
        initId: initId,
        recoveryGeneration: recoveryGeneration,
      );
      return;
    }
    VideoLogger.log(PlayerOp.network, 'Trying unvisited quality "${next.key}"');
    _currentQualityLabel = next.key;
    await _initializePlayer(next.value, loadId);
  }

  bool _isCurrentPlaybackOperation(
    int loadId,
    int initId,
    int recoveryGeneration,
  ) =>
      mounted &&
      loadId == _loadId &&
      initId == _playerInitId &&
      _playbackRecovery.isCurrent(recoveryGeneration);

  void _failPlayback(
    String? message, {
    required int loadId,
    required int initId,
    required int recoveryGeneration,
  }) {
    if (!_isCurrentPlaybackOperation(loadId, initId, recoveryGeneration)) {
      return;
    }
    _stallTimer?.cancel();
    _errorHandled = true;

    // A source player fallback is useful only after the native player was
    // refused. Its old token was already consumed while extracting qualities,
    // so fetch a fresh token from the exact episode page before opening it.
    if (_authorizationFailureSeen && widget.directStreamUrl == null) {
      setState(() {
        _isLoading = true;
        _hasError = false;
        _errorMessage = '';
      });
      unawaited(
        _startFreshSourcePlayerFallback(
          message,
          loadId: loadId,
          initId: initId,
          recoveryGeneration: recoveryGeneration,
        ),
      );
      return;
    }
    _showPlaybackFailure(message);
  }

  Future<void> _startFreshSourcePlayerFallback(
    String? message, {
    required int loadId,
    required int initId,
    required int recoveryGeneration,
  }) async {
    final mirror = MirrorStreamService();
    final data =
        _watchData ??
        WatchPageData(
          title: widget.title ?? '',
          subtitle: widget.subtitle,
          titlePageUrl: widget.watchUrl,
        );
    final minted = await mirror.freshSourcePlayerPageForFallback(
      data: data,
      isSeriesHint: _seriesHint(),
      seriesTitleHint: widget.title,
      subtitleHint: widget.subtitle,
      watchUrlHint: widget.watchUrl,
      seasonHint: _resumeSeasonNumber(),
      episodeHint: _resumeEpisodeNumber(),
    );
    if (!_isCurrentPlaybackOperation(loadId, initId, recoveryGeneration)) {
      return;
    }

    final playerPage = sourcePlayerFallbackForFailure(
      authorizationFailed: _authorizationFailureSeen,
      isDirectStream: widget.directStreamUrl != null,
      playerPage: minted?.playerPage,
      mirrorBaseUrl: mirror.baseUrl,
    );
    if (playerPage != null && minted != null) {
      _disposeController();
      _disposePreviewController();
      setState(() {
        _isLoading = false;
        _hasError = false;
        _useSourcePlayerFallback = true;
        _sourcePlayerFallbackUrl = playerPage;
        _sourcePlayerFallbackReferer = minted.contentPage;
      });
      return;
    }

    _showPlaybackFailure(message);
  }

  void _showPlaybackFailure(String? message) {
    unawaited(_releaseStreamLease());
    setState(() {
      _isLoading = false;
      _hasError = true;
      _errorMessage = _errorText(message);
    });
  }

  Widget _buildSourcePlayerFallback() {
    final value = _sourcePlayerFallbackUrl;
    final uri = value == null ? null : Uri.tryParse(value);
    if (uri == null) return _buildErrorState();

    void reportFallbackLoadError() {
      if (!mounted) return;
      unawaited(_releaseStreamLease());
      setState(() {
        _useSourcePlayerFallback = false;
        _hasError = true;
        _errorMessage =
            'تعذّر تشغيل مشغّل المصدر. أعد المحاولة أو ارجع إلى صفحة المحتوى.';
      });
    }

    return InAppWebView(
      key: ValueKey<String>('source-player-${uri.host}${uri.path}'),
      initialUrlRequest: URLRequest(
        url: WebUri(uri.toString()),
        headers: {'Referer': _sourcePlayerFallbackReferer ?? '${uri.origin}/'},
      ),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        mediaPlaybackRequiresUserGesture: false,
        allowsInlineMediaPlayback: true,
        supportZoom: false,
        useShouldOverrideUrlLoading: true,
      ),
      shouldOverrideUrlLoading: (controller, action) async {
        final target = action.request.url;
        if (target == null) return NavigationActionPolicy.CANCEL;
        return target.scheme == 'https' && target.host == uri.host
            ? NavigationActionPolicy.ALLOW
            : NavigationActionPolicy.CANCEL;
      },
      onReceivedError: (controller, request, error) {
        if (request.isForMainFrame == true) {
          VideoLogger.log(
            PlayerOp.network,
            'Source player main-frame load failed (${error.type})',
          );
          reportFallbackLoadError();
        }
      },
      onReceivedHttpError: (controller, request, response) {
        if (request.isForMainFrame == true &&
            (response.statusCode ?? 0) >= 400) {
          VideoLogger.log(
            PlayerOp.network,
            'Source player main-frame returned HTTP ${response.statusCode}',
          );
          reportFallbackLoadError();
        }
      },
    );
  }

  /// Fails a load that produced no frames.
  ///
  /// A controller can report a successful initialize() and then never deliver a
  /// frame (unsupported codec, blocked segment host, stalled decrypt). Without
  /// this the player sat on its loading screen indefinitely.
  void _startStallWatchdog(int initId, int recoveryGeneration) {
    _stallTimer?.cancel();
    _stallTimer = Timer(const Duration(seconds: 20), () {
      if (initId != _playerInitId ||
          !_playbackRecovery.isCurrent(recoveryGeneration) ||
          !mounted) {
        return;
      }
      final value = _controller?.value;
      if (value == null || value.position > Duration.zero || _hasError) return;
      if (_playbackRecovery.shouldExtendBufferingStall(
        position: value.position,
        isBuffering: value.isBuffering,
        generation: recoveryGeneration,
      )) {
        _startStallWatchdog(initId, recoveryGeneration);
        return;
      }

      final detail = _lastPlayerError ?? 'انتهت مهلة انتظار بيانات الفيديو';
      VideoLogger.error('Playback stalled before the first frame');
      _failPlayback(
        detail,
        loadId: _loadId,
        initId: initId,
        recoveryGeneration: recoveryGeneration,
      );
    });
  }

  Future<void> _initializePlayer(
    String streamUrl,
    int loadIdRef, {
    Map<String, String>? headers,
  }) async {
    if (!mounted || loadIdRef != _loadId) return;
    final recoveryGeneration = _playbackRecovery.generation;
    final resolvedUrl = streamUrl;
    _playbackRecovery.recordAttempt(resolvedUrl, recoveryGeneration);

    // Remember the URL actually being opened, so the master/auto fallback can
    // tell a bypassed specific-quality URL apart from the master itself.
    _currentResolvedStreamUrl = resolvedUrl;

    VideoLogger.log(PlayerOp.init, 'Initializing playback controller');
    final currentInitId = ++_playerInitId;
    _firstFrameLogged = false;
    _resumeApplied = false;
    _completedHandled = false;
    _errorHandled = false;
    // A fresh load may belong to another title, so allow one new metadata lookup.
    _seriesMetadataTried = false;
    _finishedMarked = false;
    _resumeFallback = null;
    VideoPlayerController? controller;

    try {
      // Release the previous controller (if any) before creating the new one.
      _disposeController();

      // The header session must exist before the asset is created: the native
      // player takes its headers at construction time.
      final playbackHeaders = headers ?? await _headersForPlayback();
      if (!_isCurrentPlaybackOperation(
        loadIdRef,
        currentInitId,
        recoveryGeneration,
      )) {
        return;
      }

      if (!_isLocalPlayback) {
        final leaseAllowed = await _acquireStreamLease();
        if (!_isCurrentPlaybackOperation(
          loadIdRef,
          currentInitId,
          recoveryGeneration,
        )) {
          return;
        }
        if (!leaseAllowed) {
          _stopAccessWatchers();
          setState(() {
            _isLoading = false;
            _accessChecking = false;
            _accessKind = StreamingAccessKind.otherDevice;
          });
          return;
        }
      }

      controller = _createController(resolvedUrl, playbackHeaders);
      _controller = controller;
      controller.addListener(_onControllerChanged);

      // The preview player reuses the exact stream the main one opened; it is
      // only constructed when the viewer starts scrubbing.
      _previewUrl = resolvedUrl;
      _previewHeaders = playbackHeaders;
      _disposePreviewController();

      await _playbackRecovery.withTimeout(
        controller.initialize(),
        PlaybackRecovery.playerInitializationTimeout,
      );

      if (!_isCurrentPlaybackOperation(
        loadIdRef,
        currentInitId,
        recoveryGeneration,
      )) {
        _disposeController(controller);
        return;
      }

      // Preserve the automatic retry budget through controller replacements;
      // it resets only for a new user load or observed playback progress.
      // Apply initial state (resume, speed, etc.)
      final changingQuality = _isChangingQuality;
      if (changingQuality) {
        final durationMs = controller.value.duration.inMilliseconds;
        if (durationMs > 0 && _seekPosition > 0 && _seekPosition < 1) {
          await controller.seekTo(
            Duration(milliseconds: (_seekPosition * durationMs).round()),
          );
          if (!_isCurrentPlaybackOperation(
            loadIdRef,
            currentInitId,
            recoveryGeneration,
          )) {
            _disposeController(controller);
            return;
          }
        }
        _isChangingQuality = false;
      }
      if (!changingQuality && !widget.isLocalPage) await _applyResume();
      if (!_isCurrentPlaybackOperation(
            loadIdRef,
            currentInitId,
            recoveryGeneration,
          ) ||
          !identical(controller, _controller)) {
        _disposeController(controller);
        return;
      }
      _resumeApplied = true;

      // Sync speed
      if (_playbackSpeed != 1.0) {
        await _applyPlaybackSpeed(_playbackSpeed);
        if (!_isCurrentPlaybackOperation(
          loadIdRef,
          currentInitId,
          recoveryGeneration,
        )) {
          _disposeController(controller);
          return;
        }
      }

      // Resume detection from the current seek position and reset the retry
      // budget only when a subsequent position update proves playback advanced.
      _playbackRecovery.observePlaybackPosition(
        position: controller.value.position,
        isPlaying: false,
        generation: recoveryGeneration,
      );
      await _playbackRecovery.withTimeout(
        controller.play(),
        PlaybackRecovery.playerInitializationTimeout,
      );
      if (!_isCurrentPlaybackOperation(
        loadIdRef,
        currentInitId,
        recoveryGeneration,
      )) {
        _disposeController(controller);
        return;
      }

      VideoLogger.log(
        PlayerOp.playback,
        '[PLAYER_TIMING] stage=controller_init total=${_loadStopwatch.elapsedMilliseconds}ms',
      );

      if (mounted) {
        setState(() => _isLoading = false);
        _startHideControlsTimer();
        _startStallWatchdog(currentInitId, recoveryGeneration);
      }
    } catch (e, stack) {
      VideoLogger.error(
        'Video initialization failed (${e.runtimeType})',
        null,
        stack,
      );
      if (!_isCurrentPlaybackOperation(
        loadIdRef,
        currentInitId,
        recoveryGeneration,
      )) {
        if (controller != null) _disposeController(controller);
        return;
      }
      if (controller != null) _disposeController(controller);
      _handleOpenFailure(
        e,
        loadId: loadIdRef,
        initId: currentInitId,
        recoveryGeneration: recoveryGeneration,
      );
    }
  }

  // ==============================================================
  // LOCAL CONTINUE WATCHING
  // ==============================================================

  /// Seeks back to the stored position once, on the first frame.
  ///
  /// A position near the end asks first: continue from the saved point, or
  /// replay the episode/movie from zero (which also zeroes the synced time
  /// and re-syncs as playback advances).
  Future<void> _applyResume() async {
    if (_resumeApplied) return;
    if (!await ResumeStore.isEnabled()) return;
    await CloudAccount.instance.waitForPlaybackHydration();

    final title = _resumeTitle();
    if (title == null || title.isEmpty) return;
    final season = _resumeSeasonNumber();
    final episode = _resumeEpisodeNumber();
    final isSeries = _seriesHint() ?? (episode != null);

    final controller = _controller;
    if (controller == null || !mounted) return;

    var entry = await ResumeStore.entryFor(
      title: title,
      season: season,
      episode: episode,
      watchUrl: widget.watchUrl,
      isSeries: isSeries,
      includeRemoval: true,
    );
    if (!mounted || !identical(controller, _controller)) return;
    // Last resort: the same page is already recorded, but the card opened the
    // player with a cleaned title or without markers, so the title key missed.
    if (entry == null) {
      final byUrl = await ResumeStore.entryForWatchUrl(widget.watchUrl);
      if (byUrl != null) {
        entry = byUrl;
        _resumeFallback = byUrl;
      }
    }
    if (!mounted || !identical(controller, _controller)) return;

    // Already marked as watched: ask before the first frame instead of silently
    // restarting from zero.
    final finished = await ResumeStore.finishedEntryFor(
      title: title,
      season: season,
      episode: episode,
      watchUrl: widget.watchUrl,
      isSeries: isSeries,
    );
    if (!mounted || !identical(controller, _controller)) return;
    if (finished != null) {
      await controller.pause();
      if (!mounted) return;
      final restart = await _askFinishedAction(finished);
      if (!mounted || !identical(controller, _controller)) return;
      if (restart == true) {
        VideoLogger.log(
          PlayerOp.playback,
          'Restart chosen for a finished title',
        );
        await ResumeStore.unmarkFinished(finished.key);
        unawaited(CloudAccount.instance.requestPlaybackSync(force: true));
        unawaited(_resetServerProgress());
        await controller.seekTo(Duration.zero);
        return;
      }
      var target = Duration(milliseconds: finished.positionMs);
      final duration = controller.value.duration;
      // Older completion records stored no position; continuing then means the
      // end of the title, not the beginning.
      if (target <= Duration.zero && duration > Duration.zero) {
        target = Duration(
          milliseconds: (duration.inMilliseconds * 0.95).round(),
        );
      }
      if (target > Duration.zero && target < duration) {
        VideoLogger.log(
          PlayerOp.playback,
          'Continue finished title at ${target.inSeconds}s',
        );
        await controller.seekTo(target);
      }
      return;
    }

    final legacyFraction = _watchData?.resumePercentage;
    final duration = controller.value.duration;
    if (entry == null) {
      if (legacyFraction != null &&
          legacyFraction > 0.02 &&
          legacyFraction < 0.95) {
        await controller.seekTo(
          Duration(
            milliseconds: (legacyFraction * duration.inMilliseconds).round(),
          ),
        );
      }
      return;
    }
    final savedAt = Duration(milliseconds: entry.positionMs);
    if (savedAt <= Duration.zero || savedAt >= duration) return;
    if (ResumeStore.isNearEnd(entry)) {
      // Hold the first frame while the viewer decides.
      await controller.pause();
      if (!mounted) return;
      final replay = await _askReplayOrResume(savedAt);
      if (!mounted || !identical(controller, _controller)) return;

      if (replay) {
        VideoLogger.log(
          PlayerOp.playback,
          'Replay chosen: zeroing the synced time',
        );
        await ResumeStore.remove(entry.key);
        unawaited(CloudAccount.instance.requestPlaybackSync(force: true));
        unawaited(_resetServerProgress());
        await controller.seekTo(Duration.zero);
        return;
      }
    }
    VideoLogger.log(PlayerOp.playback, 'Resume at ${savedAt.inSeconds}s');
    await controller.seekTo(savedAt);
  }

  /// Asks what to do with a title that is already marked watched.
  ///
  /// Returns `true` to restart from zero, `false`/`null` to continue from the
  /// stored final position.
  Future<bool?> _askFinishedAction(ResumeEntry finished) {
    final isEpisode = finished.isSeries && finished.episode != null;
    final label = isEpisode
        ? 'الموسم ${finished.season ?? 1} : الحلقة ${finished.episode}'
        : 'الفيلم';
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF1C1C1E),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
        title: Text(
          'تمت مشاهدة $label',
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 17,
            fontWeight: FontWeight.w700,
            fontFamily: 'ThmanyahSans',
          ),
        ),
        content: Text(
          'هل تريد إكماله من حيث توقّفت، أم إعادته من البداية؟',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.7),
            fontSize: 13.5,
            height: 1.5,
            fontFamily: 'ThmanyahSans',
          ),
        ),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(
              'من البداية',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.65),
                fontFamily: 'ThmanyahSans',
              ),
            ),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.black,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text(
              'إكمال',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontFamily: 'ThmanyahSans',
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ==============================================================
  // SEEK PREVIEW (Netflix-style frame under the thumb)
  // ==============================================================

  /// Starts the thumbnail player on the first drag of the progress bar.
  void _startSeekPreview() {
    final url = _previewUrl;
    final headers = _previewHeaders;
    if (url == null || headers == null || CastService().isCasting) return;
    _previewDisposeTimer?.cancel();
    if (_previewController != null) return;
    unawaited(_createPreviewController(url, headers));
  }

  Future<void> _createPreviewController(
    String url,
    Map<String, String> headers,
  ) async {
    if (mounted) setState(() => _previewLoading = true);
    final controller = _createController(url, headers);
    _previewController = controller;
    try {
      await controller.initialize().timeout(const Duration(seconds: 8));
      await controller.setVolume(0);
      // Seek **before** the first decode: playing from zero first left the
      // first frame of the title on screen, which is what the preview showed.
      final durationMs = controller.value.duration.inMilliseconds;
      if (durationMs > 0) {
        await controller.seekTo(
          Duration(
            milliseconds: (_seekPosition.clamp(0.0, 1.0) * durationMs).round(),
          ),
        );
      }
      // A short muted play decodes the frame at that position, then pauses.
      await controller.play();
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await controller.pause();
    } catch (e) {
      VideoLogger.log(PlayerOp.playback, 'Seek preview unavailable: $e');
      if (identical(_previewController, controller)) {
        _previewController = null;
        unawaited(controller.dispose());
      }
      if (mounted) setState(() => _previewLoading = false);
      return;
    }
    if (!mounted || !identical(_previewController, controller)) {
      // Replacement/disposal already released a stale preview controller.
      return;
    }
    setState(() => _previewLoading = false);
    // The thumb may have moved while the controller was initialising.
    unawaited(_previewSeekTo(_seekPosition, force: true));
  }

  /// Seeks the preview to [fraction] and decodes that exact frame.
  ///
  /// Drags emit many targets; the method keeps only the newest one and runs a
  /// short loop so the visible frame belongs to the position under the thumb,
  /// not the first frame of the stream.
  Future<void> _previewSeekTo(double fraction, {bool force = false}) async {
    final controller = _previewController;
    if (controller == null || !controller.value.isInitialized) return;
    final durationMs = controller.value.duration.inMilliseconds;
    if (durationMs <= 0) return;
    _previewTarget = Duration(
      milliseconds: (fraction.clamp(0.0, 1.0) * durationMs).round(),
    );
    if (_previewSeeking) return; // the running loop reads the newest target
    if (!force &&
        DateTime.now().difference(_lastPreviewSeek) <
            const Duration(milliseconds: 200)) {
      return;
    }
    _previewSeeking = true;
    try {
      for (var attempt = 0; attempt < 3; attempt++) {
        final target = _previewTarget;
        if (target == null) break;
        _previewTarget = null;
        _lastPreviewSeek = DateTime.now();
        await controller.seekTo(target);
        // Paused AVPlayer can hold the old texture until a decode happens.
        await controller.play();
        await Future<void>.delayed(const Duration(milliseconds: 120));
        await controller.pause();
      }
    } catch (e) {
      VideoLogger.log(PlayerOp.playback, 'Seek preview seek failed: $e');
    } finally {
      _previewSeeking = false;
    }
  }

  /// Keeps the preview for a moment after the drag, then releases the decoder.
  void _endSeekPreview() {
    _previewDisposeTimer?.cancel();
    _previewDisposeTimer = Timer(const Duration(seconds: 2), () {
      final controller = _previewController;
      _previewController = null;
      unawaited(controller?.dispose());
      if (mounted) setState(() => _previewLoading = false);
    });
  }

  void _disposePreviewController() {
    _previewDisposeTimer?.cancel();
    _previewDisposeTimer = null;
    final controller = _previewController;
    _previewController = null;
    if (controller != null) unawaited(controller.dispose());
    _previewLoading = false;
  }

  /// Tells the server the viewer restarted this title from zero, so a replay
  /// decision is not undone by a stale server-side resume percentage on the
  /// next open.
  Future<void> _resetServerProgress() async {
    final uniqueKey = _watchData?.playbackId ?? '';
    if (uniqueKey.isEmpty) return;
    await WatchProgressManager().sendToServer(
      WatchProgressSnapshot(
        key: uniqueKey,
        playbackId: uniqueKey,
        titleId: _watchData?.watchHistoryTitle ?? '',
        type: _watchData?.watchHistoryType ?? '',
        section: _watchData?.watchHistorySection ?? '',
        season: _watchData?.watchHistorySeason,
        episode: _watchData?.watchHistoryEpisode ?? '',
        position: 0,
        percent: 0,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  // ==============================================================
  // VIDEO UPDATE LISTENER
  // ==============================================================

  void _onVideoUpdate() {
    if (!mounted) return;

    final controller = _controller;
    if (controller == null) return;
    final posSeconds = controller.value.position.inMilliseconds / 1000.0;
    bool needsRebuild = false;

    // First frame logging
    if (!_firstFrameLogged && controller.value.position > Duration.zero) {
      _firstFrameLogged = true;
      VideoLogger.log(PlayerOp.playback, 'First frame rendered');
    }

    // Keep the resume point fresh while watching (internally throttled to
    // ~15 s / 5 %), so a very long movie never loses much progress.
    unawaited(_saveAndSyncProgress());

    // Skip intro visibility
    if (_watchData?.hasSkipIntro == true) {
      final shouldShow =
          posSeconds >= (_watchData!.skipIntroStart ?? 0) &&
          posSeconds <= (_watchData!.skipIntroEnd ?? 0);
      if (shouldShow != _showSkipIntro) {
        _showSkipIntro = shouldShow;
        needsRebuild = true;
        if (shouldShow) {
          _skipIntroAnimController.forward();
        } else {
          _skipIntroAnimController.reverse();
        }
      }
    }

    // Next episode alert: this is the single trigger for the feature. The
    // server's cue is ignored — it could fire minutes before the end (some
    // titles carry cue≈0, which showed "next episode" mid-episode). The alert
    // appears only in the last 3 %, the same signal that marks the title
    // watched. While the timeline is being dragged it stays hidden and is
    // re-evaluated from the real position after the seek lands.
    if (!_isSeeking && _nextEpisodeUrl != null) {
      final duration = controller.value.duration;
      if (duration > Duration.zero) {
        final cue = ResumeStore.nextEpisodeCue(duration);
        // Completion counts too: a stream may end before the advertised
        // duration, so the 3 % tail is never reached even though the episode
        // is over.
        final shouldShow =
            controller.value.isCompleted || controller.value.position >= cue;
        if (shouldShow != _showNextEpisode) {
          _showNextEpisode = shouldShow;
          needsRebuild = true;
          if (shouldShow) {
            _nextEpAnimController.forward();
            if (!_autoplayCancelled) {
              _startAutoplayCountdown();
            }
          } else {
            _nextEpAnimController.reverse();
            _cancelAutoplayTimer();
            _showAutoplay = false;
          }
        }
      }
    }

    if (needsRebuild) setState(() {});
  }

  void _onVideoEnded() {
    if (_watchData?.hasAutoplay == true && !_autoplayCancelled) {
      _playNextEpisode();
    } else {
      unawaited(_releaseStreamLease());
      unawaited(
        _saveAndSyncProgress(forced: true, pushCloud: true, urgent: true),
      );
      _endedNotifier.value = true;
      _setControlsVisible(true);
    }
  }

  // ==============================================================
  // AUTOPLAY COUNTDOWN
  // ==============================================================

  void _startAutoplayCountdown() {
    if (_autoplayTimer != null) return;
    // Six seconds: enough to read «الحلقة التالية» and cancel, short enough not
    // to feel like a stall.
    final configured = _watchData?.autoplayCountdown;
    _autoplayCountdown =
        configured != null && configured >= 3 && configured <= 15
        ? configured
        : 6;
    _autoplayCountdownTotal = _autoplayCountdown;
    setState(() => _showAutoplay = true);

    _autoplayTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() {
        _autoplayCountdown--;
      });
      if (_autoplayCountdown <= 0) {
        timer.cancel();
        _playNextEpisode();
      }
    });
  }

  void _cancelAutoplay() {
    _cancelAutoplayTimer();
    setState(() {
      _autoplayCancelled = true;
      _showAutoplay = false;
    });
  }

  void _cancelAutoplayTimer() {
    _autoplayTimer?.cancel();
    _autoplayTimer = null;
  }

  // ==============================================================
  // WATCH PROGRESS LOGGING
  // ==============================================================

  /// Records the position locally and, on a playback event, uploads it.
  ///
  /// [pushCloud] asks for a cloud write once the local save finished; [urgent]
  /// means playback really ended (leaving the player, backgrounding, the end of
  /// the episode) and the write should not wait for the normal coalescing gap.
  /// A paused tick or an ordinary progress save never touches Firestore, and a
  /// title under five minutes is never queued for upload at all.
  Future<void> _saveAndSyncProgress({
    bool localOnly = false,
    bool forced = false,
    bool pushCloud = false,
    bool urgent = false,
  }) async {
    if (_isDisposed || !_resumeApplied || widget.isLocalPage) return;

    final controller = _controller;
    if (controller == null) return;

    final value = controller.value;
    final duration = value.duration;
    if (duration <= Duration.zero) return;

    // Completion is authoritative over the metadata. Some HLS streams report a
    // duration longer than their last frame (the screenshot case: 49:10 of
    // 50:55), so a position at the real end is under the 95 % rule and the
    // title stayed "unfinished": the resume row was rewritten instead of moved
    // to «تمت مشاهدتها», and the cloud got an unfinished/removal record.
    final position = ResumeStore.savedEndPosition(
      completed: value.isCompleted,
      position: value.position,
      duration: duration,
    );
    final durationSeconds = duration.inMilliseconds / 1000.0;
    final positionSeconds = position.inMilliseconds / 1000.0;
    final percent = ((positionSeconds / durationSeconds) * 100).floor().clamp(
      0,
      100,
    );

    if (!localOnly && !forced) {
      final now = DateTime.now();
      final timeSinceLastSend = now.difference(_lastSentTime).inSeconds;
      final percentChange = (percent - _lastSentPercent).abs();

      if (timeSinceLastSend < 15 && percentChange < 5) return;
      if (positionSeconds == _lastSentPosition) return;
    }

    if (!localOnly) {
      _lastSentPosition = positionSeconds;
      _lastSentPercent = percent;
      _lastSentTime = DateTime.now();
    }

    final playbackId = _watchData?.playbackId;
    final titleId = _watchData?.watchHistoryTitle;
    WatchProgressSnapshot? snapshot;
    if (playbackId != null &&
        playbackId.isNotEmpty &&
        titleId != null &&
        titleId.isNotEmpty) {
      snapshot = WatchProgressSnapshot(
        key: playbackId,
        playbackId: playbackId,
        titleId: titleId,
        type: _watchData?.watchHistoryType ?? '',
        section: _watchData?.watchHistorySection ?? '',
        season: _watchData?.watchHistorySeason,
        episode: _watchData?.watchHistoryEpisode ?? '',
        position: positionSeconds,
        percent: percent,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      );
    }

    // Local continue-watching record is the durable first step. A slow or
    // unavailable watch-history request must not prevent the outgoing episode
    // from being saved before a route replacement.
    if (localOnly && snapshot != null) {
      WatchProgressManager().saveLocally(snapshot);
    }

    // Local continue-watching record: full title + season + episode + time.
    final resumeTitle = _resumeTitle();
    if (resumeTitle != null && resumeTitle.isNotEmpty) {
      final season = _resumeSeasonNumber();
      final episode = _resumeEpisodeNumber();
      final posterUrl = widget.posterUrl ?? _watchData?.posterUrl;

      final isSeries = _seriesHint() ?? (episode != null);
      final finished = ResumeStore.isFinishedPosition(position, duration);
      final shouldMarkFinished = finished && !_finishedMarked;
      _finishedMarked = finished;
      if (shouldMarkFinished) {
        await ResumeStore.markFinished(
          title: resumeTitle,
          season: season,
          episode: episode,
          posterUrl: posterUrl,
          watchUrl: widget.watchUrl,
          isSeries: isSeries,
          position: position,
          duration: duration,
        );
      } else if (!finished) {
        await ResumeStore.save(
          title: resumeTitle,
          season: season,
          episode: episode,
          posterUrl: posterUrl,
          watchUrl: widget.watchUrl,
          isSeries: isSeries,
          position: position,
          duration: duration,
        );
      }
    }

    if (!localOnly && snapshot != null) {
      if (forced) {
        await WatchProgressManager().sendToServer(snapshot);
      } else {
        unawaited(WatchProgressManager().sendToServer(snapshot));
      }
    }

    if (pushCloud) {
      await CloudAccount.instance.requestPlaybackSync(force: urgent);
    }

    if (percent >= 90 && !_smartDownloadTriggered) {
      _triggerSmartDownloads();
    }
  }

  /// Long continuous playback: one cheap cloud checkpoint, no more often than
  /// [PlaybackSyncPolicy.checkpoint]. Nothing is written while the title is
  /// still under the five-minute floor, since the queue is empty then.
  void _playbackCheckpoint() {
    if (_isDisposed || !_resumeApplied) return;
    final controller = _controller;
    if (controller == null || !controller.value.isPlaying) return;
    unawaited(CloudAccount.instance.requestPlaybackCheckpoint());
  }

  /// Title used for the local resume record: the series/movie name where the
  /// app knows it, falling back to the page title.
  String? _resumeTitle() {
    // A record matched by URL owns the identity: saving under the card's
    // cleaned title would create a second entry next to the real one.
    final fallback = _resumeFallback;
    if (fallback != null) return fallback.title;
    final raw =
        widget.fallbackMovie?.title ??
        (widget.title?.trim().isNotEmpty == true
            ? widget.title
            : _watchData?.title);
    if (raw == null || raw.trim().isEmpty) return null;
    // Store the work's name, not the card's marker-laden title: the same
    // episode reached from a weekly card and from the details page must share
    // one record.
    return MirrorStreamService.displayTitle(raw);
  }

  /// Episode number of the local record.
  ///
  /// The walk from the episode list already knows it and passes it as a widget
  /// argument, so that wins. Reading it only from the faselplus page markup
  /// (`data-episode` on the navigator button) left it null whenever the fast
  /// startup path skipped that page, and rows were stored and synced without an
  /// episode.
  int? _resumeEpisodeNumber() {
    final fallback = _resumeFallback;
    if (fallback != null) return fallback.episode;
    if (_seriesHint() == false) return null;
    final fromWidget = widget.episode;
    if (fromWidget != null && fromWidget > 0) return fromWidget;

    final known = _watchData?.watchHistoryEpisode;
    if (known == null) return _resumeMarkers().episode;
    final direct = int.tryParse(known.toString());
    if (direct != null) return direct;
    final m = RegExp(r'\d+').firstMatch(known.toString());
    return m == null ? _resumeMarkers().episode : int.tryParse(m.group(0)!);
  }

  /// Season number of the local record (the page stores it as text).
  ///
  /// Widget argument first, for the same reason as [_resumeEpisodeNumber]: it is
  /// the season actually chosen in the list.
  int? _resumeSeasonNumber() {
    final fallback = _resumeFallback;
    if (fallback != null) return fallback.season;
    if (_seriesHint() == false) return null;
    final fromWidget = widget.season;
    if (fromWidget != null && fromWidget > 0) return fromWidget;

    final known = _watchData?.watchHistorySeason;
    if (known == null) return _resumeMarkers().season;
    final direct = int.tryParse(known.toString());
    if (direct != null) return direct;
    final m = RegExp(r'\d+').firstMatch(known.toString());
    return m == null ? _resumeMarkers().season : int.tryParse(m.group(0)!);
  }

  ({int? season, int? episode})
  _resumeMarkers() => MirrorStreamService.parseEpisodeMarkers(
    // Weekly/recent cards often carry the season/episode only in their title
    // (no `data-episode`), so the title is part of the marker text.
    '${widget.title ?? ''} ${widget.subtitle ?? _watchData?.subtitle ?? ''} '
    '${Uri.tryParse(widget.watchUrl)?.pathSegments.join(' ').replaceAll(RegExp(r'[-–_]'), ' ') ?? ''}',
  );

  // ==============================================================
  // CONTROLS
  // ==============================================================

  void _startHideControlsTimer() {
    _hideControlsTimer?.cancel();
    _hideControlsTimer = Timer(const Duration(seconds: 3), () {
      final controlHasFocus =
          _playerFocusNode.hasFocus &&
          FocusManager.instance.primaryFocus != _playerFocusNode;
      if (mounted &&
          (_controller?.value.isPlaying ?? false) &&
          !_isSeeking &&
          !controlHasFocus) {
        _setControlsVisible(false);
      }
    });
  }

  void _setControlsVisible(bool visible) {
    setState(() => _showControls = visible);
    if (visible) {
      _controlsAnimController.forward();
      _startHideControlsTimer();
    } else {
      _controlsAnimController.reverse();
    }
  }

  void _toggleControls() {
    if (_isLocked) {
      // When locked, show unlock button only
      setState(() => _showControls = !_showControls);
      if (_showControls) {
        _hideControlsTimer?.cancel();
        _hideControlsTimer = Timer(const Duration(seconds: 3), () {
          if (mounted) setState(() => _showControls = false);
        });
      }
      return;
    }
    _setControlsVisible(!_showControls);
  }

  /// Cycles the stream frame: original → cover → stretch → original.
  void _cycleVideoFit() {
    final next = _videoFitMode.next;
    setState(() => _videoFitMode = next);
    _startHideControlsTimer();
    TopNotification.show(
      context,
      message: 'وضع العرض: ${next.label}',
      type: NotificationType.info,
    );
  }

  void _togglePlayPause() {
    if (CastService().isCasting) {
      final isPlaying = _playingNotifier.value;
      if (isPlaying) {
        CastService().pause();
        _playingNotifier.value = false;
      } else {
        CastService().play();
        _playingNotifier.value = true;
      }
      return;
    }

    final controller = _controller;
    if (controller == null) return;
    final isPlaying = controller.value.isPlaying;
    final isEnded = controller.value.isCompleted;

    if (isEnded) {
      // play() restarts from the beginning when the position is at the end.
      controller.play();
      _startHideControlsTimer();
    } else if (isPlaying) {
      unawaited(_saveAndSyncProgress(forced: true, pushCloud: true));
      controller.pause();
      _setControlsVisible(true);
      _hideControlsTimer?.cancel();
    } else {
      controller.play();
      _startHideControlsTimer();
    }
  }

  void _seekRelative(int seconds) {
    if (CastService().isCasting) {
      final current = _positionNotifier.value;
      var target = current + Duration(seconds: seconds);
      if (target < Duration.zero) target = Duration.zero;
      final duration = _durationNotifier.value;
      if (target > duration) target = duration;
      _positionNotifier.value = target;
      CastService().seek(target);
      return;
    }

    final controller = _controller;
    if (controller == null) return;
    final current = controller.value.position;
    final duration = controller.value.duration;
    var target = current + Duration(seconds: seconds);
    if (target < Duration.zero) target = Duration.zero;
    // With no duration yet (rare live-style playlist) the plugin clamps any
    // positive target down to zero, which would jump to the start. Only clamp
    // against a duration that actually exists.
    if (duration > Duration.zero && target > duration) target = duration;
    controller.seekTo(target);
  }

  /// Hides the «الحلقة التالية» prompt the moment the viewer grabs the
  /// timeline. The old position could still be past the cue while the thumb is
  /// somewhere else; after the seek lands [_onVideoUpdate] re-evaluates from the
  /// real position.
  void _onSeekInteractionStarted() {
    if (!_showNextEpisode && !_showAutoplay) return;
    _nextEpAnimController.reverse();
    _cancelAutoplayTimer();
    if (!mounted) return;
    setState(() {
      _showNextEpisode = false;
      _showAutoplay = false;
    });
  }

  void _onDoubleTapLeft() {
    _seekRelative(-10);
    setState(() => _showBackwardSeek = true);
    _seekAnimTimer?.cancel();
    _seekAnimTimer = Timer(const Duration(milliseconds: 800), () {
      if (mounted) setState(() => _showBackwardSeek = false);
    });
  }

  void _onDoubleTapRight() {
    _seekRelative(10);
    setState(() => _showForwardSeek = true);
    _seekAnimTimer?.cancel();
    _seekAnimTimer = Timer(const Duration(milliseconds: 800), () {
      if (mounted) setState(() => _showForwardSeek = false);
    });
  }

  void _skipIntro() {
    if (_watchData?.skipIntroEnd != null) {
      _controller?.seekTo(
        Duration(milliseconds: (_watchData!.skipIntroEnd! * 1000).toInt()),
      );
      setState(() => _showSkipIntro = false);
    }
  }

  Episode? get _nextFromSeason {
    final episodes = widget.seasonEpisodes;
    if (episodes.isEmpty) return null;
    final isShooflive = ShoofliveService.isShoofliveUrl(
      Uri.tryParse(widget.watchUrl) ?? Uri(),
    );
    final current =
        _resumeEpisodeNumber() ??
        (isShooflive
            ? ShoofliveService.episodeNumberFrom(widget.watchUrl)
            : null);
    if (isShooflive) {
      return current == null
          ? null
          : ShoofliveService.nextEpisodeAfter(episodes, current);
    }
    if (current != null) {
      return episodes
          .where(
            (episode) =>
                (MirrorStreamService.parseEpisodeMarkers(
                      '${episode.title} ${episode.watchUrl}',
                    ).episode ??
                    ShoofliveService.episodeNumberFrom(episode.title) ??
                    int.tryParse(episode.title.trim())) ==
                current + 1,
          )
          .firstOrNull;
    }
    final index = episodes.indexWhere(
      (episode) => episode.watchUrl == widget.watchUrl,
    );
    return index >= 0 && index + 1 < episodes.length
        ? episodes[index + 1]
        : null;
  }

  String? get _nextEpisodeUrl => _watchData?.hasNextEpisode == true
      ? _watchData!.nextEpisodeUrl
      : _nextFromSeason?.watchUrl;

  void _playNextEpisode() async {
    final url = _nextEpisodeUrl;
    if (url == null || _isTransitioningToNext) return;
    _cancelAutoplayTimer();
    setState(() => _isTransitioningToNext = true);
    try {
      await _controller?.pause();
      await _releaseStreamLease();
      // Wait for the outgoing episode's local progress/completion and queued
      // cloud sync before replacing its route. Otherwise dispose can race these
      // writes and the last episode may be missing from both history surfaces.
      await _saveAndSyncProgress(forced: true, pushCloud: true, urgent: true);
    } catch (error) {
      VideoLogger.error('Could not flush progress before next episode', error);
    }
    if (!mounted) return;
    final next = [
      ...widget.seasonEpisodes,
      ...?_watchData?.episodes,
    ].where((e) => e.watchUrl == url).firstOrNull;
    final markers = MirrorStreamService.parseEpisodeMarkers(
      '${next?.title ?? ''} ${Uri.tryParse(url)?.pathSegments.join(' ').replaceAll(RegExp(r'[-–_]'), ' ') ?? ''}',
    );
    final current = _resumeEpisodeNumber();
    final nextNumber =
        markers.episode ?? (current == null ? null : current + 1);
    Navigator.pushReplacement(
      context,
      PageRouteBuilder(
        pageBuilder: (context, anim, secondaryAnim) {
          final nextTitle = next?.title ?? 'الحلقة التالية';
          final nextPoster = widget.posterUrl ?? _watchData?.posterUrl;
          final nextSeason = markers.season ?? _resumeSeasonNumber();
          final nextUri = Uri.tryParse(url);
          if (nextUri != null && ShoofliveService.isShoofliveUrl(nextUri)) {
            return ShooflivePlayerPage(
              service: widget.service,
              episodeUrl: url,
              title: _resumeTitle() ?? widget.title ?? '',
              episodeTitle: nextTitle,
              posterUrl: nextPoster,
              season: nextSeason,
              episode: nextNumber,
              seasonEpisodes: widget.seasonEpisodes,
              shoofliveService: widget.service.shooflive,
            );
          }
          return VideoPlayerPage(
            service: widget.service,
            watchUrl: url,
            title: _resumeTitle(),
            subtitle: nextTitle,
            posterUrl: nextPoster,
            dataType: widget.dataType ?? 'series',
            season: nextSeason,
            episode: nextNumber,
            seasonEpisodes: widget.seasonEpisodes,
            isAutoNext: true,
          );
        },
        transitionsBuilder: (context, anim, secondaryAnim, child) {
          return FadeTransition(opacity: anim, child: child);
        },
        transitionDuration: const Duration(milliseconds: 500),
      ),
    );
  }

  void _toggleVolume() {
    setState(() {
      _currentVolume = _currentVolume > 0 ? 0 : 1.0;
      _controller?.setVolume(_currentVolume); // 0.0–1.0
    });
  }

  String _formatDuration(Duration d) {
    final hours = d.inHours;
    final minutes = d.inMinutes.remainder(60);
    final seconds = d.inSeconds.remainder(60);
    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    }
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  // ---------------------------------------------------------------
  // SAFE BACK NAVIGATION
  // Awaiting stop() before pop() prevents the Windows D3D crash:
  // Video widget (and its D3D Texture) must NOT be destroyed while
  // the mpv GPU thread is still writing frames to that texture.
  // ---------------------------------------------------------------
  bool _isExiting = false;

  Future<void> _safeExitPlayer() async {
    if (_isExiting) return; // Guard against double-tap
    _isExiting = true;

    // Stop local and Cast playback before releasing the exclusive server lease.
    try {
      await _controller?.pause();
    } catch (_) {}
    if (CastService().isCasting) CastService().disconnect();
    await _releaseStreamLease();

    // No GPU-thread flush is needed with AVPlayer (that was a libmpv/D3D
    // teardown concern); it is safe to pop right away.
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    // Save the final position BEFORE setting _isDisposed: _saveAndSyncProgress
    // bails out on that flag, so saving after it silently lost the last
    // minutes of progress on exit.
    if (!_isTransitioningToNext) {
      unawaited(
        _saveAndSyncProgress(forced: true, pushCloud: true, urgent: true),
      );
    }
    _isDisposed = true; // Prevent callbacks from firing from here on
    unawaited(_releaseStreamLease());
    widget.directStreamServerUpdates?.removeListener(
      _onShoofliveServersChanged,
    );
    _stopAccessWatchers();
    CastService().removeListener(_onCastServiceChanged);
    if (CastService().isCasting) {
      CastService().disconnect();
    }

    WakelockPlus.disable();
    _localSaveTimer?.cancel();
    _checkpointTimer?.cancel();
    _stallTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _hideControlsTimer?.cancel();
    _autoplayTimer?.cancel();

    // Release the active controller (deferred so teardown never races the
    // VideoPlayer widget).
    _disposeController();
    _disposePreviewController();

    _playerFocusNode.dispose();
    _controlsAnimController.dispose();
    _skipIntroAnimController.dispose();
    _nextEpAnimController.dispose();
    _positionNotifier.dispose();
    _durationNotifier.dispose();
    _bufferingNotifier.dispose();
    _playingNotifier.dispose();
    _endedNotifier.dispose();

    // Restore orientation only if we are truly closing the player
    if (!_isTransitioningToNext) {
      SystemChrome.setPreferredOrientations(
        _restoreAllOrientations
            ? [
                DeviceOrientation.portraitUp,
                DeviceOrientation.portraitDown,
                DeviceOrientation.landscapeLeft,
                DeviceOrientation.landscapeRight,
              ]
            : [DeviceOrientation.portraitUp],
      );
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }

    super.dispose();
  }

  /// Whether this playback is a series episode.
  ///
  /// dataType is the primary signal, but a card parsed without the site's
  /// data-type attribute used to arrive as null/movie. The URL is authoritative
  /// in that case: an episode_id or season_id only ever appears on an episode,
  /// and treating it as a film made the mirror search the wrong catalogue and
  /// return no stream at all.
  bool? _seriesHint() {
    final uri = Uri.tryParse(widget.watchUrl);
    final hasEpisodeParam =
        (uri?.queryParameters.containsKey('episode_id') ?? false) ||
        (uri?.queryParameters.containsKey('season_id') ?? false);
    if (hasEpisodeParam) return true;
    if (uri?.pathSegments.contains('episodes') == true) return true;
    return switch (widget.dataType ?? _watchData?.watchHistoryType) {
      'series' || 'tv' || 'anime' || 'shows' => true,
      'movie' || 'movies' => false,
      _ => null,
    };
  }

  void _onCastServiceChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _triggerSmartDownloads() {
    if (_smartDownloadTriggered) return;
    final nextEpUrl = _watchData?.nextEpisodeUrl;
    if (nextEpUrl == null || nextEpUrl.isEmpty) return;

    _smartDownloadTriggered = true;
    DownloadManager().triggerSmartDownloads(
      currentEpisodeUrl: widget.watchUrl,
      nextEpisodeUrl: nextEpUrl,
      seriesTitle: _watchData?.title ?? widget.title ?? 'مسلسل',
    );
  }

  void _startCastFlow(CastDevice device) async {
    final streamUrl = _currentResolvedStreamUrl ?? _watchData?.streamUrl;
    if (streamUrl == null || streamUrl.isEmpty) {
      TopNotification.show(
        context,
        message: 'عذراً، لم يتم العثور على رابط فيديو صالح للبث اللاسلكي',
        type: NotificationType.error,
      );
      return;
    }

    _controller?.pause();

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) =>
          const Center(child: AppLoader(size: AppLoader.medium)),
    );

    final success = await CastService().connectAndCast(device, streamUrl);

    if (mounted) {
      Navigator.pop(context); // Close loading dialog
    }

    if (!mounted) return;

    if (success) {
      _playingNotifier.value = true;
      final localPos = _controller?.value.position ?? Duration.zero;
      if (localPos > Duration.zero) {
        CastService().seek(localPos);
      }

      TopNotification.show(
        context,
        message: 'تم الاتصال وبدء البث على ${device.name}',
        type: NotificationType.success,
      );
      setState(() {});
    } else {
      TopNotification.show(
        context,
        message: 'فشل الاتصال بالشاشة الذكية',
        type: NotificationType.error,
      );
      _controller?.play();
    }
  }

  // ==============================================================
  // BUILD
  // ==============================================================

  /// Replace only the guest player: cancellation returns to browsing, while
  /// authentication screens own their successful Home navigation.
  void _openGuestAuth({required bool signUp}) {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) =>
            signUp ? const SignUpPage() : LoginPage(service: widget.service),
      ),
    );
  }

  void _openGuestActivation() {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => const SubscriptionActivationPage(),
      ),
    );
  }

  Widget _buildGuestAuthPrompt() => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        leading: IconButton(
          icon: const Icon(CupertinoIcons.chevron_back),
          tooltip: 'رجوع',
          onPressed: _safeExitPlayer,
        ),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(
                  CupertinoIcons.play_circle,
                  size: 64,
                  color: AppColors.primary,
                ),
                const SizedBox(height: 20),
                Text(
                  _needsActivation
                      ? 'فعّل حسابك لبدء المشاهدة'
                      : 'سجّل الدخول لبدء المشاهدة',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 21,
                    fontWeight: FontWeight.w700,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  _needsActivation
                      ? 'أدخل رمز اشتراك صالحًا لتفعيل الحساب. '
                            'يمكنك تصفح المحتوى ومشاهدة التنزيلات الآن.'
                      : 'يتطلب تشغيل الفيديو عبر الإنترنت حسابًا. يمكنك تصفح المحتوى '
                            'ومشاهدة الملفات المنزّلة دون تسجيل الدخول. بعد الدخول، اختر الفيديو مجددًا.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 14,
                    height: 1.6,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
                const SizedBox(height: 24),
                ElevatedButton(
                  onPressed: _needsActivation
                      ? _openGuestActivation
                      : () => _openGuestAuth(signUp: false),
                  child: Text(
                    _needsActivation ? 'تفعيل الاشتراك' : 'تسجيل الدخول',
                  ),
                ),
                if (!_needsActivation)
                  TextButton(
                    onPressed: () => _openGuestAuth(signUp: true),
                    child: const Text('إنشاء حساب'),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (_needsSignIn || _needsActivation) return _buildGuestAuthPrompt();
    // A refused stream keeps the page open: the viewer sees why, can renew, or
    // leaves without losing anything (browsing and downloads stay available).
    if (_accessKind != null) {
      return StreamingBlockedView(
        kind: _accessKind!,
        onRetry: _retryAccess,
        onBack: _safeExitPlayer,
      );
    }
    if (_accessChecking) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: CircularProgressIndicator(color: AppColors.primary),
        ),
      );
    }
    final safePadding = MediaQuery.of(context).padding;
    final screenHeight = MediaQuery.of(context).size.height;
    final hPad = safePadding.left > 0 ? safePadding.left : 16.0;
    // In landscape, buttons above the bottom bar – scale based on screen height
    final btnBottom = (screenHeight * 0.22).clamp(110.0, 140.0);

    return PopScope(
      // canPop: false — we manage navigation manually via _safeExitPlayer()
      // to guarantee the GPU thread has flushed before Video widget disposal.
      canPop: false,
      onPopInvokedWithResult: (bool didPop, dynamic result) {
        if (!didPop) _safeExitPlayer();
      },
      child: Focus(
        focusNode: _playerFocusNode,
        autofocus: true,
        descendantsAreFocusable: true,
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent) {
            final key = event.logicalKey;

            if (key == LogicalKeyboardKey.mediaPlayPause) {
              _togglePlayPause();
              return KeyEventResult.handled;
            }

            if (!_showControls) {
              if (key == LogicalKeyboardKey.select ||
                  key == LogicalKeyboardKey.enter ||
                  key == LogicalKeyboardKey.numpadEnter ||
                  key == LogicalKeyboardKey.arrowUp ||
                  key == LogicalKeyboardKey.arrowDown) {
                _setControlsVisible(true);
                return KeyEventResult.handled;
              } else if (key == LogicalKeyboardKey.arrowLeft ||
                  key == LogicalKeyboardKey.mediaRewind) {
                _onDoubleTapLeft();
                return KeyEventResult.handled;
              } else if (key == LogicalKeyboardKey.arrowRight ||
                  key == LogicalKeyboardKey.mediaFastForward) {
                _onDoubleTapRight();
                return KeyEventResult.handled;
              }
            }
          }
          return KeyEventResult.ignored;
        },
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            children: [
              // === Video Layer ===
              if (!_isLoading &&
                  !_hasError &&
                  !_useSourcePlayerFallback &&
                  _controller != null)
                if (CastService().isCasting)
                  // The cast screen is UI, not the stream: it must keep filling
                  // the surface instead of inheriting the video frame ratio.
                  Center(child: _buildCastingScreen())
                else
                  // The raw stream can report its real ratio after the first
                  // frame. Rebuilding only on layout left films with a 2.39:1
                  // frame stretched into the page's 16:9 guess (which read as
                  // «full screen»); episodes happened to be 16:9 and looked
                  // right. Listening to the controller keeps the original frame
                  // exact for every content type.
                  AnimatedBuilder(
                    animation: _controller!,
                    builder: (context, _) => VideoFitFrame(
                      mode: _videoFitMode,
                      aspectRatio: _controller!.value.aspectRatio,
                      child: VideoPlayer(_controller!),
                    ),
                  ),

              // === Provider-player fallback after native HLS authorization failure ===
              if (_useSourcePlayerFallback)
                Positioned.fill(child: _buildSourcePlayerFallback()),

              // === Gesture Zones ===
              if (!_isLoading && !_hasError && !_useSourcePlayerFallback)
                ..._buildGestureZones(),

              // === Double Tap Seek Indicators ===
              if (_showBackwardSeek)
                Positioned(
                  left: hPad + 44,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: _buildSeekBubble(
                      CupertinoIcons.gobackward_10,
                      '-10',
                    ),
                  ),
                ),
              if (_showForwardSeek)
                Positioned(
                  right: hPad + 44,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: _buildSeekBubble(CupertinoIcons.goforward_10, '+10'),
                  ),
                ),

              // === Controls Overlay ===
              if (!_isLoading &&
                  !_hasError &&
                  !_useSourcePlayerFallback &&
                  !_isLocked)
                FadeTransition(
                  opacity: _controlsOpacity,
                  child: ExcludeFocus(
                    excluding: !_showControls,
                    child: IgnorePointer(
                      ignoring: !_showControls,
                      child: GestureDetector(
                        onTap: _toggleControls,
                        behavior: HitTestBehavior.translucent,
                        child: Container(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.black.withValues(alpha: 0.7),
                                Colors.transparent,
                                Colors.transparent,
                                Colors.black.withValues(alpha: 0.85),
                              ],
                              stops: const [0, 0.2, 0.65, 1],
                            ),
                          ),
                          child: Stack(
                            children: [
                              _buildTopBar(),
                              _buildCenterPlayPause(),
                              _buildBottomBar(),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),

              // === Panel loading (episodes/settings preparing their data) ===
              if (_panelLoading)
                Positioned.fill(
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: 0.32),
                    child: const Center(
                      child: AppLoader(size: AppLoader.medium),
                    ),
                  ),
                ),

              // === Lock button (when locked) ===
              if (_isLocked && _showControls)
                Positioned(
                  top: safePadding.top + 16,
                  left: hPad,
                  right: hPad,
                  child: Center(
                    child: GestureDetector(
                      onTap: () => setState(() => _isLocked = false),
                      child: _buildGlassPill(
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              CupertinoIcons.lock_fill,
                              color: Colors.white,
                              size: 16,
                            ),
                            SizedBox(width: 6),
                            Text(
                              'اضغط لفتح القفل',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

              // === Skip Intro Button ===
              if (_showSkipIntro)
                Positioned(
                  bottom: btnBottom,
                  left: hPad + 8,
                  child: _buildAnimatedSlide(
                    controller: _skipIntroAnimController,
                    fromLeft: true,
                    child: _buildSkipIntroButton(),
                  ),
                ),

              // === Next Episode Button ===
              if (_showNextEpisode && !_showAutoplay)
                Positioned(
                  bottom: btnBottom + 14,
                  right: hPad + 8,
                  child: _buildAnimatedSlide(
                    controller: _nextEpAnimController,
                    fromLeft: false,
                    child: Semantics(
                      liveRegion: true,
                      button: true,
                      child: _buildNextEpisodeButton(),
                    ),
                  ),
                ),

              // === Autoplay Countdown ===
              if (_showAutoplay) _buildAutoplayCountdown(),

              // === Top-Level Indicators (Loading/Error) ===
              // Show poster image during loading instead of blank black screen
              if (_isLoading &&
                  (widget.posterUrl != null || _watchData?.posterUrl != null))
                Positioned.fill(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      AppCachedImage(
                        imageUrl: widget.posterUrl ?? _watchData!.posterUrl!,
                        fit: BoxFit.cover,
                        placeholder:
                            const SizedBox.shrink(), // No loader overlap
                      ),
                      Container(color: Colors.black.withValues(alpha: 0.55)),
                    ],
                  ),
                ),
              if (_isLoading) _buildLoadingState(),
              if (_hasError) _buildErrorState(),

              // === Buffering Spinner (Always Top) ===
              if (!_isLoading && !_hasError && !_useSourcePlayerFallback)
                IgnorePointer(
                  child: ValueListenableBuilder<bool>(
                    valueListenable: _playingNotifier,
                    builder: (_, isPlaying, child) {
                      return ValueListenableBuilder<bool>(
                        valueListenable: _bufferingNotifier,
                        builder: (_, isBuffering, child) {
                          final showSpinner = isPlaying && isBuffering;
                          if (!showSpinner) {
                            return const SizedBox.shrink();
                          }
                          return child!;
                        },
                        child: child,
                      );
                    },
                    child: Center(child: AppLoader(size: AppLoader.large)),
                  ),
                ),

              // === Quality Switch Overlay ===
              if (_isChangingQuality)
                Positioned.fill(
                  child: QualityChangeHUD(
                    qualityLabel: _qualityBadgeLabel,
                    failed: _qualityBadgeFailed,
                    done: _qualityBadgeDone,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ==============================================================
// PREMIUM QUALITY CHANGE ANIMATED HUD
// ==============================================================

// ==============================================================
// QUALITY SWITCH BADGE
// ==============================================================

/// Compact badge shown while the stream is swapped.
///
/// Follows the app's design system: dark surface, large radius, single
/// `primary` accent, one short entrance. No full-screen dim, so playback stays
/// visible underneath.
class QualityChangeHUD extends StatelessWidget {
  const QualityChangeHUD({
    super.key,
    required this.qualityLabel,
    this.failed = false,
    this.done = false,
  });

  final String qualityLabel;
  final bool failed;

  /// True once the new stream is live: the same badge turns into a short
  /// confirmation instead of keeping the "switching" wording after it finished.
  final bool done;

  @override
  Widget build(BuildContext context) {
    final accent = failed ? Colors.redAccent : AppColors.primary;

    return IgnorePointer(
      child: Center(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          builder: (context, t, child) => Opacity(
            opacity: t,
            child: Transform.scale(scale: 0.94 + 0.06 * t, child: child),
          ),
          child: Container(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
            decoration: BoxDecoration(
              color: AppColors.surfaceElevated.withValues(alpha: 0.92),
              borderRadius: BorderRadius.circular(AppRadius.lg),
              border: Border.all(color: accent.withValues(alpha: 0.45)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      failed
                          ? CupertinoIcons.exclamationmark_triangle
                          : done
                          ? CupertinoIcons.checkmark_circle_fill
                          : CupertinoIcons.arrow_2_circlepath,
                      size: 15,
                      color: accent,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      failed
                          ? 'تعذر تغيير الجودة'
                          : done
                          ? 'تم التبديل إلى $qualityLabel'
                          : 'جارٍ التبديل إلى $qualityLabel',
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                if (!failed && !done) ...[
                  const SizedBox(height: 8),
                  SizedBox(
                    width: 132,
                    height: 2,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(
                        minHeight: 2,
                        backgroundColor: Colors.white24,
                        valueColor: AlwaysStoppedAnimation<Color>(accent),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 6),
                Text(
                  failed
                      ? 'حاول مرة أخرى'
                      : done
                      ? 'وقت المشاهدة محفوظ'
                      : 'لحظات…',
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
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
