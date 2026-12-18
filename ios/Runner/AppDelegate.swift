import Flutter
import UIKit
import Network

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {

  /// iOS has no API to request Local Network permission on demand - the
  /// dialog appears once, triggered by the first local-network access.
  /// Browsing any Bonjour service deterministically triggers that evaluation,
  /// so we fire it as soon as the app is active instead of mid-flow (e.g.
  /// while the user is already tapping an FTP "Test" button). The probe finds
  /// nothing by design; it exists only to make iOS show the prompt early.
  private var lnProbeBrowser: NWBrowser?

  private func triggerLocalNetworkPrompt() {
    guard lnProbeBrowser == nil else { return }
    let params = NWParameters()
    params.includePeerToPeer = true
    let browser = NWBrowser(
      for: .bonjour(type: "_dreamplayer-probe._tcp.", domain: "local."),
      using: params)
    browser.stateUpdateHandler = { [weak self] state in
      switch state {
      case .ready, .failed, .cancelled:
        self?.lnProbeBrowser?.cancel()
        self?.lnProbeBrowser = nil
      default:
        break
      }
    }
    browser.start(queue: .main)
    lnProbeBrowser = browser
    // Empty Home must not keep a live NWBrowser if the network never
    // transitions to ready/failed - that keeps the NW stack hot. Cancel
    // after 3 s when no dialog was needed (permission already decided).
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
      if self?.lnProbeBrowser === browser {
        browser.cancel()
        self?.lnProbeBrowser = nil
      }
    }
  }

  override func applicationDidBecomeActive(_ application: UIApplication) {
    super.applicationDidBecomeActive(application)
    triggerLocalNetworkPrompt()
  }

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    if let url = launchOptions?[.url] as? URL {
      IntentBridge.shared.setInitialURL(url)
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    IntentBridge.shared.handleOpenURL(url)
    return true
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "DreamPlayer") else {
      return
    }
    let messenger = registrar.messenger()
    registrar.register(
      AvPlayerViewFactory(messenger: messenger),
      withId: "dreamplayer/exo_player"
    )
    registrar.register(
      AirPlayButtonFactory(),
      withId: "dreamplayer/airplay"
    )
    // The in-app browser, one platform view per open tab (see
    // BrowserView.swift). Registered beside the two player surfaces but never
    // mounted with them: only the browser route mounts this viewType, and only
    // the selected tab (lib/models/browser_tab.dart).
    registrar.register(
      BrowserViewFactory(messenger: messenger),
      withId: "dreamplayer/browser"
    )
    FileBrowser.register(with: messenger)
    TheTvdbCredentialStore.register(with: messenger)
    IntentBridge.shared.configure(with: messenger)
    SMBBridge.register(with: messenger)
    WebDAVClient.register(with: messenger)
    FtpClient.register(with: messenger)
    JellyfinDiscovery.register(with: messenger)
    CacheCleaner.register(with: messenger)
    UpnpClient.register(with: messenger)
    MediaProbe.register(with: messenger)
    DownloadClient.register(with: messenger)
    UploadServer.shared.configure(messenger: messenger)
    IconSwitcher.configure(with: messenger)
    TrialStore.register(with: messenger)
    // Same channel as Android's MainActivity: device facts. iOS answers the
    // OS major version (the MetalFX upscale stage needs iOS 26+); isTv is
    // always false here.
    FlutterMethodChannel(name: "dreamplayer/device", binaryMessenger: messenger).setMethodCallHandler { call, result in
      switch call.method {
      case "isTv":
        result(false)
      case "osMajorVersion":
        let v = UIDevice.current.systemVersion
        result(Int(v.split(separator: ".").first ?? "0") ?? 0)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    // Engine-agnostic OS controls. `setKeepScreenOn` drives the idle timer:
    // the player screen sets it from the `dreamplayer.keepScreenOn` pref on
    // open and clears it on dispose (AvPlayerView also honors the pref at
    // open() time - this channel is for live changes and as the safe path).
    FlutterMethodChannel(name: "dreamplayer/system", binaryMessenger: messenger).setMethodCallHandler { call, result in
      switch call.method {
      case "setKeepScreenOn":
        let enabled = (call.arguments as? [String: Any])?["enabled"] as? Bool ?? false
        DispatchQueue.main.async {
          UIApplication.shared.isIdleTimerDisabled = enabled
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
