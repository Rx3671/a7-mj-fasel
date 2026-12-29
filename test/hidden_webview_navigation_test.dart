import 'dart:async';

import 'package:fasel_plus/services/hidden_webview/hidden_webview_navigation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('accepts only HTTP(S) document URLs', () {
    expect(isHttpOrHttpsUri(Uri.parse('https://shooflive.watch/')), isTrue);
    expect(
      isHttpOrHttpsUri(Uri.parse('chrome-error://chromewebdata/')),
      isFalse,
    );
    expect(isHttpOrHttpsUri(Uri.parse('about:blank')), isFalse);
  });

  test('returns success value for completed navigation command', () async {
    final outcome = await runHiddenWebViewCommand<String>(
      command: () async => 'loaded',
      timeout: const Duration(seconds: 1),
    );

    expect(outcome.status, HiddenWebViewCommandStatus.success);
    expect(outcome.value, 'loaded');
  });

  test('uses explicit rejection predicate for navigation failures', () async {
    final outcome = await runHiddenWebViewCommand<Map<String, Object?>>(
      command: () async => {'errorText': 'blocked'},
      timeout: const Duration(seconds: 1),
      isRejected: (value) => value['errorText'] != null,
    );

    expect(outcome.status, HiddenWebViewCommandStatus.rejected);
  });

  test('distinguishes a timed-out command from a rejected command', () async {
    final neverCompletes = Completer<String>();
    final outcome = await runHiddenWebViewCommand<String>(
      command: () => neverCompletes.future,
      timeout: Duration.zero,
    );

    expect(outcome.status, HiddenWebViewCommandStatus.timeout);
  });

  test('retains a typed failure for thrown platform errors', () async {
    final outcome = await runHiddenWebViewCommand<void>(
      command: () async => throw StateError('platform failed'),
      timeout: const Duration(seconds: 1),
    );

    expect(outcome.status, HiddenWebViewCommandStatus.failed);
    expect(outcome.error, isA<StateError>());
  });
}
