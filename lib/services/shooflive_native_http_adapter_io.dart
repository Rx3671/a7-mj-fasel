import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:native_dio_adapter/native_dio_adapter.dart';

/// Uses URLSession on Apple and Cronet on Android; both can negotiate HTTP/3
/// when a ShoofLive worker only serves its catalogue over QUIC.
bool configureShoofliveNativeHttpAdapter(Dio dio) {
  final platform = defaultTargetPlatform;
  if (platform != TargetPlatform.android &&
      platform != TargetPlatform.iOS &&
      platform != TargetPlatform.macOS) {
    return false;
  }

  dio.httpClientAdapter = NativeAdapter(
    createFallbackAdapter: (_, _) => IOHttpClientAdapter(),
  );
  return true;
}
