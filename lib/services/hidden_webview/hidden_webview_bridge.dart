import 'dart:async';
import 'dart:convert';

import 'package:fasel_plus/services/base_service.dart';
import 'package:fasel_plus/services/fasel_http.dart' show isFaselGateway;
import 'package:fasel_plus/services/mirror_http_policy.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../core/utils/app_logger.dart';
import 'hidden_webview_js.dart';
import 'hidden_webview_navigation.dart';
import 'scrape_resource_policy.dart';

enum HiddenWebViewFetchStatus {
  success,
  unsupported,
  invalidUrl,
  disposed,
  startupUnavailable,
  navigationFailed,
  challenge,
  timeout,
  emptyDocument,
  invalidDocument,
  failed,
}

@immutable
class HiddenWebViewDocumentResult {
  const HiddenWebViewDocumentResult({required this.status, this.document});

  final HiddenWebViewFetchStatus status;
  final HiddenWebViewDocument? document;

  bool get isSuccess =>
      status == HiddenWebViewFetchStatus.success && document != null;
}

@immutable
class HiddenWebViewDocument {
  const HiddenWebViewDocument({
    required this.html,
    required this.url,
    required this.userAgent,
    required this.cookie,
  });

  final String html;
  final Uri url;
  final String userAgent;
  final String cookie;
}

/// Headless WebView bridge used to clear Cloudflare's JS challenge and read the
/// rendered DOM / cookies of protected pages.
///
/// **Windows** is the primary target: the bridge uses
/// `flutter_inappwebview`'s native `HeadlessInAppWebView`, which is implemented
/// on Windows through a real (but hidden) WebView2 window. Because the page is
/// hosted by the plugin itself, no platform view is added to the Flutter tree,
/// so `buildHost()` returns a zero-size, non-interactive placeholder that only
/// triggers warm-up. This avoids the usual "platform view does not render when
/// offstage/0x0" problem entirely.
///
/// **Android / iOS / macOS** use the same headless API. **Web / Linux** have no
/// WebView backend here; [isSupported] is `false` and every method is a no-op.
///
/// Contract:
/// - All work is serialized through one internal queue (a single WebView is
///   shared), so concurrent callers never fight over the same page.
/// - Legacy nullable APIs return `null`/`''`; [grabDocumentResult] reports typed
///   outcomes. Failures are logged through [AppLogger], not thrown to callers.
/// - Only absolute `http`/`https` URLs are accepted.
class HiddenWebViewBridge {
  HiddenWebViewBridge._();

  /// Shared singleton. Call [dispose] when the app really shuts down.
  static final HiddenWebViewBridge instance = HiddenWebViewBridge._();

  static const String _logTag = 'WebView';
  static const Duration _defaultTimeout = Duration(seconds: 30);
  static const Duration _minTimeout = Duration(seconds: 5);
  static const Duration _maxTimeout = Duration(seconds: 60);
  static const Duration _startupTimeout = Duration(seconds: 25);
  static const Duration _callTimeout = Duration(seconds: 8);
  static const Duration _pollInterval = Duration(milliseconds: 350);
  static const Size _viewport = Size(1280, 900);

  /// `true` only where this bridge has a working headless WebView backend.
  ///
  /// Linux and web are reported as unsupported even though
  /// `flutter_inappwebview` compiles there, because neither has a usable
  /// headless backend in this setup.
  /// Apple platforms, where WKWebView reports a mobile user agent unless told
  /// otherwise.
  static bool get _isApplePlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);
  static bool get isSupported {
    if (kIsWeb) {
      return false;
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.windows:
      case TargetPlatform.android:
      case TargetPlatform.iOS:
      case TargetPlatform.macOS:
        return true;
      default:
        return false;
    }
  }

  HeadlessInAppWebView? _headlessWebView;
  InAppWebViewController? _controller;

  /// Tail of the internal mutex. Every native interaction is chained here so
  /// only one caller can drive the shared WebView at a time.
  Future<void> _queueTail = Future<void>.value();

  /// Hosts for which a page has already been loaded and (if needed) a
  /// Cloudflare challenge has been observed to clear.
  final Set<String> _settledHosts = <String>{};

  bool _disposed = false;
  bool _warmUpStarted = false;

  /// Mounts the invisible host and starts the headless WebView.
  ///
  /// Place the returned widget anywhere in the tree (e.g. in a `Stack` above
  /// the app shell). It is zero-sized, ignores pointers and is excluded from
  /// semantics; there is deliberately no platform view here.
  ///
  /// Calling this at startup is optional but recommended: it means the WebView2
  /// environment/browser process is already warm when the first real request
  /// arrives. Calling it more than once is safe.
  Widget buildHost() {
    if (!isSupported) {
      return const SizedBox.shrink();
    }
    return _HiddenWebViewHost(onMounted: _warmUp);
  }

  /// Loads [url], waits for the Cloudflare challenge to clear, and returns the
  /// rendered `document.documentElement.outerHTML`.
  ///
  /// [referer] is applied to the top-level navigation only (via CDP
  /// `Page.navigate`), which is what mirror/CDN pages usually expect. Returns
  /// `null` on unsupported platform, bad URL, timeout, navigation error or
  /// empty document.
  Future<String?> grabHtml(
    String url, {
    String? referer,
    Duration timeout = _defaultTimeout,
  }) async =>
      (await grabDocument(url, referer: referer, timeout: timeout))?.html;

  /// Captures URL, HTML, effective UA and cookies under one navigation lock.
  /// Recovery must not combine cookies from one page with another page's UA.
  /// This nullable compatibility API is retained for existing callers.
  Future<HiddenWebViewDocument?> grabDocument(
    String url, {
    String? referer,
    Duration timeout = _defaultTimeout,
    bool includeCookies = false,
    bool requireContentHost = false,
  }) async => (await grabDocumentResult(
    url,
    referer: referer,
    timeout: timeout,
    includeCookies: includeCookies,
    requireContentHost: requireContentHost,
  )).document;

  /// Typed variant for callers that need to distinguish browser failures.
  Future<HiddenWebViewDocumentResult> grabDocumentResult(
    String url, {
    String? referer,
    Duration timeout = _defaultTimeout,
    bool includeCookies = false,
    bool requireContentHost = false,
  }) async {
    if (!isSupported) {
      return const HiddenWebViewDocumentResult(
        status: HiddenWebViewFetchStatus.unsupported,
      );
    }
    if (_disposed) {
      return const HiddenWebViewDocumentResult(
        status: HiddenWebViewFetchStatus.disposed,
      );
    }
    final uri = Uri.tryParse(url);
    if (!isHttpOrHttpsUri(uri)) {
      return const HiddenWebViewDocumentResult(
        status: HiddenWebViewFetchStatus.invalidUrl,
      );
    }
    final requestedUri = uri!;

    final budget = _clampTimeout(timeout);
    try {
      return await _serialized<HiddenWebViewDocumentResult>(() async {
        final deadline = DateTime.now().add(budget);
        final controller = await _ensureHeadless();
        if (controller == null) {
          return const HiddenWebViewDocumentResult(
            status: HiddenWebViewFetchStatus.startupUnavailable,
          );
        }
        final navigation = await _navigateAndWaitDetailed(
          controller,
          url,
          referer: referer,
          deadline: deadline,
          requireContentHost:
              requireContentHost || isFaselGateway(requestedUri.host),
        );
        if (navigation.status != _PageNavigationStatus.ready) {
          return HiddenWebViewDocumentResult(
            status: switch (navigation.status) {
              _PageNavigationStatus.invalidUrl =>
                HiddenWebViewFetchStatus.invalidUrl,
              _PageNavigationStatus.disposed =>
                HiddenWebViewFetchStatus.disposed,
              _PageNavigationStatus.navigationFailed =>
                HiddenWebViewFetchStatus.navigationFailed,
              _PageNavigationStatus.challenge =>
                HiddenWebViewFetchStatus.challenge,
              _PageNavigationStatus.timeout => HiddenWebViewFetchStatus.timeout,
              _PageNavigationStatus.ready => HiddenWebViewFetchStatus.failed,
            },
          );
        }
        final probe = navigation.probe!;
        _rememberSettled(probe.url);
        // Clear the promotional dialog first: it covers the episode page and
        // would otherwise be captured as part of the document.
        await _dismissModals(controller, deadline);
        final rawDocument = await _evaluate(
          controller,
          'JSON.stringify({html: document.documentElement ? '
          'document.documentElement.outerHTML : "", '
          'url: location.href, userAgent: navigator.userAgent})',
          _cap(deadline, const Duration(seconds: 8)),
        );
        final decoded = _decodeJsonValue(rawDocument);
        if (decoded is Map) {
          final outerHtml = _stringValue(decoded['html']);
          final finalUrl = Uri.tryParse(_stringValue(decoded['url']));
          final agent = _stringValue(decoded['userAgent']).trim();
          if (outerHtml.isNotEmpty &&
              finalUrl != null &&
              isHttpOrHttpsUri(finalUrl) &&
              mirrorChallengePage(200, outerHtml)) {
            return const HiddenWebViewDocumentResult(
              status: HiddenWebViewFetchStatus.challenge,
            );
          }
          if (outerHtml.isNotEmpty &&
              finalUrl != null &&
              isHttpOrHttpsUri(finalUrl) &&
              (!requireContentHost ||
                  mirrorContentDocumentReady(finalUrl, outerHtml))) {
            final cookie = includeCookies
                ? await _readCookieHeader(controller, finalUrl)
                : '';
            return HiddenWebViewDocumentResult(
              status: HiddenWebViewFetchStatus.success,
              document: HiddenWebViewDocument(
                html: outerHtml,
                url: finalUrl,
                userAgent: agent,
                cookie: cookie,
              ),
            );
          }
          if (outerHtml.isNotEmpty) {
            return const HiddenWebViewDocumentResult(
              status: HiddenWebViewFetchStatus.invalidDocument,
            );
          }
        }
        AppLogger.warning(
          _logTag,
          'grabDocumentResult: rendered document was empty for "$url".',
        );
        return const HiddenWebViewDocumentResult(
          status: HiddenWebViewFetchStatus.emptyDocument,
        );
      }).timeout(
        budget + const Duration(seconds: 3),
        onTimeout: () {
          AppLogger.warning(
            _logTag,
            'grabDocumentResult hard timeout after ${budget.inSeconds}s: $url',
          );
          return const HiddenWebViewDocumentResult(
            status: HiddenWebViewFetchStatus.timeout,
          );
        },
      );
    } catch (error, stack) {
      AppLogger.error(
        _logTag,
        'grabDocumentResult failed for $url',
        error,
        stack,
      );
      return const HiddenWebViewDocumentResult(
        status: HiddenWebViewFetchStatus.failed,
      );
    }
  }

  /// Loads a mirror `/video_player` page and returns `{label: data-url}` from
  /// every rendered `<button class="hd_btn">`.
  ///
  /// Returns `null` if the page never exposes any quality button before the
  /// timeout (or on any other failure). Duplicate labels keep the last URL.
  Future<Map<String, String>?> grabQualityButtons(
    String url, {
    Duration timeout = _defaultTimeout,
  }) async {
    if (!isSupported || _disposed) {
      AppLogger.info(
        _logTag,
        'grabQualityButtons skipped: unsupported platform or disposed.',
      );
      return null;
    }
    final budget = _clampTimeout(timeout);
    try {
      final buttons =
          await _serialized<Map<String, String>?>(() async {
            final deadline = DateTime.now().add(budget);
            final controller = await _ensureHeadless();
            if (controller == null) {
              return null;
            }
            final probe = await _navigateAndWait(
              controller,
              url,
              deadline: deadline,
              requireQualityButtons: true,
              requireContentHost: isFaselGateway(Uri.tryParse(url)?.host ?? ''),
            );
            if (probe == null) {
              return null;
            }
            _rememberSettled(probe.url);
            // The site covers the player with a subscription dialog on load; it must
            // go before the quality buttons can be read reliably.
            await _dismissModals(controller, deadline);
            final raw = await _evaluate(
              controller,
              hiddenWebViewQualityButtonsJs,
              _cap(deadline, const Duration(seconds: 8)),
            );
            final decoded = _decodeJsonValue(raw);
            if (decoded is! List) {
              AppLogger.warning(
                _logTag,
                'grabQualityButtons: unexpected JS result type.',
              );
              return null;
            }
            final result = <String, String>{};
            for (final item in decoded) {
              if (item is! List || item.length < 2) {
                continue;
              }
              final label = _stringValue(item[0]).trim();
              final value = _stringValue(item[1]).trim();
              if (value.isEmpty) {
                continue;
              }
              result[label.isEmpty ? value : label] = value;
            }
            if (result.isEmpty) {
              AppLogger.warning(
                _logTag,
                'grabQualityButtons: no usable buttons on "$url".',
              );
              return null;
            }
            AppLogger.info(
              _logTag,
              'grabQualityButtons ok: ${result.length} buttons from "${probe.url}".',
            );
            return result;
          }).timeout(
            budget + const Duration(seconds: 3),
            onTimeout: () {
              AppLogger.warning(
                _logTag,
                'grabQualityButtons hard timeout after ${budget.inSeconds}s: $url',
              );
              return null;
            },
          );
      return buttons;
    } catch (error, stack) {
      AppLogger.error(
        _logTag,
        'grabQualityButtons failed for $url',
        error,
        stack,
      );
      return null;
    }
  }

  /// Returns the request `Cookie` header (`name=value; ...`) for [url]'s host.
  ///
  /// If the host has not been settled yet, the page is loaded first so
  /// Cloudflare can issue its clearance cookie. Cookies are read through CDP
  /// `Network.getCookies` (includes HttpOnly, unlike `document.cookie`), with a
  /// `CookieManager` fallback and a JS fallback. Returns `''` on any failure.
  Future<String> cookieHeader(String url) async {
    if (!isSupported || _disposed) {
      return '';
    }
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) {
      AppLogger.warning(_logTag, 'cookieHeader: invalid URL "$url".');
      return '';
    }
    try {
      final header =
          await _serialized<String>(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 30));
            final controller = await _ensureHeadless();
            if (controller == null) {
              return '';
            }
            if (!_settledHosts.contains(uri.host)) {
              final probe = await _navigateAndWait(
                controller,
                url,
                deadline: deadline,
              );
              if (probe != null) {
                _rememberSettled(probe.url);
              }
            }
            return _readCookieHeader(controller, uri);
          }).timeout(
            const Duration(seconds: 35),
            onTimeout: () {
              AppLogger.warning(_logTag, 'cookieHeader hard timeout: $url');
              return '';
            },
          );
      return header;
    } catch (error, stack) {
      AppLogger.error(_logTag, 'cookieHeader failed for $url', error, stack);
      return '';
    }
  }

  /// Tears the headless WebView down. Safe to call more than once.
  ///
  /// Pending/native calls are abandoned after a short grace period; public
  /// methods return `null`/`''` once the bridge is disposed.
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _settledHosts.clear();
    final headless = _headlessWebView;
    _headlessWebView = null;
    _controller = null;
    if (headless == null) {
      return;
    }
    unawaited(() async {
      try {
        await headless.dispose().timeout(const Duration(seconds: 5));
        AppLogger.info(_logTag, 'Headless WebView disposed.');
      } catch (error) {
        AppLogger.warning(_logTag, 'Headless WebView dispose failed: $error');
      }
    }());
  }

  // ---------------------------------------------------------------------------
  // Internal plumbing
  // ---------------------------------------------------------------------------

  /// FIFO mutex: callers are queued in invocation order.
  Future<T> _serialized<T>(Future<T> Function() action) {
    final previous = _queueTail;
    final gate = Completer<void>();
    _queueTail = gate.future;
    return () async {
      await previous;
      try {
        return await action();
      } finally {
        gate.complete();
      }
    }();
  }

  Future<InAppWebViewController?> _ensureHeadless() async {
    if (!isSupported || _disposed) {
      return null;
    }
    final existing = _controller;
    if (existing != null && (_headlessWebView?.isRunning() ?? false)) {
      return existing;
    }
    await _teardownHeadless();

    final headless = HeadlessInAppWebView(
      initialSize: _viewport,
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        supportZoom: false,
        disableContextMenu: true,
        allowFileAccess: false,
        // Apple platforms only: force the desktop layout and the same user agent
        // the HTTP client sends.
        //
        // Cloudflare binds its clearance cookie to IP + User-Agent, so a WebView
        // that identifies as an iPhone while the HTTP client claims to be Mac
        // Safari solves a challenge it can never hand back — the exact reason
        // stream resolution failed on a real device while the desktop build
        // worked. Windows keeps its default: WebView2's Edge UA is what the host
        // already accepts there.
        userAgent: _isApplePlatform ? BaseService.userAgent : null,
        preferredContentMode: _isApplePlatform
            ? UserPreferredContentMode.DESKTOP
            : UserPreferredContentMode.RECOMMENDED,
        // Native content blockers cover iOS/macOS/Android. WebView2 does not
        // implement ContentBlockerActionType.BLOCK, so Windows uses the request
        // interceptor below with the same conservative asset policy.
        contentBlockers: defaultTargetPlatform == TargetPlatform.windows
            ? []
            : [
                ContentBlocker(
                  trigger: ContentBlockerTrigger(
                    urlFilter: '.*',
                    resourceType: const [
                      ContentBlockerTriggerResourceType.STYLE_SHEET,
                      ContentBlockerTriggerResourceType.IMAGE,
                      ContentBlockerTriggerResourceType.FONT,
                      ContentBlockerTriggerResourceType.MEDIA,
                      ContentBlockerTriggerResourceType.SVG_DOCUMENT,
                    ],
                  ),
                  action: ContentBlockerAction(
                    type: ContentBlockerActionType.BLOCK,
                  ),
                ),
              ],
      ),
      shouldInterceptRequest: defaultTargetPlatform == TargetPlatform.windows
          ? (_, request) async {
              if (!ScrapeResourcePolicy.shouldBlockWindowsRequest(
                request.url.toString(),
                headers: request.headers,
              )) {
                return null;
              }
              return WebResourceResponse(
                contentType: 'text/plain',
                data: Uint8List(0),
                statusCode: 204,
                reasonPhrase: 'No Content',
                headers: const {'Cache-Control': 'no-store'},
              );
            }
          : null,
    );

    try {
      await headless.run().timeout(_startupTimeout);
    } on TimeoutException {
      AppLogger.error(
        _logTag,
        'Headless WebView start timed out after ${_startupTimeout.inSeconds}s '
        '(WebView2 runtime missing or first-run initialization blocked?).',
      );
      await _safeDispose(headless);
      return null;
    } catch (error, stack) {
      AppLogger.error(_logTag, 'Headless WebView start failed.', error, stack);
      await _safeDispose(headless);
      return null;
    }

    final controller = headless.webViewController;
    if (controller == null) {
      AppLogger.error(
        _logTag,
        'Headless WebView started without a controller.',
      );
      await _safeDispose(headless);
      return null;
    }
    _headlessWebView = headless;
    _controller = controller;
    AppLogger.info(
      _logTag,
      'Headless WebView ready (hidden, ${_viewport.width.toInt()}x${_viewport.height.toInt()}).',
    );
    return controller;
  }

  Future<void> _teardownHeadless() async {
    final headless = _headlessWebView;
    _headlessWebView = null;
    _controller = null;
    if (headless == null) {
      return;
    }
    await _safeDispose(headless);
  }

  Future<void> _safeDispose(HeadlessInAppWebView headless) async {
    try {
      await headless.dispose().timeout(const Duration(seconds: 5));
    } catch (error) {
      AppLogger.warning(
        _logTag,
        'Could not dispose headless WebView cleanly: $error',
      );
    }
  }

  /// Compatibility wrapper for quality-button and cookie callers.
  Future<_PageProbe?> _navigateAndWait(
    InAppWebViewController controller,
    String url, {
    String? referer,
    required DateTime deadline,
    bool requireQualityButtons = false,
    bool requireContentHost = false,
  }) async => (await _navigateAndWaitDetailed(
    controller,
    url,
    referer: referer,
    deadline: deadline,
    requireQualityButtons: requireQualityButtons,
    requireContentHost: requireContentHost,
  )).probe;

  /// Navigates to [url] and retains the failure class for typed callers.
  Future<_PageNavigationResult> _navigateAndWaitDetailed(
    InAppWebViewController controller,
    String url, {
    String? referer,
    required DateTime deadline,
    bool requireQualityButtons = false,
    bool requireContentHost = false,
  }) async {
    final uri = Uri.tryParse(url);
    if (!isHttpOrHttpsUri(uri)) {
      AppLogger.warning(
        _logTag,
        'Rejected URL (absolute http/https only): "$url".',
      );
      return const _PageNavigationResult(
        status: _PageNavigationStatus.invalidUrl,
      );
    }
    if (_disposed) {
      return const _PageNavigationResult(
        status: _PageNavigationStatus.disposed,
      );
    }

    final startedAt = DateTime.now();
    final previousUrl = await _currentUrl(controller, deadline);
    // Token in the old document; the new document will not have it. This is a
    // reliable "navigation really happened" signal even when the same URL is
    // loaded twice (unlike comparing location.href).
    final navToken = 'hwv-${DateTime.now().microsecondsSinceEpoch}';
    await _evaluate(
      controller,
      'window.__hwv_nav_token = ${jsonEncode(navToken)}; true',
      _cap(deadline, const Duration(seconds: 2)),
    );

    final loadStatus = await _load(controller, url, referer, deadline);
    if (loadStatus != _PageLoadStatus.success) {
      return _PageNavigationResult(
        status: loadStatus == _PageLoadStatus.timeout
            ? _PageNavigationStatus.timeout
            : _PageNavigationStatus.navigationFailed,
      );
    }

    var navigated = false;
    _PageProbe? lastProbe;
    while (!_disposed && DateTime.now().isBefore(deadline)) {
      final raw = await _evaluate(
        controller,
        hiddenWebViewProbeJs,
        _cap(deadline, const Duration(seconds: 6)),
      );
      final probe = _PageProbe.tryParse(raw);
      if (probe != null) {
        lastProbe = probe;
        if (!navigated) {
          if (probe.navToken != navToken) {
            navigated = true;
          } else if (previousUrl != null &&
              probe.url.isNotEmpty &&
              probe.url != previousUrl.toString()) {
            navigated = true;
          }
        }
        if (navigated && !probe.isChallenge) {
          final landed = Uri.tryParse(probe.url);
          // WebView2 can report a completed, ready document after a network
          // failure, but location is then chrome-error://chromewebdata/. Do
          // not classify that internal page as a successfully settled source.
          if (landed != null &&
              landed.scheme.toLowerCase() != 'about' &&
              !isHttpOrHttpsUri(landed)) {
            AppLogger.warning(
              _logTag,
              'Navigation ended on a browser-internal page '
              '(scheme=${landed.scheme}); rejecting it.',
            );
            return const _PageNavigationResult(
              status: _PageNavigationStatus.navigationFailed,
            );
          }
          // A gateway document is not the library even when it finished
          // loading: its navigation is what redirected, and its own buttons do
          // not fetch cards. Keep polling until the final host answers.
          final onContentHost =
              !requireContentHost ||
              (landed != null &&
                  landed.scheme == 'https' &&
                  !isFaselGateway(landed.host));
          final settled = requireQualityButtons
              ? onContentHost && probe.hdButtons > 0
              : onContentHost && (probe.ready || probe.hdButtons > 0);
          if (settled) {
            final elapsed = DateTime.now().difference(startedAt).inMilliseconds;
            AppLogger.info(
              _logTag,
              'Page settled in ${elapsed}ms: ${probe.describe()}',
            );
            return _PageNavigationResult(
              status: _PageNavigationStatus.ready,
              probe: probe,
            );
          }
        }
      }
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= _pollInterval) {
        break;
      }
      await Future<void>.delayed(_pollInterval);
    }

    if (!_disposed) {
      AppLogger.warning(
        _logTag,
        'Timed out waiting for challenge/page: "$url" '
        '(last: ${lastProbe?.describe() ?? 'no probe result'}).',
      );
    }
    final status = _disposed
        ? _PageNavigationStatus.disposed
        : lastProbe?.isChallenge == true
        ? _PageNavigationStatus.challenge
        : _PageNavigationStatus.timeout;
    return _PageNavigationResult(status: status);
  }

  Future<_PageLoadStatus> _load(
    InAppWebViewController controller,
    String url,
    String? referer,
    DateTime deadline,
  ) async {
    final duration = _cap(deadline, _callTimeout);
    final trimmedReferer = referer?.trim() ?? '';
    if (trimmedReferer.isNotEmpty) {
      final refererUri = Uri.tryParse(trimmedReferer);
      if (refererUri != null && refererUri.hasScheme) {
        final outcome = await runHiddenWebViewCommand<dynamic>(
          command: () => controller.callDevToolsProtocolMethod(
            methodName: 'Page.navigate',
            parameters: <String, dynamic>{
              'url': url,
              'referrer': trimmedReferer,
            },
          ),
          timeout: duration,
          isRejected: (value) => value is Map && value['errorText'] != null,
        );
        if (outcome.status == HiddenWebViewCommandStatus.rejected) {
          final errorText = (outcome.value as Map?)?['errorText'];
          AppLogger.warning(
            _logTag,
            'Page.navigate rejected "$url": $errorText',
          );
        } else if (outcome.status == HiddenWebViewCommandStatus.timeout) {
          AppLogger.warning(_logTag, 'Navigation call timed out for "$url".');
        } else if (outcome.status == HiddenWebViewCommandStatus.failed) {
          AppLogger.error(
            _logTag,
            'Navigation failed for "$url"',
            outcome.error,
            outcome.stackTrace ?? StackTrace.current,
          );
        }
        return _pageLoadStatus(outcome.status);
      }
      AppLogger.warning(_logTag, 'Ignoring invalid referer "$trimmedReferer".');
    }

    final outcome = await runHiddenWebViewCommand<void>(
      command: () =>
          controller.loadUrl(urlRequest: URLRequest(url: WebUri(url))),
      timeout: duration,
    );
    if (outcome.status == HiddenWebViewCommandStatus.timeout) {
      AppLogger.warning(_logTag, 'Navigation call timed out for "$url".');
    } else if (outcome.status == HiddenWebViewCommandStatus.failed) {
      AppLogger.error(
        _logTag,
        'Navigation failed for "$url"',
        outcome.error,
        outcome.stackTrace ?? StackTrace.current,
      );
    }
    return _pageLoadStatus(outcome.status);
  }

  static _PageLoadStatus _pageLoadStatus(HiddenWebViewCommandStatus status) =>
      switch (status) {
        HiddenWebViewCommandStatus.success => _PageLoadStatus.success,
        HiddenWebViewCommandStatus.rejected => _PageLoadStatus.rejected,
        HiddenWebViewCommandStatus.timeout => _PageLoadStatus.timeout,
        HiddenWebViewCommandStatus.failed => _PageLoadStatus.failed,
      };

  Future<WebUri?> _currentUrl(
    InAppWebViewController controller,
    DateTime deadline,
  ) async {
    try {
      return await controller.getUrl().timeout(
        _cap(deadline, const Duration(seconds: 3)),
      );
    } catch (_) {
      // Expected while the WebView is between documents.
      return null;
    }
  }

  Future<dynamic> _evaluate(
    InAppWebViewController controller,
    String source,
    Duration timeout,
  ) async {
    try {
      return await controller
          .evaluateJavascript(source: source)
          .timeout(timeout);
    } catch (_) {
      // Evaluation fails transiently while a document is being replaced; the
      // caller's poll loop retries. Timeouts also land here by design.
      return null;
    }
  }

  Future<String> _readCookieHeader(
    InAppWebViewController controller,
    Uri uri,
  ) async {
    final cookies = await _cookiesViaCdp(controller, uri);
    if (cookies.isNotEmpty) {
      final header = _joinCookies(cookies);
      AppLogger.info(
        _logTag,
        'cookieHeader: ${cookies.length} cookies via CDP for ${uri.host}.',
      );
      return header;
    }

    try {
      final list = await CookieManager.instance()
          .getCookies(url: WebUri(uri.toString()))
          .timeout(const Duration(seconds: 6));
      final fallback = <_CookiePair>[];
      for (final cookie in list) {
        final name = cookie.name;
        if (name.isEmpty) {
          continue;
        }
        fallback.add(_CookiePair(name, cookie.value ?? ''));
      }
      if (fallback.isNotEmpty) {
        AppLogger.info(
          _logTag,
          'cookieHeader: ${fallback.length} cookies via CookieManager for ${uri.host}.',
        );
        return _joinCookiePairs(fallback);
      }
    } catch (error) {
      AppLogger.warning(_logTag, 'CookieManager fallback failed: $error');
    }

    // Last resort: document.cookie for the current document. It excludes
    // HttpOnly cookies (notably cf_clearance on many sites), hence the order.
    final currentUrl = await _currentUrl(
      controller,
      DateTime.now().add(const Duration(seconds: 3)),
    );
    if (currentUrl != null && currentUrl.host == uri.host) {
      final raw = await _evaluate(
        controller,
        'JSON.stringify(document.cookie || "")',
        const Duration(seconds: 4),
      );
      final value = _stringValue(_decodeJsonValue(raw));
      if (value.isNotEmpty) {
        AppLogger.info(
          _logTag,
          'cookieHeader: using document.cookie fallback for ${uri.host}.',
        );
        return value;
      }
    }

    AppLogger.warning(
      _logTag,
      'cookieHeader: no cookies found for ${uri.host}.',
    );
    return '';
  }

  Future<List<_CookiePair>> _cookiesViaCdp(
    InAppWebViewController controller,
    Uri uri,
  ) async {
    var cookies = await _requestCdpCookies(
      controller,
      methodName: 'Network.getCookies',
      parameters: <String, dynamic>{
        'urls': <String>[uri.toString()],
      },
    );
    if (cookies.isEmpty) {
      // getAllCookies is a broader fallback (e.g. if the URL query confuses
      // getCookies); domain filtering below keeps the header host-scoped.
      cookies = await _requestCdpCookies(
        controller,
        methodName: 'Network.getAllCookies',
        parameters: null,
      );
    }
    return cookies
        .where((cookie) => _cookieDomainMatches(uri.host, cookie.domain))
        .toList(growable: false);
  }

  Future<List<_CookiePair>> _requestCdpCookies(
    InAppWebViewController controller, {
    required String methodName,
    Map<String, dynamic>? parameters,
  }) async {
    try {
      final raw = await controller
          .callDevToolsProtocolMethod(
            methodName: methodName,
            parameters: parameters,
          )
          .timeout(const Duration(seconds: 8));
      return _parseCdpCookies(raw);
    } catch (error) {
      AppLogger.warning(_logTag, '$methodName failed: $error');
      return const <_CookiePair>[];
    }
  }

  List<_CookiePair> _parseCdpCookies(Object? raw) {
    final decoded = _decodeJsonValue(raw);
    if (decoded is! Map) {
      return const <_CookiePair>[];
    }
    final list = decoded['cookies'];
    if (list is! List) {
      return const <_CookiePair>[];
    }
    final result = <_CookiePair>[];
    for (final item in list) {
      if (item is! Map) {
        continue;
      }
      final name = item['name'];
      final value = item['value'];
      final domain = item['domain'];
      if (name is! String || name.isEmpty) {
        continue;
      }
      result.add(
        _CookiePair(
          name,
          value is String ? value : '',
          domain is String ? domain : '',
        ),
      );
    }
    return result;
  }

  String _joinCookies(List<_CookiePair> cookies) => _joinCookiePairs(cookies);

  String _joinCookiePairs(List<_CookiePair> cookies) {
    final seen = <String>{};
    final parts = <String>[];
    for (final cookie in cookies) {
      if (!seen.add(cookie.name)) {
        continue;
      }
      parts.add('${cookie.name}=${cookie.value}');
    }
    return parts.join('; ');
  }

  bool _cookieDomainMatches(String host, String cookieDomain) {
    var domain = cookieDomain;
    if (domain.startsWith('.')) {
      domain = domain.substring(1);
    }
    if (domain.isEmpty) {
      return true;
    }
    return host == domain || host.endsWith('.$domain');
  }

  void _rememberSettled(String url) {
    final uri = Uri.tryParse(url);
    if (isHttpOrHttpsUri(uri)) {
      _settledHosts.add(uri!.host);
    }
  }

  static Duration _clampTimeout(Duration timeout) {
    if (timeout < _minTimeout) {
      return _minTimeout;
    }
    if (timeout > _maxTimeout) {
      return _maxTimeout;
    }
    return timeout;
  }

  /// Bounds one native call both by the operation deadline and a per-call cap.
  static Duration _cap(DateTime deadline, Duration cap) {
    final remaining = deadline.difference(DateTime.now());
    if (remaining <= Duration.zero) {
      return const Duration(milliseconds: 500);
    }
    return remaining < cap ? remaining : cap;
  }

  static Object? _decodeJsonValue(Object? raw) {
    if (raw is! String) {
      return raw;
    }
    if (raw.isEmpty) {
      return null;
    }
    try {
      return jsonDecode(raw);
    } catch (_) {
      return raw;
    }
  }

  static String _stringValue(Object? value) {
    if (value == null) {
      return '';
    }
    return value is String ? value : '$value';
  }

  /// Clears the site's promotional dialog from the rendered page.
  ///
  /// Best-effort: it runs after the page settles and before anything is read, so
  /// a missing button or a JS error costs nothing. Verified live that the
  /// subscription dialog is present on every episode page before the player
  /// markup appears.
  Future<void> _dismissModals(
    InAppWebViewController controller,
    DateTime deadline,
  ) async {
    try {
      await _evaluate(
        controller,
        hiddenWebViewDismissModalsJs,
        _cap(deadline, const Duration(seconds: 3)),
      );
    } catch (_) {
      // Dismissal is optional; never fail a resolution over it.
    }
  }

  void _warmUp() {
    if (!isSupported || _disposed || _warmUpStarted) {
      return;
    }
    _warmUpStarted = true;
    unawaited(
      _serialized<void>(() async {
        try {
          final controller = await _ensureHeadless();
          if (controller != null) {
            AppLogger.info(
              _logTag,
              'Warm-up complete (${defaultTargetPlatform.name}).',
            );
          }
        } catch (error) {
          AppLogger.warning(_logTag, 'Warm-up failed: $error');
        }
      }),
    );
  }
}

/// Zero-size host used only to hook the first frame and start warm-up.
///
/// The headless WebView owns a hidden native window, so there is no platform
/// view to size or keep visible. Keeping this widget in the tree is harmless
/// and lets the app call `buildHost()` once at startup.
class _HiddenWebViewHost extends StatefulWidget {
  const _HiddenWebViewHost({required this.onMounted});

  final VoidCallback onMounted;

  @override
  State<_HiddenWebViewHost> createState() => _HiddenWebViewHostState();
}

class _HiddenWebViewHostState extends State<_HiddenWebViewHost> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.onMounted();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return const ExcludeSemantics(
      child: IgnorePointer(child: SizedBox.shrink()),
    );
  }
}

enum _PageLoadStatus { success, rejected, timeout, failed }

enum _PageNavigationStatus {
  ready,
  invalidUrl,
  disposed,
  navigationFailed,
  challenge,
  timeout,
}

@immutable
class _PageNavigationResult {
  const _PageNavigationResult({required this.status, this.probe});

  final _PageNavigationStatus status;
  final _PageProbe? probe;
}

@immutable
class _PageProbe {
  const _PageProbe({
    required this.url,
    required this.title,
    required this.ready,
    required this.isChallenge,
    required this.hdButtons,
    required this.navToken,
  });

  final String url;
  final String title;
  final bool ready;
  final bool isChallenge;
  final int hdButtons;
  final String navToken;

  static _PageProbe? tryParse(Object? raw) {
    final decoded = _decode(raw);
    if (decoded is! Map) {
      return null;
    }
    final title = _asString(decoded['t']);
    final hdRaw = decoded['h'];
    final hdButtons = hdRaw is int
        ? hdRaw
        : int.tryParse(_asString(hdRaw)) ?? 0;
    return _PageProbe(
      url: _asString(decoded['u']),
      title: title,
      ready: decoded['r'] == true,
      isChallenge:
          decoded['c'] == true || _challengeTitlePattern.hasMatch(title),
      hdButtons: hdButtons,
      navToken: _asString(decoded['n']),
    );
  }

  String describe() {
    final shortTitle = title.length > 80 ? '${title.substring(0, 80)}…' : title;
    return 'title="$shortTitle" url="$url" ready=$ready '
        'challenge=$isChallenge hd=$hdButtons';
  }

  static Object? _decode(Object? raw) {
    if (raw is! String) {
      return raw;
    }
    if (raw.isEmpty) {
      return null;
    }
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  static String _asString(Object? value) {
    if (value == null) {
      return '';
    }
    return value is String ? value : '$value';
  }
}

@immutable
class _CookiePair {
  const _CookiePair(this.name, this.value, [this.domain = '']);

  final String name;
  final String value;
  final String domain;
}

final RegExp _challengeTitlePattern = RegExp(
  r'just a moment|attention required|checking your browser|verify you are human|'
  r'enable javascript and cookies|one more step|security verification|ddos protection|'
  // The mirror fronts some responses with its own wait page instead of
  // Cloudflare's. It carries no cf_* markers, so the title is the only signal —
  // without this it was parsed as content and produced an empty result.
  r'لحظة|جاري التحقق|جارٍ التحقق|يتم التحقق|انتظر قليلا|انتظر قليلاً|تحقق من أنك',
  caseSensitive: false,
);
