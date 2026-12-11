import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Native iOS route selector. It uses the output route of the existing AVPlayer
/// rather than creating a second video controller or pretending Chromecast is
/// AirPlay. Only mount this widget on iOS.
class AirPlayRoutePicker extends StatelessWidget {
  const AirPlayRoutePicker({super.key});

  @override
  Widget build(BuildContext context) {
    return const UiKitView(
      viewType: 'mj_tv/airplay_route_picker',
      layoutDirection: TextDirection.ltr,
      creationParamsCodec: StandardMessageCodec(),
    );
  }
}
