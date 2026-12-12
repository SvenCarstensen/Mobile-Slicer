import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var mobileServices: MobileServices?
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "PlateViewport") {
      mobileServices = MobileServices(messenger: registrar.messenger(), presenter: registrar.viewController)
      registrar.register(CameraViewportFactory(messenger: registrar.messenger()), withId: "plate_studio/camera")
      registrar.register(MetalViewportFactory(messenger: registrar.messenger()), withId: "plate_studio/viewport")
      registrar.register(DeviceWebViewFactory(messenger: registrar.messenger()), withId: "plate_studio/webview")
    }
  }
}
