import AVFoundation
import AVKit
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    configureAudioSessionForExternalPlayback()
    GeneratedPluginRegistrant.register(with: self)
    if let registrar = self.registrar(forPlugin: "MJTVAirPlayRoutePicker") {
      registrar.register(AirPlayRoutePickerFactory(), withId: "mj_tv/airplay_route_picker")
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private func configureAudioSessionForExternalPlayback() {
    let session = AVAudioSession.sharedInstance()
    do {
      try session.setCategory(
        .playback,
        mode: .moviePlayback,
        options: [.allowAirPlay, .allowBluetoothA2DP]
      )
      try session.setActive(true)
    } catch {
      NSLog("[MJ TV] Could not configure external playback audio session: %@", "\(error)")
    }
  }
}

/// The system route picker controls the same output route used by AVPlayer.
/// Do not create a second AVPlayer here: the Flutter video_player plugin owns it.
private final class AirPlayRoutePickerFactory: NSObject, FlutterPlatformViewFactory {
  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64,
              arguments args: Any?) -> FlutterPlatformView {
    AirPlayRoutePicker(frame: frame)
  }
}

private final class AirPlayRoutePicker: NSObject, FlutterPlatformView {
  private let routeView: AVRoutePickerView

  init(frame: CGRect) {
    routeView = AVRoutePickerView(frame: frame)
    routeView.prioritizesVideoDevices = true
    routeView.tintColor = .white
    routeView.activeTintColor = UIColor(red: 0.84, green: 0.69, blue: 0.38, alpha: 1)
    routeView.backgroundColor = .clear
    super.init()
  }

  func view() -> UIView { routeView }
}
