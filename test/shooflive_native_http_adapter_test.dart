import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride, kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:fasel_plus/services/shooflive_native_http_adapter_stub.dart'
    if (dart.library.io) 'package:fasel_plus/services/shooflive_native_http_adapter_io.dart'
    as native_http_adapter;

void main() {
  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.macOS,
  ]) {
    test('selects the native ShoofLive adapter on ${platform.name}', () {
      final previousPlatform = debugDefaultTargetPlatformOverride;
      final dio = Dio();
      addTearDown(() {
        debugDefaultTargetPlatformOverride = previousPlatform;
        dio.close(force: true);
      });

      debugDefaultTargetPlatformOverride = platform;
      final originalAdapter = dio.httpClientAdapter;

      expect(
        native_http_adapter.configureShoofliveNativeHttpAdapter(dio),
        isTrue,
      );
      expect(dio.httpClientAdapter, isNot(same(originalAdapter)));
    }, skip: kIsWeb);
  }

  test('leaves the existing adapter unchanged on desktop platforms', () {
    final previousPlatform = debugDefaultTargetPlatformOverride;
    final dio = Dio();
    addTearDown(() {
      debugDefaultTargetPlatformOverride = previousPlatform;
      dio.close(force: true);
    });

    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final originalAdapter = dio.httpClientAdapter;

    expect(
      native_http_adapter.configureShoofliveNativeHttpAdapter(dio),
      isFalse,
    );
    expect(dio.httpClientAdapter, same(originalAdapter));
  }, skip: kIsWeb);
}
