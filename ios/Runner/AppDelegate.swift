import AVKit
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    if let registrar = self.registrar(forPlugin: "MJTVAirPlayRoutePicker") {
      registrar.register(AirPlayRoutePickerFactory(), withId: "mj_tv/airplay_route_picker")
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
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
