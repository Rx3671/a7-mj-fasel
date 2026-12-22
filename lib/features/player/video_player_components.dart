part of 'video_player_page.dart';

// ignore_for_file: invalid_use_of_protected_member

extension _VideoPlayerComponents on _VideoPlayerPageState {
  // ==============================================================
  // LOADING STATE
  // ==============================================================

  Widget _buildLoadingState() {
    final episodeLabel = _episodeLine() ?? _fallbackEpisodeLabel();

    final title = MirrorStreamService.displayTitle(
      widget.title ?? _watchData?.title ?? '',
    );
    final poster = widget.posterUrl ?? _watchData?.posterUrl;

    return Stack(
      fit: StackFit.expand,
      children: [
        // A quiet still from the title instead of an animated background: the
        // poster does the work, the type carries the screen. It fills its frame
        // (no zoom/crop) and the scrim stays light enough to read the artwork.
        const ColoredBox(color: Color(0xFF0B0B0C)),
        if (poster != null && poster.isNotEmpty)
          Opacity(
            opacity: 0.35,
            child: AppCachedImage(imageUrl: poster, fit: BoxFit.fill),
          ),
        const ColoredBox(color: Color(0x66000000)),
        Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (title.isNotEmpty)
                    _PulsingTitle(
                      text: title,
                      // A loading screen is mostly empty, so the name carries it.
                      fontSize: MediaQuery.sizeOf(context).width < 600
                          ? 24
                          : 30,
                    ),
                  if (title.isNotEmpty) const SizedBox(height: 6),
                  Text(
                    episodeLabel,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.55),
                      fontSize: 13,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                  const SizedBox(height: 24),
                  const AppLoader(size: AppLoader.small, centered: false),
                ],
              ),
            ),
          ),
        ),
        // Back control while the stream is still resolving.
        Positioned(
          top: MediaQuery.of(context).padding.top + 16,
          right: MediaQuery.of(context).padding.left > 0
              ? MediaQuery.of(context).padding.left
              : 16,
          child: AppBackButton(
            onPressed: () {
              _controller?.pause();
              Navigator.pop(context);
            },
          ),
        ),
      ],
    );
  }

  // ==============================================================
  // ERROR STATE
  // ==============================================================

  /// Hop trail from the last mirror resolution, shown small under the message so
  /// a device-only failure reports itself ("http:no-token webview:unsupported").
  String get _failureDetail => MirrorStreamService().lastFailureReason;
  Widget _buildErrorState() {
    return Center(
      child: _buildGlassCard(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              CupertinoIcons.exclamationmark_triangle_fill,
              color: Color(0xFFFF6B6B),
              size: 44,
            ),
            const SizedBox(height: 14),
            Text(
              _errorMessage,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                height: 1.4,
              ),
            ),
            if (_failureDetail.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                _failureDetail,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.45),
                  fontSize: 11,
                  fontFamily: 'ThmanyahSans',
                ),
              ),
            ],
            const SizedBox(height: 20),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildActionButton(
                  onTap: () => Navigator.pop(context),
                  icon: CupertinoIcons.back,
                  label: 'رجوع',
                ),
                const SizedBox(width: 10),
                _buildActionButton(
                  onTap: () {
                    widget.service.invalidateWatchPageCache(widget.watchUrl);
                    _loadVideo();
                  },
                  icon: CupertinoIcons.refresh,
                  label: 'إعادة المحاولة',
                  isPrimary: true,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ==============================================================
  // GESTURE ZONES
  // ==============================================================

  List<Widget> _buildGestureZones() {
    final w = MediaQuery.of(context).size.width;
    return [
      Positioned(
        left: 0,
        top: 0,
        bottom: 0,
        width: w * 0.35,
        child: GestureDetector(
          onTap: _toggleControls,
          onDoubleTap: _onDoubleTapLeft,
          behavior: HitTestBehavior.opaque,
        ),
      ),
      Positioned(
        left: w * 0.35,
        top: 0,
        bottom: 0,
        width: w * 0.30,
        child: GestureDetector(
          onTap: _toggleControls,
          behavior: HitTestBehavior.opaque,
        ),
      ),
      Positioned(
        right: 0,
        top: 0,
        bottom: 0,
        width: w * 0.35,
        child: GestureDetector(
          onTap: _toggleControls,
          onDoubleTap: _onDoubleTapRight,
          behavior: HitTestBehavior.opaque,
        ),
      ),
    ];
  }

  // ==============================================================
  // TOP BAR
  // ==============================================================

  // ==============================================================
  // WATCHLIST ("قائمتي")
  // ==============================================================

  /// Stable identity used by the local watchlist.
  ///
  /// The title's own page is preferred over the episode URL so a series stays
  /// one entry: saving the episode link here would create a second row for the
  /// same show next to the one the details page saved.
  String get _watchlistKey {
    final movieUrl = widget.fallbackMovie?.contentUrl;
    if (movieUrl != null && movieUrl.isNotEmpty) return movieUrl;
    final titleUrl = _watchData?.titlePageUrl;
    if (titleUrl != null && titleUrl.isNotEmpty) return titleUrl;
    return widget.watchUrl;
  }

  /// Title shown in the list row.
  String get _watchlistTitle =>
      widget.fallbackMovie?.title ?? widget.title ?? _watchData?.title ?? '';

  Future<void> _refreshWatchlistState() async {
    final saved = await WatchlistStore.contains(_watchlistKey);
    if (mounted && saved != _inWatchlist) {
      setState(() => _inWatchlist = saved);
    }
  }

  Future<void> _toggleWatchlist() async {
    if (_watchlistBusy) return;
    _watchlistBusy = true;
    try {
      final saved = await WatchlistStore.toggle(
        contentUrl: _watchlistKey,
        title: _watchlistTitle,
        imageUrl: widget.posterUrl ?? _watchData?.posterUrl,
        type: _isSeriesContent ? 'tv' : 'movies',
        section: _isSeriesContent ? 'series' : 'movies',
      );
      if (!mounted) return;
      setState(() => _inWatchlist = saved);
      TopNotification.show(
        context,
        title: 'قائمتي',
        message: saved ? 'تمت الإضافة إلى قائمتي' : 'تم الحذف من قائمتي',
        type: saved ? NotificationType.success : NotificationType.info,
      );
    } finally {
      _watchlistBusy = false;
    }
  }

  /// True for series and anime, false for films.  ///
  /// `dataType` is not supplied by every entry point (slider, continue-watching,
  /// local list), so when it is missing the answer comes from the data itself:
  /// only episodic content carries seasons or episodes.
  bool get _isSeriesContent {
    final type = widget.dataType;
    if (type == 'series' || type == 'anime') return true;
    if (type == 'movie') return false;
    return (_watchData?.seasons.isNotEmpty ?? false) ||
        (_watchData?.episodes.isNotEmpty ?? false);
  }

  /// `الموسم X • الحلقة Y`, or null when neither number is known.
  ///
  /// Numbers win over the free-text subtitle, including after auto-next: the
  /// new episode must show its number instead of the wording that opened it.
  String? _episodeLine() => episodeDisplayLine(
    season: widget.season,
    episode: widget.episode,
    isAutoNext: widget.isAutoNext,
    subtitle: widget.subtitle,
  );

  /// Label for the loading card when no number is known at all.
  String _fallbackEpisodeLabel() {
    final sub = widget.subtitle?.trim() ?? '';
    if (sub.isEmpty) {
      return (widget.dataType == 'series' || widget.dataType == 'anime')
          ? 'الحلقة'
          : 'الفيلم';
    }
    final stripped = sub.replaceAll('الحلقة', '').trim();
    final ep = RegExp(r'^\d+$').hasMatch(stripped) ? 'الحلقة $stripped' : sub;
    return widget.season != null ? 'الموسم ${widget.season} • $ep' : ep;
  }

  /// Resolves a season id from a season number, by label first then by
  /// position (the list is ordered and season 1 is index 0).
  String? _seasonIdFor(int? number) {
    final seasons = _watchData?.seasons ?? const <Season>[];
    if (number == null || seasons.isEmpty) return null;

    for (var i = 0; i < seasons.length; i++) {
      if (MirrorStreamService.seasonNumberForLabel(seasons[i].name, i) ==
          number) {
        return seasons[i].id;
      }
    }
    if (number >= 1 && number <= seasons.length) {
      return seasons[number - 1].id;
    }
    return null;
  }

  Widget _buildTopBar() {
    final displayTitle = MirrorStreamService.displayTitle(
      widget.title ?? _watchData?.title ?? '',
    );
    // `الموسم X • الحلقة Y` from the numbers the caller passed. The subtitle is
    // only used when no episode number is known, because it usually holds just
    // the episode label without the season.
    final episodeLine = _episodeLine();
    final displaySubtitle =
        episodeLine ?? widget.subtitle ?? _watchData?.subtitle;
    final safePadding = MediaQuery.of(context).padding;
    final hPad = (safePadding.left > 0 ? safePadding.left : 16.0) + 4;

    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SlideTransition(
        position: Tween<Offset>(begin: const Offset(0, -0.4), end: Offset.zero)
            .animate(
              CurvedAnimation(
                parent: _controlsAnimController,
                curve: Curves.easeOutCubic,
              ),
            ),
        child: Padding(
          padding: EdgeInsets.only(
            top: safePadding.top + 6,
            left: hPad,
            right: hPad,
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              // Center title (Background layer in row)
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (displayTitle.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 100,
                      ), // Avoid icons
                      child: Text(
                        displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  if (displaySubtitle != null && displaySubtitle.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 100),
                      child: Text(
                        displaySubtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.6),
                          fontSize: 12,
                        ),
                      ),
                    ),
                ],
              ),
              // Actions Row
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AppBackButton(onPressed: _safeExitPlayer),
                      _buildIconBtn(
                        CupertinoIcons.settings,
                        _showQualitySelector,
                        label: 'إعدادات الفيديو',
                      ),
                      _buildIconBtn(CupertinoIcons.lock_open, () {
                        setState(() {
                          _isLocked = true;
                          _showControls = false;
                        });
                      }, label: 'قفل عناصر التحكم'),
                      // Stream frame mode beside the lock: original stays the
                      // default, this only cycles cover/stretch on request.
                      _buildIconBtn(
                        _videoFitMode.icon,
                        _cycleVideoFit,
                        label: 'ملء الشاشة: ${_videoFitMode.label}',
                      ),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_nextEpisodeUrl != null)
                        _buildIconBtn(
                          CupertinoIcons.forward_end_fill,
                          _playNextEpisode,
                          label: 'الحلقة التالية',
                        ),
                      _buildIconBtn(
                        CupertinoIcons.cloud_download,
                        _showDownloadOptions,
                        label: 'تنزيل الفيديو',
                      ),
                      if (!widget.isLocalPage)
                        _buildIconBtn(
                          _inWatchlist
                              ? CupertinoIcons.heart_fill
                              : CupertinoIcons.heart,
                          _toggleWatchlist,
                          label: _inWatchlist
                              ? 'حذف من قائمتي'
                              : 'إضافة إلى قائمتي',
                        ),
                      // Episodes belong to series and anime only. A film has no
                      // seasons, so the button opened an empty sheet that just
                      // said there was nothing to show.
                      if (_isSeriesContent)
                        _buildIconBtn(
                          CupertinoIcons.list_bullet,
                          _showEpisodesList,
                          label: 'قائمة الحلقات',
                        ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ==============================================================
  // CENTER PLAY/PAUSE
  // ==============================================================

  Widget _buildCenterPlayPause() {
    final screenHeight = MediaQuery.of(context).size.height;
    final isCompact = screenHeight < 500;
    final mainBtnSize = isCompact ? 50.0 : 62.0;
    final mainIconSize = isCompact ? 24.0 : 30.0;
    final seekBtnSize = isCompact ? 36.0 : 42.0;
    final seekIconSize = isCompact ? 18.0 : 22.0;
    final gap = isCompact ? 28.0 : 36.0;

    return Positioned.fill(
      child: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildControlCircle(
              onTap: () => _seekRelative(-10),
              icon: CupertinoIcons.gobackward_10,
              size: seekBtnSize,
              iconSize: seekIconSize,
            ),
            SizedBox(width: gap),
            _PlayerFocusAction(
              onPressed: _togglePlayPause,
              canRequestFocus: _showControls,
              onFocusChanged: _onPlayerControlFocusChanged,
              label: 'تشغيل أو إيقاف مؤقت',
              child: Container(
                width: mainBtnSize,
                height: mainBtnSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: 0.12),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.25),
                    width: 1.5,
                  ),
                ),
                child: ClipOval(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                    child: Center(
                      child: ValueListenableBuilder<bool>(
                        valueListenable: _endedNotifier,
                        builder: (_, isEnded, _) {
                          return ValueListenableBuilder<bool>(
                            valueListenable: _playingNotifier,
                            builder: (_, isPlaying, _) {
                              IconData iconData;
                              if (isEnded) {
                                iconData =
                                    CupertinoIcons.arrow_counterclockwise;
                              } else if (isPlaying) {
                                iconData = CupertinoIcons.pause_fill;
                              } else {
                                iconData = CupertinoIcons.play_fill;
                              }

                              return AnimatedSwitcher(
                                duration: const Duration(milliseconds: 200),
                                child: Icon(
                                  iconData,
                                  key: ValueKey(iconData),
                                  color: Colors.white,
                                  size: mainIconSize,
                                ),
                              );
                            },
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
            SizedBox(width: gap),
            _buildControlCircle(
              onTap: () => _seekRelative(10),
              icon: CupertinoIcons.goforward_10,
              size: seekBtnSize,
              iconSize: seekIconSize,
            ),
          ],
        ),
      ),
    );
  }

  // ==============================================================
  // BOTTOM BAR
  // ==============================================================

  Widget _buildBottomBar() {
    final safePadding = MediaQuery.of(context).padding;
    final hPad = (safePadding.left > 0 ? safePadding.left : 16.0) + 4;
    final vPad = safePadding.bottom > 0 ? safePadding.bottom : 10.0;

    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: SlideTransition(
        position: Tween<Offset>(begin: const Offset(0, 0.4), end: Offset.zero)
            .animate(
              CurvedAnimation(
                parent: _controlsAnimController,
                curve: Curves.easeOutCubic,
              ),
            ),
        child: Padding(
          padding: EdgeInsets.only(
            left: hPad,
            right: hPad,
            bottom: vPad,
            top: 10,
          ),
          child: AnimatedBuilder(
            animation: Listenable.merge([_positionNotifier, _durationNotifier]),
            builder: (context, child) {
              final position = _positionNotifier.value;
              final duration = _durationNotifier.value;
              final progress = duration.inMilliseconds > 0
                  ? position.inMilliseconds / duration.inMilliseconds
                  : 0.0;

              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      // RTL: the total runtime is the starting side (right) and
                      // the elapsed time closes the row on the left.
                      Text(
                        duration > Duration.zero
                            ? _formatDuration(duration)
                            : '--:--',
                        textDirection: TextDirection.ltr,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.5),
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(child: _buildProgressBar(progress, duration)),
                      const SizedBox(width: 12),
                      Text(
                        _formatDuration(
                          _isSeeking
                              ? Duration(
                                  milliseconds:
                                      (_seekPosition * duration.inMilliseconds)
                                          .toInt(),
                                )
                              : position,
                        ),
                        textDirection: TextDirection.ltr,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.9),
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const Spacer(),
                      _buildIconBtn(
                        _currentVolume > 0
                            ? CupertinoIcons.speaker_2_fill
                            : CupertinoIcons.speaker_slash_fill,
                        _toggleVolume,
                        label: _currentVolume > 0 ? 'كتم الصوت' : 'تشغيل الصوت',
                      ),
                      const SizedBox(width: 14),
                      _buildIconBtn(
                        CastService().isCasting
                            ? Icons.cast_connected
                            : Icons.cast,
                        _showCastDeviceSelector,
                        label: 'البث على التلفاز أو AirPlay',
                      ),
                      if (_playbackSpeed != 1.0)
                        _PlayerFocusAction(
                          onPressed: _showSpeedSelector,
                          canRequestFocus: _showControls,
                          onFocusChanged: _onPlayerControlFocusChanged,
                          label: 'سرعة التشغيل ${_playbackSpeed}x',
                          child: Container(
                            margin: const EdgeInsets.only(left: 4),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(
                                0xFFFFFFFF,
                              ).withValues(alpha: 0.3),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              '${_playbackSpeed}x',
                              style: const TextStyle(
                                color: Color(0xFFFFFFFF),
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildProgressBar(double progress, Duration duration) {
    final currentFraction = (_isSeeking ? _seekPosition : progress).clamp(
      0.0,
      1.0,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final barWidth = constraints.maxWidth;

        return _PlayerSeekFocus(
          canRequestFocus: _showControls && duration > Duration.zero,
          onFocusChanged: _onPlayerControlFocusChanged,
          onBackward: () => _seekRelative(-10),
          onForward: () => _seekRelative(10),
          child: GestureDetector(
            onHorizontalDragStart: duration <= Duration.zero || barWidth <= 0
                ? null
                : (details) {
                    _isSeeking = true;
                    _onSeekInteractionStarted();
                    final fraction = (details.localPosition.dx / barWidth)
                        .clamp(0.0, 1.0);
                    setState(() => _seekPosition = fraction);
                    _hideControlsTimer?.cancel();
                    _startSeekPreview();
                  },
            onHorizontalDragUpdate: duration <= Duration.zero || barWidth <= 0
                ? null
                : (details) {
                    final dx = details.localPosition.dx;
                    final fraction = (dx / barWidth).clamp(0.0, 1.0);
                    setState(() => _seekPosition = fraction);
                    unawaited(_previewSeekTo(fraction));
                  },
            onHorizontalDragEnd: duration <= Duration.zero || barWidth <= 0
                ? null
                : (_) {
                    if (duration.inMilliseconds > 0) {
                      final targetDuration = Duration(
                        milliseconds: (_seekPosition * duration.inMilliseconds)
                            .toInt(),
                      );
                      if (CastService().isCasting) {
                        CastService().seek(targetDuration);
                        _positionNotifier.value = targetDuration;
                      } else {
                        _controller?.seekTo(targetDuration);
                      }
                    }
                    _isSeeking = false;
                    // The last position under the thumb still needs its frame; drag
                    // updates are throttled and would otherwise leave an earlier one.
                    unawaited(_previewSeekTo(_seekPosition, force: true));
                    _endSeekPreview();
                    _startHideControlsTimer();
                  },
            onTapDown: duration <= Duration.zero || barWidth <= 0
                ? null
                : (details) {
                    _onSeekInteractionStarted();
                    if (duration.inMilliseconds > 0) {
                      final percent = (details.localPosition.dx / barWidth)
                          .clamp(0.0, 1.0);
                      final targetDuration = Duration(
                        milliseconds: (percent * duration.inMilliseconds)
                            .toInt(),
                      );
                      if (CastService().isCasting) {
                        CastService().seek(targetDuration);
                        _positionNotifier.value = targetDuration;
                      } else {
                        _controller?.seekTo(targetDuration);
                      }
                    }
                  },
            child: Container(
              height: 28,
              color: Colors.transparent, // to catch taps
              child: Stack(
                alignment: Alignment.centerLeft,
                clipBehavior: Clip.none,
                children: [
                  // 1. Background Track
                  Container(
                    height: _isSeeking ? 5 : 4,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(100),
                    ),
                  ),
                  // 2. Buffered Track
                  FractionallySizedBox(
                    widthFactor: _getBufferedProgress(),
                    child: Container(
                      height: _isSeeking ? 5 : 4,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(100),
                      ),
                    ),
                  ),
                  // 3. Played Track — the one place the accent is allowed.
                  FractionallySizedBox(
                    widthFactor: currentFraction,
                    child: Container(
                      height: _isSeeking ? 5 : 4,
                      decoration: BoxDecoration(
                        color: AppColors.primary,
                        borderRadius: BorderRadius.circular(100),
                      ),
                    ),
                  ),
                  // 4. Thumb Knob
                  Positioned(
                    left: (currentFraction * barWidth) - (_isSeeking ? 8 : 6),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      width: _isSeeking ? 16 : 12,
                      height: _isSeeking ? 16 : 12,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color(0xFFFFFFFF),
                      ),
                    ),
                  ),
                  // 5. Frame preview above the thumb while scrubbing.
                  if (_isSeeking && _previewUrl != null)
                    Positioned(
                      left: ((currentFraction * barWidth) - 85).clamp(
                        -8.0,
                        barWidth - 162,
                      ),
                      bottom: 30,
                      child: _buildSeekPreview(duration),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// Small landscape frame + time, shown above the progress bar while dragging.
  Widget _buildSeekPreview(Duration duration) {
    final controller = _previewController;
    final ready = controller != null && controller.value.isInitialized;
    final targetMs = (_seekPosition * duration.inMilliseconds).round();
    return Container(
      width: 158,
      height: 90,
      decoration: BoxDecoration(
        color: const Color(0xFF101013),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.45),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(9),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (ready)
              ClipRect(
                child: FittedBox(
                  fit: BoxFit.cover,
                  child: SizedBox(
                    width: controller.value.size.width,
                    height: controller.value.size.height,
                    child: VideoPlayer(controller),
                  ),
                ),
              )
            else if ((widget.posterUrl ?? _watchData?.posterUrl ?? '')
                .isNotEmpty)
              AppCachedImage(
                imageUrl: widget.posterUrl ?? _watchData!.posterUrl!,
                fit: BoxFit.cover,
              )
            else
              const ColoredBox(color: Color(0xFF15151A)),
            if (_previewLoading || !ready)
              const Center(child: AppLoader(size: AppLoader.small)),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 3),
                color: Colors.black.withValues(alpha: 0.55),
                child: Text(
                  _formatDuration(Duration(milliseconds: targetMs)),
                  textAlign: TextAlign.center,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  double _getBufferedProgress() {
    final controller = _controller;
    if (controller == null) return 0;
    final duration = controller.value.duration.inMilliseconds;
    if (duration <= 0) return 0;
    final buffered = controller.value.buffered.isEmpty
        ? 0
        : controller.value.buffered
              .map((range) => range.end.inMilliseconds)
              .reduce(math.max);
    return (buffered / duration).clamp(0.0, 1.0);
  }

  // ==============================================================
  // SPEED SELECTOR
  // ==============================================================

  void _showSpeedSelector() => unawaited(_showQualitySelector(speedOnly: true));

  Widget _playerPanel(
    BuildContext panelContext, {
    required String title,
    required IconData icon,
    required Widget child,
  }) {
    final media = MediaQuery.of(panelContext);
    final height =
        media.size.height *
        (media.orientation == Orientation.landscape ? 0.9 : 0.78);
    return Material(
      color: AppColors.surface,
      shape: const RoundedRectangleBorder(
        side: BorderSide(color: AppColors.border),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: height),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(18, 8, 8, 4),
                child: Row(
                  children: [
                    Icon(icon, color: AppColors.primary, size: 19),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'إغلاق',
                      icon: const Icon(CupertinoIcons.xmark, size: 18),
                      onPressed: () => Navigator.pop(panelContext),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: AppColors.border),
              Flexible(child: child),
            ],
          ),
        ),
      ),
    );
  }

  Widget _playerChoice(
    String label, {
    required bool selected,
    required VoidCallback onTap,
  }) => ChoiceChip(
    label: Text(label),
    selected: selected,
    onSelected: (_) => onTap(),
    selectedColor: AppColors.primary,
    backgroundColor: AppColors.surfaceElevated,
    checkmarkColor: AppColors.background,
    side: BorderSide(color: selected ? AppColors.primary : AppColors.border),
    labelStyle: TextStyle(
      color: selected ? AppColors.background : AppColors.textPrimary,
      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
    ),
  );

  /// Numeric title id for `/api/episodes` (`title_id`).
  ///
  /// Both faselplus URLs carry it: `/title/144584` and the watch page
  /// `/watch/144584?season_id=…&episode_id=…`. The display title must never be
  /// used here — the API only accepts the number.
  String _episodeTitleId() {
    for (final candidate in [_watchData?.titlePageUrl, widget.watchUrl]) {
      if (candidate == null || candidate.isEmpty) continue;
      final id = HtmlParser.extractIdFromUrl(candidate);
      if (id != null && RegExp(r'^\d+$').hasMatch(id)) return id;
    }
    return '';
  }

  /// Loads the season/episode catalogue from faselplus and merges it into the
  /// player state.
  ///
  /// The watch page only carries the stream; the catalogue is on the title page
  /// (`/title/<id>`). The title page URL comes from the scraped watch page when
  /// available, otherwise from a faselplus search on the player's title.
  Future<void> _loadSeriesMetadataFromFaselPlus() async {
    final data = _watchData;
    if (data == null) return;
    final loadId = _loadId;

    try {
      var titleUrl = data.titlePageUrl;
      if (titleUrl == null || titleUrl.isEmpty) {
        final query = widget.title?.trim();
        if (query == null || query.isEmpty) return;
        final results = await widget.service.search(query, type: 'series');
        for (final movie in results) {
          if (movie.contentUrl.contains('/title/')) {
            titleUrl = movie.contentUrl;
            break;
          }
        }
      }
      if (titleUrl == null || titleUrl.isEmpty) return;

      final details = await widget.service.fetchDetails(titleUrl);
      if (details == null || !mounted) return;

      var episodes = details.episodes;
      final seasons = details.seasons;
      if (seasons.isNotEmpty && (episodes.isEmpty || widget.season != null)) {
        final titleId = HtmlParser.extractIdFromUrl(titleUrl) ?? titleUrl;
        episodes = await widget.service.fetchSeasonEpisodes(
          titleId,
          seasons
              .asMap()
              .entries
              .firstWhere(
                (entry) =>
                    MirrorStreamService.seasonNumberForLabel(
                      entry.value.name,
                      entry.key,
                    ) ==
                    widget.season,
                orElse: () => seasons.asMap().entries.first,
              )
              .value
              .id,
        );
      }
      if (!mounted || loadId != _loadId) return;
      if (seasons.isEmpty && episodes.isEmpty) return;

      setState(() {
        final current = _watchData ?? data;
        _watchData = current.copyWith(
          seasons: seasons.isEmpty ? current.seasons : seasons,
          // Keep the episode list the player already has: it belongs to the
          // season that is playing. The title page's list is usually season 1,
          // and swapping it in would show season 1's episodes under the season
          // the user is watching. Missing seasons are fetched on selection.
          episodes: current.episodes.isNotEmpty ? current.episodes : episodes,
          titlePageUrl: titleUrl,
        );
      });
      VideoLogger.log(
        PlayerOp.ui,
        'Recovered ${episodes.length} episodes / ${seasons.length} seasons '
        'from faselplus metadata',
      );
    } catch (error) {
      VideoLogger.error('Episode metadata recovery failed', error);
    }
  }

  Future<void> _showEpisodesList() async {
    VideoLogger.log(PlayerOp.ui, 'Opening Episodes List Menu');
    if (widget.directStreamUrl != null) {
      TopNotification.show(
        context,
        message: 'اختر الحلقة من صفحة المسلسل',
        type: NotificationType.warning,
      );
      return;
    }
    // Opening the sheet twice stacks two copies of it; ignore re-entrant taps.
    if (_episodesSheetOpen || _playerSettingsOpen) return;
    _episodesSheetOpen = true;
    try {
      // The first open may fetch seasons/episodes from the title page; without
      // this the button looked dead for a second or more.
      if (mounted) setState(() => _panelLoading = true);

      if ((_watchData?.isPartial ?? false) &&
          ((_watchData?.episodes.isEmpty ?? true) &&
              (_watchData?.seasons.isEmpty ?? true))) {
        await _ensureFullWatchData();
        if (!mounted) return;
      }

      // Playback only needs the stream; the season/episode list lives on the
      // faselplus title page. Recover it so the player never claims "no episodes"
      // just because the watch page was rendered without it.
      //
      // Also recover when only one season is known: a series opened from a hero
      // slider carries the season of the playing episode alone, so a multi-season
      // show offered a single season in this menu. A genuinely one-season show
      // costs one extra request, once, because the attempt is remembered.
      final needsEpisodes = _watchData?.episodes.isEmpty ?? true;
      final needsSeasons =
          (_watchData?.seasons.isEmpty ?? true) ||
          (_watchData?.seasons.length ?? 0) <= 1;
      if ((needsEpisodes || needsSeasons) && !_seriesMetadataTried) {
        _seriesMetadataTried = true;
        await _loadSeriesMetadataFromFaselPlus();
        if (!mounted) return;
      }

      List<Episode> currentEpisodes = _watchData?.episodes ?? [];
      final List<Season> seasons = _watchData?.seasons ?? [];

      // `/api/episodes` needs the numeric title id; `watchHistoryTitle` is a
      // display title and used to be sent instead, which made every season change
      // come back empty ("لا توجد حلقات").
      final titleId = _episodeTitleId();

      if (currentEpisodes.isEmpty && seasons.isEmpty) {
        TopNotification.show(
          context,
          message: 'لا توجد حلقات متاحة',
          type: NotificationType.warning,
        );
        return;
      }

      // Which season the sheet opens on. The number handed to the player is the
      // authority: matching it by label or by position keeps the current episode
      // highlighted instead of jumping to season 1.
      String? selectedSeasonId =
          _seasonIdFor(widget.season) ??
          _watchData?.watchHistorySeason ??
          (seasons.isNotEmpty ? seasons.first.id : null);
      int? selectedSeasonNumber = widget.season;
      final selectedIndex = seasons.indexWhere((s) => s.id == selectedSeasonId);
      if (selectedIndex >= 0) {
        selectedSeasonNumber = MirrorStreamService.seasonNumberForLabel(
          seasons[selectedIndex].name,
          selectedIndex,
        );
      }
      final loadedSeasons = <String, List<Episode>>{
        if (selectedSeasonId != null && currentEpisodes.isNotEmpty)
          selectedSeasonId: currentEpisodes,
      };
      bool isLoading =
          currentEpisodes.isEmpty &&
          selectedSeasonId != null &&
          titleId.isNotEmpty;
      bool initialRequest = isLoading;
      bool loadFailed = false;
      int requestId = 0;

      setState(() => _panelLoading = false);
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.transparent,
        constraints: const BoxConstraints(maxWidth: 760),
        builder: (sheetContext) => StatefulBuilder(
          builder: (panelContext, updatePanel) {
            Future<void> loadSeason(String id) async {
              final request = ++requestId;
              final cached = loadedSeasons[id];
              if (cached != null) {
                updatePanel(() {
                  currentEpisodes = cached;
                  isLoading = false;
                  loadFailed = false;
                });
                return;
              }
              try {
                final episodes = await widget.service.fetchSeasonEpisodes(
                  titleId,
                  id,
                );
                if (!panelContext.mounted || request != requestId) return;
                if (episodes.isNotEmpty) loadedSeasons[id] = episodes;
                updatePanel(() {
                  currentEpisodes = episodes;
                  isLoading = false;
                });
              } catch (_) {
                if (!panelContext.mounted || request != requestId) return;
                updatePanel(() {
                  isLoading = false;
                  loadFailed = true;
                });
              }
            }

            if (initialRequest) {
              initialRequest = false;
              final firstSeason = selectedSeasonId!;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (panelContext.mounted && requestId == 0) {
                  unawaited(loadSeason(firstSeason));
                }
              });
            }

            return _playerPanel(
              sheetContext,
              title: 'الحلقات',
              icon: CupertinoIcons.list_bullet,
              child: Column(
                children: [
                  if (seasons.isNotEmpty)
                    SizedBox(
                      height: 56,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        itemCount: seasons.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (_, index) {
                          final season = seasons[index];
                          return Center(
                            child: _playerChoice(
                              season.name,
                              selected: season.id == selectedSeasonId,
                              onTap: () {
                                if (season.id == selectedSeasonId ||
                                    titleId.isEmpty) {
                                  return;
                                }
                                updatePanel(() {
                                  selectedSeasonId = season.id;
                                  selectedSeasonNumber =
                                      MirrorStreamService.seasonNumberForLabel(
                                        season.name,
                                        index,
                                      );
                                  currentEpisodes = const [];
                                  isLoading = true;
                                  loadFailed = false;
                                });
                                unawaited(loadSeason(season.id));
                              },
                            ),
                          );
                        },
                      ),
                    ),
                  Expanded(
                    child: isLoading
                        ? const Center(child: AppLoader(size: AppLoader.small))
                        : currentEpisodes.isEmpty
                        ? Center(
                            child: loadFailed && selectedSeasonId != null
                                ? TextButton(
                                    onPressed: () {
                                      updatePanel(() {
                                        isLoading = true;
                                        loadFailed = false;
                                      });
                                      unawaited(loadSeason(selectedSeasonId!));
                                    },
                                    child: const Text(
                                      'إعادة محاولة تحميل الحلقات',
                                    ),
                                  )
                                : const Text('لا توجد حلقات لهذا الموسم'),
                          )
                        : LayoutBuilder(
                            builder: (context, constraints) {
                              Widget episodeAt(BuildContext _, int index) {
                                final episode = currentEpisodes[index];
                                final playing = Uri.tryParse(widget.watchUrl);
                                final candidate = Uri.tryParse(
                                  episode.watchUrl,
                                );
                                final playingId =
                                    playing?.queryParameters['episode_id'];
                                final isCurrent =
                                    episode.watchUrl == widget.watchUrl ||
                                    (playingId != null &&
                                        candidate
                                                ?.queryParameters['episode_id'] ==
                                            playingId &&
                                        (selectedSeasonNumber == null ||
                                            widget.season == null ||
                                            selectedSeasonNumber ==
                                                widget.season));
                                return _buildEpisodeTile(
                                  episode,
                                  index,
                                  isCurrent,
                                  sheetContext,
                                  updatePanel,
                                  selectedSeasonNumber,
                                );
                              }

                              const padding = EdgeInsets.fromLTRB(
                                16,
                                8,
                                16,
                                16,
                              );
                              return constraints.maxWidth >= 620
                                  ? GridView.builder(
                                      padding: padding,
                                      gridDelegate:
                                          const SliverGridDelegateWithFixedCrossAxisCount(
                                            crossAxisCount: 2,
                                            mainAxisExtent: 90,
                                            mainAxisSpacing: 8,
                                            crossAxisSpacing: 8,
                                          ),
                                      itemCount: currentEpisodes.length,
                                      itemBuilder: episodeAt,
                                    )
                                  : ListView.separated(
                                      padding: padding,
                                      itemCount: currentEpisodes.length,
                                      separatorBuilder: (_, _) =>
                                          const SizedBox(height: 8),
                                      itemBuilder: episodeAt,
                                    );
                            },
                          ),
                  ),
                ],
              ),
            );
          },
        ),
      );
    } catch (error) {
      VideoLogger.error('Could not open episodes panel', error);
      if (mounted) {
        TopNotification.show(
          context,
          message: 'تعذّر تحميل الحلقات',
          type: NotificationType.warning,
        );
      }
    } finally {
      _episodesSheetOpen = false;
      if (mounted && _panelLoading) setState(() => _panelLoading = false);
    }
  }

  Widget _buildEpisodeTile(
    Episode episode,
    int index,
    bool isCurrent,
    BuildContext sheetContext,
    StateSetter updatePanel,
    int? selectedSeasonNumber,
  ) {
    final markers = MirrorStreamService.parseEpisodeMarkers(episode.title);
    final number = markers.episode ?? index + 1;
    final image = episode.imageUrl;
    final status = isCurrent ? 'تُعرض الآن' : 'الحلقة $number';
    return Material(
      color: isCurrent
          ? AppColors.primary.withValues(alpha: 0.10)
          : AppColors.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        side: BorderSide(
          color: isCurrent ? AppColors.primary : AppColors.border,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          Navigator.pop(sheetContext);
          if (!isCurrent) _playSelectedEpisode(episode, selectedSeasonNumber);
        },
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(8, 8, 4, 8),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.sm),
                child: SizedBox(
                  width: 78,
                  height: 52,
                  child: image == null || image.isEmpty
                      ? ColoredBox(
                          color: AppColors.background,
                          child: Icon(
                            isCurrent
                                ? CupertinoIcons.play_fill
                                : CupertinoIcons.film,
                            size: 19,
                            color: isCurrent
                                ? AppColors.primary
                                : AppColors.textSecondary,
                          ),
                        )
                      : AppCachedImage(imageUrl: image, fit: BoxFit.cover),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      episode.title,
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        status,
                        if (episode.duration != null) episode.duration!,
                      ].join(' · '),
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                      style: TextStyle(
                        color: isCurrent
                            ? AppColors.primary
                            : AppColors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              if (_loadingEpisodeDownloads.contains(episode.watchUrl))
                const SizedBox(
                  width: 44,
                  child: Center(child: AppLoader(size: AppLoader.tiny)),
                )
              else
                IconButton(
                  tooltip: 'تحميل الحلقة',
                  onPressed: () => _startEpisodeDownloadFlow(
                    episode,
                    sheetContext,
                    updatePanel,
                  ),
                  icon: const Icon(CupertinoIcons.cloud_download, size: 20),
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _playSelectedEpisode(Episode ep, int? selectedSeasonNumber) {
    if (ep.watchUrl.isEmpty) return;
    VideoLogger.log(PlayerOp.playback, 'Switching to episode: ${ep.title}');
    setState(() => _isTransitioningToNext = true);

    Navigator.pushReplacement(
      context,
      PageRouteBuilder(
        pageBuilder: (context, anim, secondaryAnim) => VideoPlayerPage(
          service: widget.service,
          watchUrl: ep.watchUrl,
          title: widget.title, // Series Title
          subtitle: ep.title, // Episode Title
          posterUrl: widget.posterUrl,
          dataType: widget.dataType ?? 'series',
          // Keep the identity: without these the next episode lost its season
          // and the mirror resolved episode 1 again.
          season: selectedSeasonNumber,
          episode:
              MirrorStreamService.parseEpisodeMarkers(ep.title).episode ??
              MirrorStreamService.parseEpisodeMarkers(
                Uri.decodeFull(ep.watchUrl).replaceAll(RegExp(r'[-–_]'), ' '),
              ).episode,
        ),
        transitionsBuilder: (context, anim, secondaryAnim, child) {
          return FadeTransition(opacity: anim, child: child);
        },
        transitionDuration: const Duration(milliseconds: 500),
      ),
    );
  }

  // ==============================================================
  // QUALITY SELECTOR
  // ==============================================================

  Future<void> _showQualitySelector({bool speedOnly = false}) async {
    if (_playerSettingsOpen || _episodesSheetOpen) return;
    _playerSettingsOpen = true;
    final showQuality = !speedOnly && !widget.isLocalPage;
    StateSetter? refreshPanel;
    void onServersChanged() => refreshPanel?.call(() {});

    try {
      // Startup already resolved this item's signed links. Fetch full details
      // at most once only when it did not include selectable renditions; never
      // re-resolve the mirror every time the settings panel is opened.
      if (showQuality &&
          widget.directStreamUrl == null &&
          !_qualityLinks.hasSpecificQualities &&
          !_qualityLookupAttempted) {
        _qualityLookupAttempted = true;
        setState(() => _panelLoading = true);
        try {
          await _ensureFullWatchData();
        } catch (error) {
          VideoLogger.error('Could not load playback quality options', error);
        } finally {
          if (mounted) setState(() => _panelLoading = false);
        }
      }
      if (!mounted) return;
      const speeds = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];
      var applyingSpeed = false;
      widget.directStreamServerUpdates?.addListener(onServersChanged);

      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.transparent,
        constraints: const BoxConstraints(maxWidth: 680),
        builder: (sheetContext) => StatefulBuilder(
          builder: (panelContext, updatePanel) {
            refreshPanel = panelContext.mounted ? updatePanel : null;
            final shoofServer = _activeShoofliveServer;
            final qualities = widget.directStreamUrl != null
                ? <String, String>{
                    'تلقائي': shoofServer?.url ?? widget.directStreamUrl!,
                    for (final entry
                        in shoofServer?.qualities.entries ??
                            const <MapEntry<String, String>>[])
                      if (entry.key.toLowerCase() != 'auto' &&
                          entry.key != 'تلقائي')
                        entry.key: entry.value,
                  }
                : _qualityLinks.options;
            final active = widget.directStreamUrl != null
                ? _activeShoofliveQuality
                : _currentQualityLabel.toLowerCase() == 'auto'
                ? 'تلقائي'
                : _currentQualityLabel;
            Widget group(String label, List<Widget> choices) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 4, children: choices),
              ],
            );

            final serverOptions = group('السيرفر', [
              for (final server in _shoofliveServers)
                _playerChoice(
                  server.name,
                  selected: identical(server, _activeShoofliveServer),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    if (!identical(server, _activeShoofliveServer)) {
                      _changeShoofliveSource(server);
                    }
                  },
                ),
            ]);
            final qualityOptions = group('جودة الفيديو', [
              if (qualities.isEmpty)
                const Text('لا توجد خيارات جودة متاحة')
              else
                for (final entry in qualities.entries)
                  _playerChoice(
                    entry.key,
                    selected: active == entry.key,
                    onTap: () {
                      Navigator.pop(sheetContext);
                      if (active != entry.key) {
                        if (widget.directStreamUrl != null) {
                          _changeShoofliveSource(
                            shoofServer,
                            quality: entry.key,
                          );
                        } else {
                          _changeQuality(entry.key);
                        }
                      }
                    },
                  ),
            ]);
            final speedOptions = group('سرعة التشغيل', [
              for (final speed in speeds)
                _playerChoice(
                  speed == 1 ? '1×' : '$speed×',
                  selected: speed == _playbackSpeed,
                  onTap: () async {
                    if (applyingSpeed || _playbackSpeed == speed) return;
                    applyingSpeed = true;
                    final applied = await _applyPlaybackSpeed(speed);
                    applyingSpeed = false;
                    if (!mounted) return;
                    if (applied) {
                      setState(() => _playbackSpeed = speed);
                      if (panelContext.mounted) updatePanel(() {});
                    } else if (panelContext.mounted) {
                      TopNotification.show(
                        panelContext,
                        message: 'تعذّر تطبيق سرعة التشغيل',
                        type: NotificationType.warning,
                      );
                    }
                  },
                ),
            ]);
            return _playerPanel(
              sheetContext,
              title: showQuality ? 'إعدادات التشغيل' : 'سرعة التشغيل',
              icon: CupertinoIcons.slider_horizontal_3,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 20),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    if (!showQuality) return speedOptions;
                    if (constraints.maxWidth >= 510) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: _shoofliveServers.isNotEmpty
                                ? serverOptions
                                : qualityOptions,
                          ),
                          const SizedBox(width: 24),
                          Expanded(
                            child: _shoofliveServers.isNotEmpty
                                ? Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      qualityOptions,
                                      const SizedBox(height: 16),
                                      speedOptions,
                                    ],
                                  )
                                : speedOptions,
                          ),
                        ],
                      );
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_shoofliveServers.isNotEmpty) ...[
                          serverOptions,
                          const SizedBox(height: 16),
                          const Divider(height: 1, color: AppColors.border),
                          const SizedBox(height: 16),
                        ],
                        qualityOptions,
                        const SizedBox(height: 16),
                        const Divider(height: 1, color: AppColors.border),
                        const SizedBox(height: 16),
                        speedOptions,
                      ],
                    );
                  },
                ),
              ),
            );
          },
        ),
      );
    } finally {
      refreshPanel = null;
      widget.directStreamServerUpdates?.removeListener(onServersChanged);
      _playerSettingsOpen = false;
    }
  }

  // ==============================================================
  // DOWNLOAD OPTIONS
  // ==============================================================

  Future<void> _showDownloadOptions() async {
    VideoLogger.log(PlayerOp.ui, 'Opening Download Menu');
    if ((_watchData?.isPartial ?? false) &&
        (_watchData?.downloadOptions.isEmpty ?? true)) {
      await _ensureFullWatchData();
      if (!mounted) return;
    }
    final downloadOptions = _watchData?.downloadOptions;
    if (downloadOptions == null || downloadOptions.isEmpty) {
      TopNotification.show(
        context,
        message: 'لا توجد روابط تحميل متاحة حالياً',
        type: NotificationType.warning,
      );
      return;
    }

    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;

    Navigator.push(
      context,
      PageRouteBuilder(
        opaque: false,
        pageBuilder: (context, animation, secondaryAnimation) => GestureDetector(
          onTap: () => Navigator.pop(context),
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: SizedBox(
              width: double.infinity,
              height: double.infinity,
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 15, sigmaY: 15),
                child: Center(
                  child: GestureDetector(
                    onTap:
                        () {}, // Stop propagation to prevent closing card on inner taps
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 24),
                      constraints: BoxConstraints(
                        maxWidth: isLandscape
                            ? 280.0
                            : (context.isPhone ? 300.0 : 380.0),
                        maxHeight: MediaQuery.of(context).size.height * 0.75,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1C1C1E),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.1),
                          width: 1.5,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.5),
                            blurRadius: 20,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        child: Stack(
                          children: [
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const SizedBox(height: 18),
                                  Text(
                                    'اختر جودة التحميل',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: isLandscape ? 14.0 : 16.0,
                                      fontWeight: FontWeight.bold,
                                      fontFamily: 'ThmanyahSans',
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  Flexible(
                                    child: SingleChildScrollView(
                                      physics: const BouncingScrollPhysics(),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          ...downloadOptions.map((opt) {
                                            return Container(
                                              width: double.infinity,
                                              margin:
                                                  const EdgeInsets.symmetric(
                                                    vertical: 3.5,
                                                  ),
                                              child: InkWell(
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                                onTap: () {
                                                  Navigator.pop(context);
                                                  _startDownload(opt);
                                                },
                                                child: Builder(
                                                  builder: (context) {
                                                    var displayLabel =
                                                        opt.qualityLabel;
                                                    String? displaySize =
                                                        opt.fileSizeText;

                                                    if (displaySize == null) {
                                                      final sizeMatch = RegExp(
                                                        r'''(?:KB|MB|GB|TB)\s*\d+(?:\.\d+)?|\d+(?:\.\d+)?\s*(?:KB|MB|GB|TB)''',
                                                        caseSensitive: false,
                                                      ).firstMatch(displayLabel);

                                                      if (sizeMatch != null) {
                                                        displaySize = sizeMatch
                                                            .group(0);
                                                        displayLabel =
                                                            displayLabel
                                                                .replaceFirst(
                                                                  sizeMatch
                                                                      .group(
                                                                        0,
                                                                      )!,
                                                                  '',
                                                                )
                                                                .trim();
                                                        displayLabel =
                                                            displayLabel
                                                                .replaceAll(
                                                                  RegExp(
                                                                    r'\(\s*\)',
                                                                  ),
                                                                  '',
                                                                )
                                                                .trim();
                                                        displayLabel =
                                                            displayLabel
                                                                .replaceAll(
                                                                  RegExp(
                                                                    r'\[\s*\]',
                                                                  ),
                                                                  '',
                                                                )
                                                                .trim();
                                                        displayLabel =
                                                            displayLabel
                                                                .replaceAll(
                                                                  RegExp(
                                                                    r'\s*-\s*$',
                                                                  ),
                                                                  '',
                                                                )
                                                                .trim();
                                                      }
                                                    }

                                                    if (displaySize != null) {
                                                      final trimmed =
                                                          displaySize.trim();
                                                      final numMatch = RegExp(
                                                        r'(\d+(?:\.\d+)?)',
                                                      ).firstMatch(trimmed);
                                                      final unitMatch = RegExp(
                                                        r'(KB|MB|GB|TB)',
                                                        caseSensitive: false,
                                                      ).firstMatch(trimmed);

                                                      if (numMatch != null &&
                                                          unitMatch != null) {
                                                        final numVal =
                                                            double.tryParse(
                                                              numMatch.group(
                                                                1,
                                                              )!,
                                                            );
                                                        final unit = unitMatch
                                                            .group(1)!
                                                            .toUpperCase();
                                                        if (numVal != null) {
                                                          if (unit == 'GB' ||
                                                              unit == 'TB') {
                                                            displaySize =
                                                                '${numVal.toStringAsFixed(1)} $unit';
                                                          } else {
                                                            displaySize =
                                                                '${numVal.round()} $unit';
                                                          }
                                                        }
                                                      }
                                                    }

                                                    return Container(
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                            vertical: 7.5,
                                                            horizontal: 12,
                                                          ),
                                                      decoration: BoxDecoration(
                                                        color: Colors.white
                                                            .withValues(
                                                              alpha: 0.05,
                                                            ),
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              10,
                                                            ),
                                                        border: Border.all(
                                                          color: Colors.white
                                                              .withValues(
                                                                alpha: 0.08,
                                                              ),
                                                        ),
                                                      ),
                                                      child: Row(
                                                        crossAxisAlignment:
                                                            CrossAxisAlignment
                                                                .center,
                                                        children: [
                                                          const Icon(
                                                            CupertinoIcons
                                                                .cloud_download,
                                                            color:
                                                                Colors.white70,
                                                            size: 16,
                                                          ),
                                                          const SizedBox(
                                                            width: 8,
                                                          ),
                                                          Expanded(
                                                            child: Text(
                                                              displayLabel,
                                                              textAlign:
                                                                  TextAlign
                                                                      .right,
                                                              style: const TextStyle(
                                                                color: Colors
                                                                    .white,
                                                                fontSize: 12.0,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w600,
                                                                fontFamily:
                                                                    'ThmanyahSans',
                                                              ),
                                                            ),
                                                          ),
                                                          if (displaySize !=
                                                              null) ...[
                                                            const SizedBox(
                                                              width: 8,
                                                            ),
                                                            Container(
                                                              padding:
                                                                  const EdgeInsets.symmetric(
                                                                    horizontal:
                                                                        8,
                                                                    vertical: 3,
                                                                  ),
                                                              decoration: BoxDecoration(
                                                                color: Colors
                                                                    .white
                                                                    .withValues(
                                                                      alpha:
                                                                          0.08,
                                                                    ),
                                                                borderRadius:
                                                                    BorderRadius.circular(
                                                                      99,
                                                                    ),
                                                                border: Border.all(
                                                                  color: Colors
                                                                      .white
                                                                      .withValues(
                                                                        alpha:
                                                                            0.15,
                                                                      ),
                                                                  width: 1.0,
                                                                ),
                                                              ),
                                                              child: Row(
                                                                mainAxisSize:
                                                                    MainAxisSize
                                                                        .min,
                                                                textDirection:
                                                                    TextDirection
                                                                        .ltr,
                                                                children: [
                                                                  const Icon(
                                                                    CupertinoIcons
                                                                        .arrow_down_to_line_alt,
                                                                    color: Colors
                                                                        .white70,
                                                                    size: 11,
                                                                  ),
                                                                  const SizedBox(
                                                                    width: 4,
                                                                  ),
                                                                  Text(
                                                                    displaySize,
                                                                    textDirection:
                                                                        TextDirection
                                                                            .ltr,
                                                                    style: const TextStyle(
                                                                      color: Colors
                                                                          .white70,
                                                                      fontSize:
                                                                          9.5,
                                                                      fontWeight:
                                                                          FontWeight
                                                                              .bold,
                                                                      fontFamily:
                                                                          'ThmanyahSans',
                                                                    ),
                                                                  ),
                                                                ],
                                                              ),
                                                            ),
                                                          ],
                                                        ],
                                                      ),
                                                    );
                                                  },
                                                ),
                                              ),
                                            );
                                          }),
                                        ],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 18),
                                ],
                              ),
                            ),

                            // Close button inside the card itself!
                            Positioned(
                              top: 6,
                              right: 6,
                              child: IconButton(
                                onPressed: () => Navigator.pop(context),
                                icon: Container(
                                  padding: const EdgeInsets.all(5),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.1),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    CupertinoIcons.xmark,
                                    color: Colors.white,
                                    size: 14,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        transitionsBuilder: (context, animation, secondaryAnimation, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }

  void _startDownload(DownloadOption opt) {
    VideoLogger.log(
      PlayerOp.network,
      'Started download for: ${opt.qualityLabel}',
    );
    DownloadManager().startDownload(
      id: widget.watchUrl,
      title: widget.title ?? _watchData?.title ?? 'فيديو بدون عنوان',
      subtitle: widget.subtitle ?? _watchData?.subtitle ?? '',
      qualityLabel: opt.qualityLabel,
      downloadUrl: opt.downloadUrl,
      posterUrl: widget.posterUrl ?? _watchData?.posterUrl ?? '',
      fileName: opt.fileName,
    );
    TopNotification.show(
      context,
      message: 'بدأ التحميل... يمكنك المتابعة في شاشة التحميلات',
      type: NotificationType.success,
      actionLabel: 'التحميلات',
      onAction: () {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const DownloadsPage()),
        );
      },
    );
  }

  void _startEpisodeDownloadFlow(
    Episode ep,
    BuildContext dialogContext,
    StateSetter setModalState,
  ) async {
    if (_loadingEpisodeDownloads.contains(ep.watchUrl)) return;

    if (dialogContext.mounted) {
      setModalState(() {
        _loadingEpisodeDownloads.add(ep.watchUrl);
      });
    }

    try {
      final data = await widget.service.fetchWatchPageData(ep.watchUrl);
      if (!mounted) return;

      final options = data?.downloadOptions;
      if (options == null || options.isEmpty) {
        TopNotification.show(
          context,
          message: 'عذراً، لا تتوفر روابط تحميل لهذه الحلقة حالياً',
          type: NotificationType.warning,
        );
        return;
      }

      // If only one option, start download immediately
      if (options.length == 1) {
        _enqueueEpisodeDownload(ep, options.first, data!);
      } else {
        // Show quality selector
        _showEpisodeDownloadSelector(ep, options, data!);
      }
    } catch (e) {
      if (mounted) {
        TopNotification.show(
          context,
          message: 'حدث خطأ أثناء جلب روابط التحميل',
          type: NotificationType.error,
        );
      }
    } finally {
      if (dialogContext.mounted) {
        setModalState(() {
          _loadingEpisodeDownloads.remove(ep.watchUrl);
        });
      }
    }
  }

  void _enqueueEpisodeDownload(
    Episode ep,
    DownloadOption opt,
    WatchPageData data,
  ) {
    DownloadManager().startDownload(
      id: ep.watchUrl,
      title: widget.title ?? 'فيديو',
      subtitle: ep.title,
      qualityLabel: opt.qualityLabel,
      downloadUrl: opt.downloadUrl,
      posterUrl: widget.posterUrl ?? data.posterUrl ?? '',
      fileName: opt.fileName,
    );
    TopNotification.show(
      context,
      message: 'بدأ التحميل... يمكنك المتابعة في شاشة التحميلات',
      type: NotificationType.success,
      actionLabel: 'التحميلات',
      onAction: () {
        Navigator.pop(context); // Close episodes modal
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const DownloadsPage()),
        );
      },
    );
  }

  void _showEpisodeDownloadSelector(
    Episode ep,
    List<DownloadOption> options,
    WatchPageData data,
  ) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      constraints: const BoxConstraints(maxWidth: 450),
      builder: (ctx) => ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: Container(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.85,
            ),
            decoration: BoxDecoration(
              color: const Color(0xFF1C1C1E).withValues(alpha: 0.9),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(20),
              ),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 12),
                  Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'اختر جودة التحميل',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 14),
                  ...options.map((opt) {
                    return Container(
                      margin: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () {
                            Navigator.pop(ctx);
                            _enqueueEpisodeDownload(ep, opt, data);
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.03),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.05),
                              ),
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  CupertinoIcons.cloud_download_fill,
                                  color: Color(0xFFFFFFFF),
                                  size: 18,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    opt.qualityLabel,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                                if (opt.fileSizeText != null)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(
                                        alpha: 0.3,
                                      ),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      opt.fileSizeText!,
                                      textDirection: TextDirection.ltr,
                                      style: const TextStyle(
                                        color: Colors.white54,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                  SizedBox(height: MediaQuery.of(context).padding.bottom + 16),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Shows the switch badge briefly, then fades it out.
  void _showQualityToast(String label, {required bool switched}) {
    setState(() {
      _qualityBadgeLabel = label;
      _qualityBadgeFailed = !switched;
      _qualityBadgeDone = switched;
      _isChangingQuality = true;
    });
    Future<void>.delayed(Duration(milliseconds: switched ? 900 : 1800), () {
      if (mounted) setState(() => _isChangingQuality = false);
    });
  }

  /// Switches Shooflive provider or rendition from the already-resolved
  /// episode lease. Never calls the Fasel mirror or stores signed media URLs.
  Future<void> _changeShoofliveSource(
    ShoofliveServer? server, {
    String quality = 'تلقائي',
  }) async {
    if (server == null || !mounted || _qualitySwitching) return;
    final url = quality == 'تلقائي' ? server.url : server.qualities[quality];
    if (url == null) return;
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return;
    final old = _controller;
    if (old == null || !old.value.isInitialized) return;
    if (url == _currentResolvedStreamUrl &&
        identical(server, _activeShoofliveServer)) {
      setState(() => _activeShoofliveQuality = quality);
      return;
    }
    _qualitySwitching = true;
    final switchId = ++_qualitySwitchId;
    final loadId = _loadId;
    final initId = _playerInitId;
    bool isCurrent() =>
        mounted &&
        !_isDisposed &&
        switchId == _qualitySwitchId &&
        loadId == _loadId &&
        initId == _playerInitId &&
        identical(old, _controller) &&
        _accessKind == null &&
        !_needsSignIn &&
        !_needsActivation;
    VideoPlayerController? replacement;
    var pausedOld = false;
    final originallyPlaying = old.value.isPlaying;
    try {
      // Keep the working stream alive until the replacement is ready. The
      // candidate has no listener, so its errors cannot trigger recovery.
      replacement = _createController(url, server.headers);
      await _playbackRecovery.withTimeout(
        replacement.initialize(),
        PlaybackRecovery.playerInitializationTimeout,
      );
      if (!isCurrent()) return;
      final position = old.value.position;
      final wasPlaying = old.value.isPlaying;
      final duration = replacement.value.duration;
      if (position > Duration.zero && duration > Duration.zero) {
        await replacement.seekTo(position < duration ? position : duration);
      }
      if (!isCurrent()) return;
      await replacement.setVolume(_currentVolume);
      if (_playbackSpeed != 1) {
        await replacement.setPlaybackSpeed(_playbackSpeed);
      }
      if (!isCurrent()) return;
      await _saveAndSyncProgress(localOnly: true);
      if (!isCurrent()) return;
      await old.pause();
      pausedOld = true;
      if (!isCurrent()) return;
      if (wasPlaying) await replacement.play();
      if (!isCurrent()) return;
      _stallTimer?.cancel();
      old.removeListener(_onControllerChanged);
      _controller = replacement;
      replacement.addListener(_onControllerChanged);
      _currentResolvedStreamUrl = url;
      _previewUrl = url;
      _previewHeaders = server.headers;
      _disposePreviewController();
      setState(() {
        _activeShoofliveServer = server;
        _activeShoofliveQuality = quality;
        _currentQualityLabel = quality;
      });
      _onControllerChanged();
      _disposeController(old);
      replacement = null;
      _showQualityToast('${server.name} • $quality', switched: true);
    } catch (_) {
      if (isCurrent()) {
        if (pausedOld && originallyPlaying && !old.value.isPlaying) {
          try {
            await old.play();
          } catch (_) {
            // Preserve the selected stream even when playback cannot resume.
          }
        }
        if (isCurrent()) {
          _showQualityToast('${server.name} • $quality', switched: false);
        }
      }
    } finally {
      if (replacement != null) _disposeController(replacement);
      if (switchId == _qualitySwitchId) _qualitySwitching = false;
    }
  }

  /// Switches quality: stop, swap the stream, resume at the same second.
  ///
  /// A cached URL for this item is used first, so a switch is immediate; only
  /// an unknown label asks the mirror again. The position and the playing state
  /// are captured before stopping and restored after the new stream is live.
  void _changeQuality(String newLabel) async {
    if (!mounted || _qualitySwitching) return;
    _qualitySwitching = true;
    final qualityLoadId = _loadId;
    final previousLabel = _currentQualityLabel;
    var hudScheduled = false;

    // The sheet may have been open while a signature was renewed. Always read
    // the current playback's link, never the stale URL captured by its widget.
    // Only aged links require a network remint; the current stream keeps playing
    // while that request is pending.
    if (!await _refreshQualityLinksIfStale(qualityLoadId)) {
      _qualitySwitching = false;
      if (mounted && qualityLoadId == _loadId) {
        _showQualityToast(newLabel, switched: false);
      }
      return;
    }
    if (!mounted || qualityLoadId != _loadId) {
      _qualitySwitching = false;
      return;
    }
    final newUrl = _qualityLinks.urlFor(newLabel);
    if (newUrl == null || newUrl.isEmpty) {
      _qualitySwitching = false;
      _showQualityToast(newLabel, switched: false);
      return;
    }

    VideoLogger.log(PlayerOp.playback, 'Changing quality to: $newLabel');

    final oldController = _controller;
    if (oldController == null) {
      _qualitySwitching = false;
      return;
    }
    final currentPos = oldController.value.position;
    final isPlaying = oldController.value.isPlaying;

    if (qualityLoadId != _loadId || !mounted) {
      _qualitySwitching = false;
      return;
    }

    // The badge carries the label the viewer just picked from the moment the
    // switch starts. It used to keep the previous label until the new stream
    // was live, so picking 1080 after 360 showed "جاري التبديل إلى 360".
    setState(() {
      _currentQualityLabel = newLabel;
      _qualityBadgeLabel = newLabel;
      _qualityBadgeFailed = false;
      _qualityBadgeDone = false;
      _isChangingQuality = true;
    });

    try {
      // 1. Pause the old stream. Keep it alive until the new one is live and
      //    the tree has been marked for rebuild, so the video area never
      //    references a disposed controller mid-switch.
      await oldController.pause();
      oldController.removeListener(_onControllerChanged);

      // 2. Open the new stream, paused when the old one was paused.
      final headers = await _headersForPlayback();
      if (!mounted || qualityLoadId != _loadId) {
        _disposeController(oldController);
        return;
      }
      final controller = _createController(newUrl, headers);
      _controller = controller;
      controller.addListener(_onControllerChanged);

      await controller.initialize();
      if (!mounted || qualityLoadId != _loadId) {
        // The replacing load may have already released this controller; only
        // dispose it here if it still belongs to this switch.
        if (identical(_controller, controller)) _disposeController(controller);
        _disposeController(oldController);
        return;
      }

      if (_playbackSpeed != 1.0) {
        await _applyPlaybackSpeed(_playbackSpeed);
      }

      // 3. Resume at the captured second once the new duration is known.
      if (currentPos > Duration.zero) {
        final duration = controller.value.duration;
        if (duration > Duration.zero) {
          await controller.seekTo(currentPos);
        }
      }
      if (isPlaying) await controller.play();

      if (mounted && qualityLoadId == _loadId) {
        _currentResolvedStreamUrl = newUrl;
        hudScheduled = true;
        _showQualityToast(newLabel, switched: true);
        VideoLogger.log(PlayerOp.playback, 'Quality changed to $newLabel');
      }

      // 4. The new controller is live: release the old one now.
      _disposeController(oldController);
    } catch (e) {
      VideoLogger.error('Quality change failed', e);

      if (!mounted || qualityLoadId != _loadId) {
        // Superseded by a newer load: release ours only, never its controller.
        _disposeController(oldController);
        return;
      }

      // Drop the failed attempt (whatever _controller holds now) and put the
      // still-working old controller back while we try auto.
      final failedTarget = _controller;
      if (failedTarget != null && !identical(failedTarget, oldController)) {
        _disposeController(failedTarget);
        _controller = oldController;
      }

      // A specific-quality playlist can fail while the master (auto) playlist is
      // fine — exactly what happens on iOS, where the premium edge only serves the
      // master and the quality variant lives on a host the player cannot open.
      // Revert to auto instead of leaving the player on an error screen.
      final auto = _qualityLinks.autoUrl;
      var reverted = false;
      if (auto != null &&
          auto.isNotEmpty &&
          auto != newUrl &&
          qualityLoadId == _loadId) {
        try {
          final headers = await _headersForPlayback();
          if (!mounted || qualityLoadId != _loadId) {
            _disposeController(oldController);
            return;
          }
          final controller = _createController(auto, headers);
          _controller = controller;
          controller.addListener(_onControllerChanged);

          await controller.initialize();
          if (!mounted || qualityLoadId != _loadId) {
            _disposeController(controller);
            _disposeController(oldController);
            return;
          }
          if (_playbackSpeed != 1.0) {
            await _applyPlaybackSpeed(_playbackSpeed);
          }
          if (currentPos > Duration.zero &&
              controller.value.duration > Duration.zero) {
            await controller.seekTo(currentPos);
          }
          if (isPlaying) await controller.play();
          reverted = true;
        } catch (_) {
          reverted = false;
          // Auto also failed: drop it and restore the old controller.
          final failedAuto = _controller;
          if (failedAuto != null && !identical(failedAuto, oldController)) {
            _disposeController(failedAuto);
            _controller = oldController;
          }
        }
      }

      if (!mounted || qualityLoadId != _loadId) {
        _disposeController(oldController);
        return;
      }

      if (reverted) {
        _currentResolvedStreamUrl = auto;
        setState(() => _currentQualityLabel = 'تلقائي');
        hudScheduled = true;
        _showQualityToast('تلقائي', switched: true);
        VideoLogger.log(
          PlayerOp.playback,
          'Quality fallback to auto after failure',
        );
        // The auto controller replaced the old one: release the old now.
        _disposeController(oldController);
      } else {
        // Total failure: the previous quality was working, so restore it and
        // resume instead of leaving a dead screen.
        setState(() => _currentQualityLabel = previousLabel);
        oldController.addListener(_onControllerChanged);
        if (isPlaying) {
          try {
            await oldController.play();
          } catch (_) {
            // Keep the failed-quality toast; the old stream stays paused.
          }
        }
        hudScheduled = true;
        _showQualityToast(newLabel, switched: false);
      }
    } finally {
      _qualitySwitching = false;
      if (!hudScheduled) _isChangingQuality = false;
    }
  }

  /// Asks whether to continue from the saved point or replay from zero.
  ///
  /// Shown when the viewer returns to a title they almost finished. Returns
  /// true for replay, false for continue (also when dismissed).
  Future<bool> _askReplayOrResume(Duration savedAt) async {
    final kind = _isSeriesContent ? 'الحلقة' : 'الفيلم';
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: Dialog(
          backgroundColor: const Color(0xFF1C1C1E),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(28),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(26, 28, 26, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(
                  CupertinoIcons.arrow_counterclockwise_circle_fill,
                  color: AppColors.primary,
                  size: 42,
                ),
                const SizedBox(height: 12),
                const Text(
                  'وصلت للنهاية تقريباً',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'حاب تكمل من النقطة اللي وقفت فيها '
                  '(${_formatDuration(savedAt)}) ولا تعيد '
                  '$kind من جديد؟',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 14,
                    height: 1.6,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
                const SizedBox(height: 22),
                SizedBox(
                  height: 46,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text(
                      'تكملة من حيث وقفت',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        fontFamily: 'ThmanyahSans',
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: Text(
                    'إعادة $kind من البداية',
                    style: const TextStyle(
                      color: Colors.white60,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      fontFamily: 'ThmanyahSans',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return result ?? false;
  }

  // ==============================================================
  // OVERLAY BUTTONS (Skip Intro, Next Ep, Autoplay)
  // ==============================================================

  Widget _buildSkipIntroButton() {
    return _PlayerFocusAction(
      onPressed: () {
        VideoLogger.log(PlayerOp.ui, 'Tapped Skip Intro');
        _skipIntro();
      },
      label: 'تخطي المقدمة',
      onFocusChanged: _onPlayerControlFocusChanged,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF1C1C1E).withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.15),
                width: 1.0,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.2),
                  blurRadius: 10,
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFFFF).withValues(alpha: 0.2),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    CupertinoIcons.forward_end_alt_fill,
                    color: Color(0xFFFFFFFF),
                    size: 14,
                  ),
                ),
                const SizedBox(width: 8),
                const Text(
                  'تخطي المقدمة',
                  style: TextStyle(
                    color: Color(0xFFFFFFFF),
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildNextEpisodeButton() {
    return _PlayerFocusAction(
      onPressed: () {
        VideoLogger.log(PlayerOp.ui, 'Tapped Next Episode');
        _playNextEpisode();
      },
      label: 'الحلقة التالية',
      onFocusChanged: _onPlayerControlFocusChanged,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xFF1C1C1E).withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.15),
                width: 1.0,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.18),
                  blurRadius: 8,
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFFFF).withValues(alpha: 0.2),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    CupertinoIcons.play_fill,
                    color: AppColors.primary,
                    size: 12,
                  ),
                ),
                const SizedBox(width: 6),
                const Text(
                  'الحلقة التالية',
                  style: TextStyle(
                    color: Color(0xFFFFFFFF),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    fontFamily: 'ThmanyahSans',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAutoplayCountdown() {
    final safePadding = MediaQuery.of(context).padding;
    final screenHeight = MediaQuery.of(context).size.height;
    final screenWidth = MediaQuery.of(context).size.width;
    final hPad = safePadding.left > 0 ? safePadding.left : 16.0;
    // Sits just above the timeline (the bottom bar is ~90 px on a phone), right
    // aligned like a streaming-service "next episode" card.
    final bottom = screenHeight < 500 ? 64.0 : 98.0;
    final maxWidth = (screenWidth - hPad * 2 - 8).clamp(240.0, 380.0);
    final nextTitle = _nextFromSeason?.title;
    final total = _autoplayCountdownTotal <= 0 ? 6 : _autoplayCountdownTotal;

    return Positioned(
      right: hPad,
      bottom: bottom,
      child: Semantics(
        liveRegion: true,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: Container(
              width: maxWidth,
              padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
              decoration: BoxDecoration(
                color: const Color(0xFF1C1C1E).withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.35),
                    blurRadius: 24,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: Row(
                children: [
                  // Countdown ring: the number is the promise, the ring shows
                  // how much time is left to cancel.
                  SizedBox(
                    width: 34,
                    height: 34,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        SizedBox(
                          width: 34,
                          height: 34,
                          child: CircularProgressIndicator(
                            value: (_autoplayCountdown / total).clamp(0.0, 1.0),
                            strokeWidth: 2.4,
                            color: AppColors.primary,
                            backgroundColor: Colors.white.withValues(
                              alpha: 0.12,
                            ),
                          ),
                        ),
                        Text(
                          '$_autoplayCountdown',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'الحلقة التالية',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            fontFamily: 'ThmanyahSans',
                          ),
                        ),
                        if (nextTitle != null && nextTitle.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            nextTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.55),
                              fontSize: 11.5,
                              fontFamily: 'ThmanyahSans',
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: _playNextEpisode,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.primary,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: const Text(
                        'تشغيل',
                        style: TextStyle(
                          color: Colors.black,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          fontFamily: 'ThmanyahSans',
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 2),
                  GestureDetector(
                    onTap: _cancelAutoplay,
                    behavior: HitTestBehavior.opaque,
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(
                        CupertinoIcons.xmark,
                        color: Colors.white.withValues(alpha: 0.55),
                        size: 15,
                      ),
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

  // ==============================================================
  // REUSABLE WIDGETS
  // ==============================================================

  void _onPlayerControlFocusChanged(bool focused) {
    if (focused) {
      _hideControlsTimer?.cancel();
    } else if (_showControls) {
      _startHideControlsTimer();
    }
  }

  Widget _buildIconBtn(IconData icon, VoidCallback onTap, {String? label}) {
    return _PlayerFocusAction(
      onPressed: onTap,
      canRequestFocus: _showControls,
      onFocusChanged: _onPlayerControlFocusChanged,
      label: label ?? 'خيار المشغل',
      child: SizedBox(
        width: 40 * context.uiScale,
        height: 40 * context.uiScale,
        child: Icon(
          icon,
          color: Colors.white.withValues(alpha: 0.9),
          size: 18 * context.uiScale,
        ),
      ),
    );
  }

  Widget _buildControlCircle({
    required VoidCallback onTap,
    required IconData icon,
    double? size,
    double? iconSize,
  }) {
    // Defaults scale with the device: a 38 px circle is right on a phone and
    // small on a tablet, and callers that pass an explicit size keep it.
    final circle = (size ?? 38) * context.uiScale;
    final glyph = (iconSize ?? 20) * context.uiScale;
    return _PlayerFocusAction(
      onPressed: onTap,
      canRequestFocus: _showControls,
      onFocusChanged: _onPlayerControlFocusChanged,
      label: icon == CupertinoIcons.gobackward_10
          ? 'رجوع عشر ثوان'
          : 'تقدم عشر ثوان',
      child: Container(
        width: circle,
        height: circle,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.white.withValues(alpha: 0.08),
        ),
        child: Center(
          child: Icon(icon, color: Colors.white, size: glyph),
        ),
      ),
    );
  }

  Widget _buildSeekBubble(IconData icon, String label) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: Colors.white, size: 26),
              const SizedBox(height: 2),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGlassCard({required Widget child}) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          padding: const EdgeInsets.all(24),
          constraints: const BoxConstraints(maxWidth: 340),
          decoration: BoxDecoration(
            color: const Color(0xFF1C1C1E).withValues(alpha: 0.85),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
          ),
          child: child,
        ),
      ),
    );
  }

  Widget _buildGlassPill({required Widget child}) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
          ),
          child: child,
        ),
      ),
    );
  }

  Widget _buildAnimatedSlide({
    required AnimationController controller,
    required bool fromLeft,
    required Widget child,
  }) {
    return SlideTransition(
      position: Tween<Offset>(
        begin: Offset(fromLeft ? -1.5 : 1.5, 0),
        end: Offset.zero,
      ).animate(CurvedAnimation(parent: controller, curve: Curves.easeOutBack)),
      child: FadeTransition(opacity: controller, child: child),
    );
  }

  Widget _buildActionButton({
    required VoidCallback onTap,
    required IconData icon,
    required String label,
    bool isPrimary = false,
  }) {
    return _PlayerFocusAction(
      onPressed: onTap,
      onFocusChanged: _onPlayerControlFocusChanged,
      label: label,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: isPrimary ? Colors.white : Colors.white.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 18,
              color: isPrimary ? Colors.black : Colors.white,
            ),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(
                color: isPrimary ? Colors.black : Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showCastDeviceSelector() {
    _setControlsVisible(true);
    _hideControlsTimer?.cancel();

    // Start SSDP discovery
    CastService().startDiscovery();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      constraints: const BoxConstraints(maxWidth: 450),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final castService = CastService();

            void onServiceUpdated() {
              if (ctx.mounted) {
                setModalState(() {});
              }
            }

            castService.addListener(onServiceUpdated);

            return ClipRRect(
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(20),
              ),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                child: Container(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(context).size.height * 0.70,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1C1C1E).withValues(alpha: 0.9),
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(20),
                    ),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.08),
                    ),
                  ),
                  child: Material(
                    type: MaterialType.transparency,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(height: 12),
                        Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: Colors.white24,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(
                              Icons.cast,
                              color: Colors.white,
                              size: 20,
                            ),
                            const SizedBox(width: 8),
                            const Text(
                              'البث على الشاشة (Cast)',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                fontFamily: 'ThmanyahSans',
                              ),
                            ),
                            if (castService.isSearching) ...[
                              const SizedBox(width: 10),
                              const SizedBox(
                                width: 14,
                                height: 14,
                                child: AppLoader(
                                  size: AppLoader.tiny,
                                  centered: false,
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 16),
                        if (Platform.isIOS)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Container(
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.06),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: ListTile(
                                leading: const SizedBox(
                                  width: 36,
                                  height: 36,
                                  child: AirPlayRoutePicker(),
                                ),
                                title: const Text(
                                  'AirPlay',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                subtitle: const Text(
                                  'البث بملء الشاشة مع الصوت على Apple TV أو التلفاز المتوافق',
                                  style: TextStyle(
                                    color: Colors.white60,
                                    fontSize: 11,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (Platform.isIOS) const SizedBox(height: 12),
                        if (castService.isCasting &&
                            castService.connectedDevice != null) ...[
                          ListTile(
                            leading: Icon(
                              Icons.cast_connected,
                              color: Colors.white,
                            ),
                            title: Text(
                              castService.connectedDevice!.name,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            subtitle: const Text(
                              'متصل حالياً',
                              style: TextStyle(
                                color: Colors.green,
                                fontSize: 12,
                              ),
                            ),
                            trailing: CupertinoButton(
                              padding: EdgeInsets.zero,
                              onPressed: () {
                                castService.disconnect();
                                Navigator.pop(ctx);
                                _startHideControlsTimer();
                              },
                              child: const Text(
                                'إلغاء الاتصال',
                                style: TextStyle(
                                  color: Colors.redAccent,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ),
                          const Divider(color: Colors.white10),
                        ],
                        if (castService.devices.isEmpty &&
                            !castService.isSearching)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 32.0),
                            child: Text(
                              'لم يتم العثور على شاشات متصلة بالشبكة',
                              style: TextStyle(
                                color: Colors.white54,
                                fontSize: 14,
                              ),
                            ),
                          )
                        else if (castService.devices.isEmpty &&
                            castService.isSearching)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 32.0),
                            child: Text(
                              'جارٍ البحث عن الشاشات القريبة…',
                              style: TextStyle(
                                color: Colors.white54,
                                fontSize: 14,
                              ),
                            ),
                          )
                        else
                          Flexible(
                            child: ListView.builder(
                              shrinkWrap: true,
                              itemCount: castService.devices.length,
                              itemBuilder: (context, index) {
                                final device = castService.devices[index];
                                final isCurrent =
                                    castService.connectedDevice?.id ==
                                    device.id;

                                if (isCurrent) return const SizedBox.shrink();

                                return ListTile(
                                  leading: const Icon(
                                    Icons.tv,
                                    color: Colors.white60,
                                  ),
                                  title: Text(
                                    device.name,
                                    style: const TextStyle(color: Colors.white),
                                  ),
                                  trailing: const Icon(
                                    CupertinoIcons.chevron_forward,
                                    color: Colors.white30,
                                    size: 16,
                                  ),
                                  onTap: () async {
                                    Navigator.pop(ctx);
                                    _startCastFlow(device);
                                  },
                                );
                              },
                            ),
                          ),
                        const SizedBox(height: 20),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    ).then((_) {
      CastService().stopDiscovery();
      _startHideControlsTimer();
    });
  }

  Widget _buildCastingScreen() {
    final connectedDevice = CastService().connectedDevice;
    return Container(
      color: Colors.black,
      width: double.infinity,
      height: double.infinity,
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.cast_connected, color: Colors.white, size: 80),
            const SizedBox(height: 20),
            Text(
              'جارٍ البث اللاسلكي',
              style: TextStyle(
                color: Colors.white,
                fontSize: AppSizes.responsiveValue(context, 18, 22),
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              connectedDevice?.name ?? 'الشاشة الذكية',
              style: TextStyle(
                color: Colors.white70,
                fontSize: AppSizes.responsiveValue(context, 14, 16),
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 12,
                    height: 12,
                    child: AppLoader(size: AppLoader.tiny, centered: false),
                  ),
                  SizedBox(width: 8),
                  Text(
                    'استخدم أزرار التحكم بالأسفل للتحكم في التشغيل',
                    style: TextStyle(color: Colors.white60, fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class LoadingAnimationBackground extends StatefulWidget {
  const LoadingAnimationBackground({super.key});
  @override
  State<LoadingAnimationBackground> createState() =>
      LoadingAnimationBackgroundState();
}

class LoadingAnimationBackgroundState extends State<LoadingAnimationBackground>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 10),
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
        final angle = _controller.value * 2 * math.pi;
        final alignment = Alignment(
          math.cos(angle) * 0.8,
          math.sin(angle) * 0.8,
        );
        final oppositeAlignment = Alignment(
          -math.cos(angle) * 0.8,
          -math.sin(angle) * 0.8,
        );

        return Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: alignment,
              end: oppositeAlignment,
              colors: [
                const Color(0xFFFF4081).withValues(alpha: 0.30),
                const Color(0xFF00B0FF).withValues(alpha: 0.30),
              ],
              stops: const [0.0, 1.0],
            ),
          ),
        );
      },
    );
  }
}

/// Title on the stream-loading screen, breathing while it waits.
///
/// A still name on an empty black screen reads as a frozen app; a slow scale and
/// opacity pulse says "working" without a spinner doing all the talking. It owns
/// its controller so the player state needs no extra lifecycle wiring.
class _PulsingTitle extends StatefulWidget {
  const _PulsingTitle({required this.text, required this.fontSize});

  final String text;
  final double fontSize;

  @override
  State<_PulsingTitle> createState() => _PulsingTitleState();
}

class _PulsingTitleState extends State<_PulsingTitle>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1700),
    )..repeat(reverse: true);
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
        final t = Curves.easeInOut.transform(_controller.value);
        return Opacity(
          opacity: 0.70 + (t * 0.30),
          child: Transform.scale(scale: 0.97 + (t * 0.055), child: child),
        );
      },
      child: Text(
        widget.text,
        maxLines: 2,
        softWrap: true,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: Colors.white,
          fontSize: widget.fontSize,
          fontWeight: FontWeight.w700,
          fontFamily: 'ThmanyahSans',
        ),
      ),
    );
  }
}

/// Native focus/activation for remote buttons, preserving their touch styling.
class _PlayerFocusAction extends StatefulWidget {
  const _PlayerFocusAction({
    required this.child,
    required this.onPressed,
    required this.label,
    this.canRequestFocus = true,
    this.onFocusChanged,
  });

  final Widget child;
  final VoidCallback onPressed;
  final String label;
  final bool canRequestFocus;
  final ValueChanged<bool>? onFocusChanged;

  @override
  State<_PlayerFocusAction> createState() => _PlayerFocusActionState();
}

class _PlayerFocusActionState extends State<_PlayerFocusAction> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: widget.label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          canRequestFocus: widget.canRequestFocus,
          onTap: widget.onPressed,
          onFocusChange: (focused) {
            setState(() => _focused = focused);
            widget.onFocusChanged?.call(focused);
          },
          borderRadius: BorderRadius.circular(12),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _focused ? const Color(0xFFD8F4EE) : Colors.transparent,
                width: 2,
              ),
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// The timeline is also a D-pad destination, not only a touch drag target.
class _PlayerSeekFocus extends StatefulWidget {
  const _PlayerSeekFocus({
    required this.child,
    required this.onBackward,
    required this.onForward,
    required this.canRequestFocus,
    required this.onFocusChanged,
  });

  final Widget child;
  final VoidCallback onBackward;
  final VoidCallback onForward;
  final bool canRequestFocus;
  final ValueChanged<bool> onFocusChanged;

  @override
  State<_PlayerSeekFocus> createState() => _PlayerSeekFocusState();
}

class _PlayerSeekFocusState extends State<_PlayerSeekFocus> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'player timeline');
  bool _focused = false;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'شريط تقدم الفيديو، الأسهم للتقديم والترجيع عشر ثوان',
      focusable: widget.canRequestFocus,
      child: Focus(
        focusNode: _focusNode,
        canRequestFocus: widget.canRequestFocus,
        onFocusChange: (focused) {
          setState(() => _focused = focused);
          widget.onFocusChanged(focused);
        },
        onKeyEvent: (_, event) {
          if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
            return KeyEventResult.ignored;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
            widget.onBackward();
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
            widget.onForward();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Listener(
          onPointerDown: (_) => _focusNode.requestFocus(),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: _focused ? const Color(0xFFD8F4EE) : Colors.transparent,
                width: 2,
              ),
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
