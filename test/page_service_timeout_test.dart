import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fasel_plus/services/base_service.dart';
import 'package:fasel_plus/services/page_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _TimeoutThenSuccessAdapter implements HttpClientAdapter {
  final requestOptions = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requestOptions.add(options);
    if (requestOptions.length == 1) {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.receiveTimeout,
      );
    }
    return ResponseBody.fromString('<html>ok</html>', 200);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('catalogue HTML timeout', () {
    test('uses a longer timeout only when explicitly requested', () {
      final ordinaryHtmlOptions = BaseService.htmlPageOptions();
      final catalogueHtmlOptions = BaseService.htmlPageOptions(
        receiveTimeout: BaseService.pageHtmlReceiveTimeout,
      );

      expect(ordinaryHtmlOptions.receiveTimeout, isNull);
      expect(catalogueHtmlOptions.receiveTimeout, const Duration(seconds: 30));
    });

    test('preserves the longer timeout when retrying a page request', () async {
      await BaseService.init();
      final service = BaseService();
      final adapter = _TimeoutThenSuccessAdapter();
      service.dio.httpClientAdapter = adapter;

      final sections = await PageService().fetchShowsPageData();

      expect(sections, isEmpty);
      expect(adapter.requestOptions, hasLength(2));
      expect(
        adapter.requestOptions.map((options) => options.receiveTimeout),
        everyElement(const Duration(seconds: 30)),
      );
      expect(service.dio.options.receiveTimeout, const Duration(seconds: 15));
    });
  });
}
