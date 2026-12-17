import Flutter
import UIKit

/// Uses Flutter's scene-aware lifecycle on iOS 13+.
///
/// Keeping this delegate in the Runner target prevents newer iOS releases from
/// treating the legacy UIApplication-only lifecycle as an invalid launch path.
class SceneDelegate: FlutterSceneDelegate {
}
