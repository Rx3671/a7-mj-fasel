import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fasel_plus/core/theme/design_system.dart';
import 'package:fasel_plus/core/models/domain_models.dart';
import 'package:fasel_plus/features/player/video_player_page.dart';
import 'package:fasel_plus/features/profile/login_page.dart';
import 'package:fasel_plus/features/profile/sign_up_page.dart';
import 'package:fasel_plus/features/profile/subscription_activation_page.dart';
import 'package:fasel_plus/features/profile/widgets/streaming_blocked_view.dart';
import 'package:fasel_plus/services/services.dart';
import 'package:fasel_plus/services/streaming_access.dart';

/// Resolves a Shooflive episode to direct HTTPS media, then opens the app's
/// native VideoPlayerPage. No Shooflive or provider page is shown in a WebView.
class ShooflivePlayerPage extends StatefulWidget {
  const ShooflivePlayerPage({
    super.key,
    required this.service,
    required this.episodeUrl,
    required this.title,
    required this.episodeTitle,
    this.posterUrl,
    this.season,
    this.episode,
    this.seasonEpisodes = const [],
    this.shoofliveService,
  });

  final FaselService service;
  final String episodeUrl;
  final String title;
  final String episodeTitle;
  final String? posterUrl;
  final int? season;
  final int? episode;
  final List<Episode> seasonEpisodes;
  final ShoofliveService? shoofliveService;

  /// Legacy destination guard. Native playback does not navigate embedded pages.
  static bool allowsNavigation(
    Uri? target, {
    required Uri episodeUri,
    required bool isMainFrame,
  }) =>
      ShoofliveService.isShoofliveUrl(episodeUri) &&
      target != null &&
      target.scheme == 'https' &&
      target.host.isNotEmpty &&
      target.userInfo.isEmpty &&
      (!target.hasPort || target.port == 443);

  @override
  State<ShooflivePlayerPage> createState() => _ShooflivePlayerPageState();
}

class _ShooflivePlayerPageState extends State<ShooflivePlayerPage> {
  late final ShoofliveService _resolver;
  bool _checking = true;
  bool _loading = false;
  bool _busy = false;
  bool _needsSignIn = false;
  bool _needsActivation = false;
  StreamingAccessKind? _blocked;
  List<ShoofliveServer> _streams = const [];
  final ValueNotifier<List<ShoofliveServer>> _serverUpdates = ValueNotifier(
    const [],
  );
  int _resolveGeneration = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _resolver = widget.shoofliveService ?? ShoofliveService();
    unawaited(_checkAccess());
  }

  @override
  void dispose() {
    ++_resolveGeneration;
    _serverUpdates.dispose();
    super.dispose();
  }

  Future<void> _checkAccess() async {
    setState(() {
      _checking = true;
      _blocked = null;
      _needsSignIn = false;
      _needsActivation = false;
    });
    try {
      if (!await LocalAccountStore.isSignedIn()) {
        if (mounted) setState(() => _needsSignIn = true);
        return;
      }
      final account = await LocalAccountStore.current();
      if (account == null || !account.activated) {
        if (mounted) setState(() => _needsActivation = true);
        return;
      }
      final access = StreamingAccess();
      late final StreamingAccessResult result;
      try {
        result = await access.check();
      } finally {
        access.close();
      }
      if (mounted && !result.isAllowed) setState(() => _blocked = result.kind);
      if (mounted && result.isAllowed) await _resolve();
    } catch (_) {
      if (mounted) setState(() => _blocked = StreamingAccessKind.unavailable);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _resolve() async {
    final generation = ++_resolveGeneration;
    final watchUrl = widget.episodeUrl;
    _serverUpdates.value = const [];
    setState(() {
      _streams = const [];
      _loading = true;
      _error = null;
    });
    bool current() =>
        mounted &&
        generation == _resolveGeneration &&
        widget.episodeUrl == watchUrl;
    void accept(List<ShoofliveServer> streams) {
      if (!current()) return;
      _serverUpdates.value = streams;
      setState(() {
        _streams = streams;
        _loading = false;
        _error = null;
      });
      if (streams.isNotEmpty && !_busy) {
        unawaited(_openNativePlayer(streams.first));
      }
    }

    try {
      final resolution = await _resolver.resolvePlaybackServers(
        watchUrl,
        onProgress: accept,
      );
      if (!current()) return;
      if (resolution.isReady) {
        accept(resolution.servers);
      } else if (!_busy) {
        setState(() {
          _loading = false;
          _error = _resolutionError(resolution.status);
        });
      }
    } catch (_) {
      if (current() && !_busy) {
        setState(() {
          _loading = false;
          _error = 'تعذر استخراج رابط البث. تحقق من الاتصال ثم أعد المحاولة.';
        });
      }
    }
  }

  String _resolutionError(ShooflivePlaybackStatus status) => switch (status) {
    ShooflivePlaybackStatus.invalidEpisodeUrl => 'رابط الحلقة غير صالح.',
    ShooflivePlaybackStatus.sourceUnavailable =>
      'تعذّر تحميل صفحة الحلقة أو الخوادم. تحقق من الاتصال ثم أعد المحاولة.',
    ShooflivePlaybackStatus.sourceRejected =>
      'استجابة المصدر محمية أو أعادت تحويلاً غير مسموح؛ لن نحاول تجاوز ذلك.',
    ShooflivePlaybackStatus.noPublishedPlayers =>
      'لم تُعلن الصفحة أي خوادم قابلة للاستخدام؛ قد تكون بنيتها تغيّرت.',
    ShooflivePlaybackStatus.providersUnavailable =>
      'لم يتوفر خادم قابل للتشغيل لهذه الحلقة.',
    ShooflivePlaybackStatus.ready => 'جارٍ تجهيز المشغّل.',
  };

  Future<void> _openNativePlayer(ShoofliveServer stream) async {
    if (_busy || !mounted) return;
    _busy = true;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => VideoPlayerPage(
          service: widget.service,
          watchUrl: widget.episodeUrl,
          directStreamUrl: stream.url,
          directStreamHeaders: stream.headers,
          directStreamServers: _streams,
          directStreamServerUpdates: _serverUpdates,
          title: widget.title,
          subtitle: widget.episodeTitle,
          posterUrl: widget.posterUrl,
          dataType: 'series',
          season: widget.season,
          episode: widget.episode,
          seasonEpisodes: widget.seasonEpisodes,
        ),
      ),
    );
    // Return to the caller after playback so history/continue lists reload.
    if (mounted) Navigator.of(context).pop();
  }

  void _openAuth({required bool signUp}) {
    Navigator.of(context).pushReplacement<void, void>(
      MaterialPageRoute<void>(
        builder: (_) =>
            signUp ? const SignUpPage() : LoginPage(service: widget.service),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_checking) {
      return const Scaffold(
        backgroundColor: AppColors.background,
        body: Center(
          child: CircularProgressIndicator(color: AppColors.primary),
        ),
      );
    }
    if (_needsSignIn || _needsActivation) {
      final activation = _needsActivation;
      return Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(backgroundColor: AppColors.background),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  activation
                      ? 'فعّل اشتراكك لبدء المشاهدة'
                      : 'سجّل الدخول لبدء المشاهدة',
                ),
                const SizedBox(height: 16),
                ElevatedButton(
                  onPressed: activation
                      ? () => Navigator.of(context).pushReplacement(
                          MaterialPageRoute<void>(
                            builder: (_) => const SubscriptionActivationPage(),
                          ),
                        )
                      : () => _openAuth(signUp: false),
                  child: Text(activation ? 'تفعيل الاشتراك' : 'تسجيل الدخول'),
                ),
                if (!activation)
                  TextButton(
                    onPressed: () => _openAuth(signUp: true),
                    child: const Text('إنشاء حساب'),
                  ),
              ],
            ),
          ),
        ),
      );
    }
    if (_blocked != null) {
      return StreamingBlockedView(
        kind: _blocked!,
        onRetry: () => unawaited(_checkAccess()),
        onBack: () => Navigator.of(context).pop(),
      );
    }
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        leading: IconButton(
          tooltip: 'رجوع',
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(CupertinoIcons.chevron_back),
        ),
        title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: Center(
        child: _loading
            ? const CircularProgressIndicator(color: AppColors.primary)
            : _streams.isNotEmpty
            ? ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.all(24),
                children: [
                  Text(widget.episodeTitle, textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  for (final stream in _streams)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: ElevatedButton.icon(
                        onPressed: () => _openNativePlayer(stream),
                        icon: const Icon(Icons.play_arrow),
                        label: Text(stream.name),
                      ),
                    ),
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_error ?? 'جارٍ تجهيز رابط البث'),
                  const SizedBox(height: 12),
                  TextButton.icon(
                    onPressed: () => unawaited(_resolve()),
                    icon: const Icon(CupertinoIcons.refresh),
                    label: const Text('إعادة المحاولة'),
                  ),
                ],
              ),
      ),
    );
  }
}
