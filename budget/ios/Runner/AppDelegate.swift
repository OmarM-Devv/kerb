import UIKit
import Flutter
import flutter_local_notifications
import app_links

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // This is required to make any communication available in the action isolate.
    FlutterLocalNotificationsPlugin.setPluginRegistrantCallback { (registry) in
      GeneratedPluginRegistrant.register(with: registry)
    }
    
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    }

    GeneratedPluginRegistrant.register(with: self)

    // Kerb: hands Apple Pay payments queued by the "Log Apple Pay payment"
    // Shortcuts action (LogApplePayIntent.swift) to Dart. Registered before
    // the app_links early return below so it is always available.
    registerKerbApplePayChannel()
    KerbWidgetChannel.register(with: self)

    // Retrieve the link from parameters
    if let url = AppLinks.shared.getLink(launchOptions: launchOptions) {
      // We have a link, propagate it to your Flutter app or not
      AppLinks.shared.handleLink(url: url)
      return true // Returning true will stop the propagation to other packages
    }
    
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private func registerKerbApplePayChannel() {
    let messenger: FlutterBinaryMessenger
    if let registrar = self.registrar(forPlugin: "KerbApplePayChannel") {
      messenger = registrar.messenger()
    } else if let controller = window?.rootViewController as? FlutterViewController {
      messenger = controller.binaryMessenger
    } else {
      return
    }
    let channel = FlutterMethodChannel(
      name: "dev.omarm.kerb/applepay",
      binaryMessenger: messenger
    )
    // Kerb: log a payment straight away if Kerb is already running.
    KerbApplePayQueue.onQueued = { channel.invokeMethod("queued", arguments: nil) }
    channel.setMethodCallHandler { call, result in
      switch call.method {
      // Kerb: the App Intent runs in Runner and uses the same defaults.
      case "foodSnapshot":
        if let snapshot = call.arguments as? [String: Any] {
          KerbApplePayQueue.setSnapshot(snapshot)
        }
        result(nil)
      case "pending":
        result(KerbApplePayQueue.pending())
      case "clearPending":
        if let entry = call.arguments as? [String: String] {
          KerbApplePayQueue.remove(entry)
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
