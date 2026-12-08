import 'package:flutter_test/flutter_test.dart';
import 'package:fasel_plus/services/home_service.dart';

void main() {
  test(
    'unavailable bridge skips authenticated metadata rather than caching login HTML',
    () async {
      var attempts = 0;
      final home = HomeService(
        ensureSession: () async {
          attempts++;
          return false;
        },
      );
      // BaseService is deliberately not initialized: a network request here
      // would throw, so this also proves the unauthenticated request is skipped.
      expect(await home.fetchHomeData(), isEmpty);
      expect(attempts, 1);
      expect(await home.fetchHomeData(), isEmpty);
      expect(
        attempts,
        2,
        reason: 'an unavailable bridge must remain retryable',
      );
    },
  );
}
