import 'package:fasel_plus/features/player/video_fit_mode.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('VideoFitMode', () {
    test('cycles original → cover → stretch → original', () {
      expect(VideoFitMode.original.next, VideoFitMode.cover);
      expect(VideoFitMode.cover.next, VideoFitMode.stretch);
      expect(VideoFitMode.stretch.next, VideoFitMode.original);
    });

    test('each mode has an Arabic label and an icon', () {
      for (final mode in VideoFitMode.values) {
        expect(mode.label.trim(), isNotEmpty);
        expect(mode.icon, isNotNull);
      }
    });

    test('the player default is the original frame', () {
      // Guards the reported bug: playback must never start cropped/stretched.
      expect(VideoFitMode.values.first, VideoFitMode.original);
    });
  });

  Widget harness(Widget child) => MaterialApp(
    home: Scaffold(
      body: Center(child: SizedBox(width: 400, height: 400, child: child)),
    ),
  );

  testWidgets('original keeps the stream aspect ratio and letterboxes', (
    tester,
  ) async {
    await tester.pumpWidget(
      harness(
        const VideoFitFrame(
          mode: VideoFitMode.original,
          aspectRatio: 4 / 3,
          child: ColoredBox(color: Colors.red),
        ),
      ),
    );
    final ratio = tester.widget<AspectRatio>(find.byType(AspectRatio));
    expect(ratio.aspectRatio, closeTo(4 / 3, 1e-9));
    expect(find.byType(FittedBox), findsNothing);
    final size = tester.getSize(find.byType(AspectRatio));
    expect(size.width, 400);
    expect(size.height, 300);
  });

  testWidgets('cover fills the surface and crops the overflow', (tester) async {
    await tester.pumpWidget(
      harness(
        const VideoFitFrame(
          mode: VideoFitMode.cover,
          aspectRatio: 16 / 9,
          child: ColoredBox(color: Colors.red),
        ),
      ),
    );
    final fitted = tester.widget<FittedBox>(find.byType(FittedBox));
    expect(fitted.fit, BoxFit.cover);
    expect(fitted.clipBehavior, Clip.hardEdge);
  });

  testWidgets('stretch fills the surface with the stream stretched', (
    tester,
  ) async {
    const target = Key('stretch-target');
    await tester.pumpWidget(
      harness(
        const VideoFitFrame(
          mode: VideoFitMode.stretch,
          aspectRatio: 16 / 9,
          child: ColoredBox(key: target, color: Colors.red),
        ),
      ),
    );
    expect(find.byType(FittedBox), findsNothing);
    expect(find.byType(AspectRatio), findsNothing);
    final sized = tester.getSize(find.byKey(target));
    expect(sized.width, 400);
    expect(sized.height, 400);
  });

  testWidgets('an unready controller ratio falls back to 16:9', (tester) async {
    await tester.pumpWidget(
      harness(
        const VideoFitFrame(
          mode: VideoFitMode.original,
          aspectRatio: 0,
          child: ColoredBox(color: Colors.red),
        ),
      ),
    );
    final ratio = tester.widget<AspectRatio>(find.byType(AspectRatio));
    expect(ratio.aspectRatio, closeTo(16 / 9, 1e-9));
  });
}
