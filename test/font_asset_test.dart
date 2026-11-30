import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('ThmanyahSans faces are bundled', () async {
    const faces = [
      'assets/fonts/thmanyah_sans/thmanyahsans-Light.otf',
      'assets/fonts/thmanyah_sans/thmanyahsans-Regular.otf',
      'assets/fonts/thmanyah_sans/thmanyahsans-Medium.otf',
      'assets/fonts/thmanyah_sans/thmanyahsans-Bold.otf',
      'assets/fonts/thmanyah_sans/thmanyahsans-Black.otf',
    ];
    for (final face in faces) {
      final data = await rootBundle.load(face);
      // ignore: avoid_print
      print('$face -> ${data.lengthInBytes} bytes');
      expect(data.lengthInBytes, greaterThan(1000), reason: face);
    }
  });
}
