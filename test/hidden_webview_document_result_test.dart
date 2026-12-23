import 'package:fasel_plus/services/hidden_webview/hidden_webview_bridge.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  test(
    'reports unsupported platform without invoking native WebView',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;

      final result = await HiddenWebViewBridge.instance.grabDocumentResult(
        'https://mirror.example/search',
      );

      expect(result.status, HiddenWebViewFetchStatus.unsupported);
      expect(result.document, isNull);
    },
  );

  test('rejects non-http URL with a typed status before navigation', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;

    final result = await HiddenWebViewBridge.instance.grabDocumentResult(
      'javascript:alert(1)',
    );

    expect(result.status, HiddenWebViewFetchStatus.invalidUrl);
    expect(result.document, isNull);
  });

  test('success requires a captured document', () {
    const missingDocument = HiddenWebViewDocumentResult(
      status: HiddenWebViewFetchStatus.success,
    );

    expect(missingDocument.isSuccess, isFalse);
  });
}
