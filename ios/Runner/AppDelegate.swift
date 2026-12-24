import Flutter
import UIKit
import SwiftUI
import Translation
import DuanjuCore
import CFNetwork
import AVFoundation
import MediaPlayer
import UniformTypeIdentifiers

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var originalBrightness: CGFloat?
  private let volumeView = MPVolumeView(frame: CGRect(x: -100, y: -100, width: 1, height: 1))
  private var mediaControls: MediaControls?
  private var systemTranslationHost: UIViewController?
  private var backgroundKeepAlive: BackgroundKeepAlive?
  private var novelFolderPickerDelegate: NovelFolderPickerDelegate?
  private struct ActiveNovelFolder {
    let url: URL
    let bookmark: String
    let ownsAccess: Bool
  }
  private var activeNovelFoldersByPath: [String: ActiveNovelFolder] = [:]
  private var novelFolderPathByBookmark: [String: String] = [:]
  private let novelFolderBookmarksDefaultsKey = "duanju.novelFolderBookmarks.v1"

  private var keyWindow: UIWindow? {
    UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
      .first { $0.isKeyWindow }
  }

  private var screen: UIScreen? { keyWindow?.screen }

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    ZgjEnsureCoreLinked()
    // iOS 普通应用切到后台后会被系统挂起甚至回收。侧载环境常通过持续播放
    // 静音音频来获得后台运行资格；这里在进入后台时启动极低音量的静音循环，
    // 回到前台立即停止，避免应用刚切出去一两次就被系统直接结束。
    backgroundKeepAlive = BackgroundKeepAlive()
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(novelFolderDidBecomeActive),
      name: UIApplication.didBecomeActiveNotification,
      object: nil
    )
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MediaControls") {
      mediaControls = MediaControls(messenger: registrar.messenger())
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "NovelFolderAccess") {
      let channel = FlutterMethodChannel(name: "duanju/novel_folder", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { [weak self] call, result in
        self?.handleNovelFolderCall(call, result: result)
      }
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "DeviceSettings") {
      let channel = FlutterMethodChannel(name: "duanju/device", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        if call.method == "battery" {
          let device = UIDevice.current
          device.isBatteryMonitoringEnabled = true
          guard device.batteryLevel >= 0 else {
            result(nil)
            return
          }
          result(["level": Int((device.batteryLevel * 100).rounded()),
                  "charging": device.batteryState == .charging || device.batteryState == .full])
          return
        }
        let arguments = call.arguments as? [String: Any]
        switch call.method {
        case "getBrightness":
          result(self.screen.map { Double($0.brightness) })
          return
        case "setBrightness":
          guard let screen = self.screen, let value = arguments?["brightness"] as? Double else {
            result(nil)
            return
          }
          if self.originalBrightness == nil { self.originalBrightness = screen.brightness }
          screen.brightness = CGFloat(min(max(value, 0.01), 1))
          result(true)
          return
        case "resetBrightness":
          if let original = self.originalBrightness { self.screen?.brightness = original }
          self.originalBrightness = nil
          result(true)
          return
        case "volume":
          result(Double(AVAudioSession.sharedInstance().outputVolume))
          return
        case "setVolume":
          if let value = arguments?["volume"] as? Double {
            if self.volumeView.superview == nil { self.keyWindow?.addSubview(self.volumeView) }
            let slider = self.volumeView.subviews.first { $0 is UISlider } as? UISlider
            slider?.value = Float(min(max(value, 0), 1))
          }
          result(nil)
          return
        case "systemTranslate":
          let text = arguments?["text"] as? String ?? ""
          self.presentSystemTranslation(text, result: result)
          return
        default:
          break
        }
        guard call.method == "systemProxy" else {
          result(FlutterMethodNotImplemented)
          return
        }
        let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] ?? [:]
        func address(_ prefix: String) -> String {
          guard (settings["\(prefix)Enable"] as? NSNumber)?.boolValue == true,
                let host = settings["\(prefix)Proxy"] as? String,
                let port = settings["\(prefix)Port"] as? NSNumber,
                !host.isEmpty, port.intValue > 0 else { return "" }
          let name = host.contains(":") ? "[\(host)]" : host
          return "http://\(name):\(port.intValue)"
        }
        let http = address("HTTP")
        let https = address("HTTPS")
        result(["http": http, "https": https.isEmpty ? http : https,
                "bypass": settings["ExceptionsList"] as? [String] ?? [],
                "pac": (settings["ProxyAutoConfigEnable"] as? NSNumber)?.boolValue == true])
      }
    }
  }

  private func novelFolderPathKey(_ path: String) -> String {
    guard !path.isEmpty else { return "" }
    return URL(fileURLWithPath: path).standardizedFileURL.path
  }

  private func isNovelFolderReadable(_ path: String) -> Bool {
    guard !path.isEmpty else { return false }
    return isNovelFolderReadable(URL(fileURLWithPath: path))
  }

  /// 文档选择器返回的目录受安全作用域约束；iCloud Drive / 文件提供程序
  /// 往往需要经过 NSFileCoordinator 才能稳定枚举，不能只用 POSIX 路径判断权限。
  private func isNovelFolderReadable(_ url: URL) -> Bool {
    if (try? FileManager.default.contentsOfDirectory(
      at: url,
      includingPropertiesForKeys: nil,
      options: []
    )) != nil {
      return true
    }
    var coordinatorError: NSError?
    var readable = false
    let coordinator = NSFileCoordinator(filePresenter: nil)
    coordinator.coordinate(readingItemAt: url, options: [], error: &coordinatorError) { readURL in
      readable = (try? FileManager.default.contentsOfDirectory(
        at: readURL,
        includingPropertiesForKeys: nil,
        options: []
      )) != nil
    }
    return readable
  }

  private func waitForNovelFolderReadable(_ url: URL, attempts: Int = 8) -> Bool {
    for attempt in 0..<attempts {
      if isNovelFolderReadable(url) { return true }
      if attempt + 1 < attempts {
        Thread.sleep(forTimeInterval: 0.18)
      }
    }
    return false
  }

  private func savedNovelFolderBookmarks() -> [String: String] {
    UserDefaults.standard.dictionary(forKey: novelFolderBookmarksDefaultsKey) as? [String: String] ?? [:]
  }

  private func persistNovelFolderBookmark(_ bookmark: String, forPath path: String) {
    guard !bookmark.isEmpty else { return }
    let key = novelFolderPathKey(path)
    guard !key.isEmpty else { return }
    var saved = savedNovelFolderBookmarks()
    saved[key] = bookmark
    UserDefaults.standard.set(saved, forKey: novelFolderBookmarksDefaultsKey)
  }

  private func removeNovelFolderBookmark(forPath path: String) {
    let key = novelFolderPathKey(path)
    guard !key.isEmpty else { return }
    var saved = savedNovelFolderBookmarks()
    if saved.removeValue(forKey: key) != nil {
      UserDefaults.standard.set(saved, forKey: novelFolderBookmarksDefaultsKey)
    }
  }

  private func makeNovelFolderBookmark(url: URL) -> String? {
    // iOS 的目录书签需要保留文件提供程序信息，WWDC 示例使用 .minimalBookmark；
    // .withSecurityScope 仅适用于 macOS，iOS 上由系统自动携带安全作用域。
    #if os(macOS)
    let candidates: [URL.BookmarkCreationOptions] = [[.withSecurityScope], [.minimalBookmark], []]
    #else
    let candidates: [URL.BookmarkCreationOptions] = [[.minimalBookmark], []]
    #endif
    for options in candidates {
      if let data = try? url.bookmarkData(
        options: options,
        includingResourceValuesForKeys: nil,
        relativeTo: nil
      ) {
        return data.base64EncodedString()
      }
    }
    return nil
  }

  /// 同一个路径只激活一次安全作用域；重复调用不能重复 start，否则会泄漏内核资源，
  /// 泄漏多了系统会暂时禁止 App 解析文件夹书签。
  @discardableResult
  private func registerNovelFolderAccess(url: URL, bookmark: String) -> Bool {
    let key = novelFolderPathKey(url.path)
    guard !key.isEmpty else { return false }
    if let existing = activeNovelFoldersByPath[key] {
      let oldReachable = isNovelFolderReadable(existing.url)
      if oldReachable {
        var updated = existing
        if !bookmark.isEmpty {
          updated = ActiveNovelFolder(url: existing.url, bookmark: bookmark, ownsAccess: existing.ownsAccess)
        }
        activeNovelFoldersByPath[key] = updated
        if !bookmark.isEmpty {
          novelFolderPathByBookmark[bookmark] = key
        }
        return true
      }
      if existing.ownsAccess {
        existing.url.stopAccessingSecurityScopedResource()
      }
      activeNovelFoldersByPath.removeValue(forKey: key)
      if !existing.bookmark.isEmpty {
        novelFolderPathByBookmark.removeValue(forKey: existing.bookmark)
      }
    }
    let started = url.startAccessingSecurityScopedResource()
    if started {
      // startAccessing 成功就说明系统已经授予安全作用域；首次枚举 iCloud Drive /
      // 第三方文件提供程序时目录列表可能稍有延迟，不能因此把授权误判成失败。
      _ = waitForNovelFolderReadable(url)
    } else if !waitForNovelFolderReadable(url) {
      // 如果资源此前已经由系统/其他 URL 激活，start 可能返回 false；实际能列目录才算可读。
      return false
    }
    activeNovelFoldersByPath[key] = ActiveNovelFolder(
      url: url,
      bookmark: bookmark,
      ownsAccess: started
    )
    if !bookmark.isEmpty {
      novelFolderPathByBookmark[bookmark] = key
    }
    return true
  }

  private func attachNovelFolderBookmark(_ bookmark: String, to url: URL) {
    guard !bookmark.isEmpty else { return }
    let key = novelFolderPathKey(url.path)
    guard !key.isEmpty else { return }
    if let active = activeNovelFoldersByPath[key] {
      activeNovelFoldersByPath[key] = ActiveNovelFolder(
        url: active.url,
        bookmark: bookmark,
        ownsAccess: active.ownsAccess
      )
    }
    novelFolderPathByBookmark[bookmark] = key
    persistNovelFolderBookmark(bookmark, forPath: url.path)
  }

  private func resolveNovelFolder(bookmark rawBookmark: String, fallbackPath: String) -> [String: Any] {
    let fallbackKey = novelFolderPathKey(fallbackPath)
    var bookmark = rawBookmark
    if bookmark.isEmpty, !fallbackKey.isEmpty {
      bookmark = savedNovelFolderBookmarks()[fallbackKey] ?? ""
    }
    if !bookmark.isEmpty,
       let knownPath = novelFolderPathByBookmark[bookmark],
       let active = activeNovelFoldersByPath[knownPath],
       isNovelFolderReadable(active.url) {
      return [
        "path": active.url.path,
        "bookmark": active.bookmark.isEmpty ? bookmark : active.bookmark,
        "accessible": true
      ]
    }
    if !fallbackKey.isEmpty,
       let active = activeNovelFoldersByPath[fallbackKey],
       isNovelFolderReadable(active.url) {
      let nextBookmark = bookmark.isEmpty ? active.bookmark : bookmark
      if !nextBookmark.isEmpty {
        attachNovelFolderBookmark(nextBookmark, to: active.url)
      }
      return ["path": active.url.path, "bookmark": nextBookmark, "accessible": true]
    }
    if bookmark.isEmpty, !fallbackKey.isEmpty {
      let fallbackURL = URL(fileURLWithPath: fallbackKey)
      if isNovelFolderReadable(fallbackURL) || waitForNovelFolderReadable(fallbackURL, attempts: 2) {
        let fresh = makeNovelFolderBookmark(url: fallbackURL) ?? ""
        if registerNovelFolderAccess(url: fallbackURL, bookmark: fresh) {
          if !fresh.isEmpty { attachNovelFolderBookmark(fresh, to: fallbackURL) }
          return ["path": fallbackURL.path, "bookmark": fresh, "accessible": true]
        }
      }
    }
    guard !bookmark.isEmpty, let data = Data(base64Encoded: bookmark) else {
      return ["path": fallbackPath, "bookmark": bookmark, "accessible": false]
    }
    var stale = false
    do {
      #if os(macOS)
      let resolveOptions: URL.BookmarkResolutionOptions = [.withSecurityScope]
      #else
      let resolveOptions: URL.BookmarkResolutionOptions = []
      #endif
      let url = try URL(
        resolvingBookmarkData: data,
        options: resolveOptions,
        relativeTo: nil,
        bookmarkDataIsStale: &stale
      )
      var nextBookmark = bookmark
      let accessible = registerNovelFolderAccess(url: url, bookmark: bookmark)
      if accessible {
        if stale, let fresh = makeNovelFolderBookmark(url: url) {
          nextBookmark = fresh
        }
        attachNovelFolderBookmark(nextBookmark, to: url)
        if !fallbackKey.isEmpty && fallbackKey != novelFolderPathKey(url.path) {
          removeNovelFolderBookmark(forPath: fallbackPath)
        }
        return ["path": url.path, "bookmark": nextBookmark, "accessible": true]
      }
      return [
        "path": fallbackPath.isEmpty ? url.path : fallbackPath,
        "bookmark": nextBookmark,
        "accessible": false
      ]
    } catch {
      return ["path": fallbackPath, "bookmark": bookmark, "accessible": false]
    }
  }

  private func releaseNovelFolder(path: String, bookmark: String) {
    var keys = Set<String>()
    let pathKey = novelFolderPathKey(path)
    if !pathKey.isEmpty { keys.insert(pathKey) }
    if !bookmark.isEmpty, let mapped = novelFolderPathByBookmark[bookmark] {
      keys.insert(mapped)
    }
    for key in keys {
      if let active = activeNovelFoldersByPath.removeValue(forKey: key) {
        if active.ownsAccess {
          active.url.stopAccessingSecurityScopedResource()
        }
        novelFolderPathByBookmark = novelFolderPathByBookmark.filter { $0.value != key }
      }
      removeNovelFolderBookmark(forPath: key)
    }
    if !bookmark.isEmpty {
      novelFolderPathByBookmark.removeValue(forKey: bookmark)
    }
    if !path.isEmpty {
      removeNovelFolderBookmark(forPath: path)
    }
  }

  @objc private func novelFolderDidBecomeActive() {
    let saved = savedNovelFolderBookmarks()
    for (path, bookmark) in saved {
      let key = novelFolderPathKey(path)
      if let active = activeNovelFoldersByPath[key],
         isNovelFolderReadable(active.url) {
        continue
      }
      if let active = activeNovelFoldersByPath.removeValue(forKey: key) {
        if active.ownsAccess {
          active.url.stopAccessingSecurityScopedResource()
        }
        if !active.bookmark.isEmpty {
          novelFolderPathByBookmark.removeValue(forKey: active.bookmark)
        }
      }
      _ = resolveNovelFolder(bookmark: bookmark, fallbackPath: path)
    }
  }

  private func handleNovelFolderCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any]
    switch call.method {
    case "pickFolder":
      DispatchQueue.main.async { [weak self] in
        guard let self = self, let presenter = self.currentTopViewController() else {
          result(nil)
          return
        }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.allowsMultipleSelection = false
        let delegate = NovelFolderPickerDelegate { [weak self] url in
          guard let self = self else { result(nil); return }
          self.novelFolderPickerDelegate = nil
          guard let url = url else { result(nil); return }
          let accessible = self.registerNovelFolderAccess(url: url, bookmark: "")
          guard accessible else {
            result(["path": url.path, "bookmark": "", "accessible": false])
            return
          }
          let bookmark = self.makeNovelFolderBookmark(url: url) ?? ""
          self.attachNovelFolderBookmark(bookmark, to: url)
          result(["path": url.path, "bookmark": bookmark, "accessible": true])
        }
        self.novelFolderPickerDelegate = delegate
        picker.delegate = delegate
        presenter.present(picker, animated: true)
      }
    case "resolveFolder":
      let bookmark = args?["bookmark"] as? String ?? ""
      let fallbackPath = args?["path"] as? String ?? ""
      result(resolveNovelFolder(bookmark: bookmark, fallbackPath: fallbackPath))
    case "releaseFolder":
      let bookmark = args?["bookmark"] as? String ?? ""
      let fallbackPath = args?["path"] as? String ?? ""
      releaseNovelFolder(path: fallbackPath, bookmark: bookmark)
      result(true)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func currentTopViewController() -> UIViewController? {
    var top = keyWindow?.rootViewController
    while let presented = top?.presentedViewController, !presented.isBeingDismissed {
      top = presented
    }
    if let navigation = top as? UINavigationController {
      top = navigation.visibleViewController ?? top
    }
    if let tab = top as? UITabBarController {
      top = tab.selectedViewController ?? top
    }
    return top
  }

  private func presentSystemTranslation(
    _ rawText: String,
    result: @escaping FlutterResult
  ) {
    let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else {
      result(false)
      return
    }
    guard #available(iOS 17.4, *) else {
      result(FlutterError(code: "system_translate_unavailable",
                          message: "系统翻译需要 iOS 17.4 及以上版本",
                          details: nil))
      return
    }
    DispatchQueue.main.async { [weak self] in
      guard let self else {
        result(false)
        return
      }
      let launch = { [weak self] in
        guard let self, let presenter = self.currentTopViewController() else {
          result(false)
          return
        }
        let host = UIHostingController(
          rootView: SystemTranslationLauncher(text: text) { [weak self] in
            guard let self else { return }
            let current = self.systemTranslationHost
            self.systemTranslationHost = nil
            current?.dismiss(animated: false)
          }
        )
        host.view.backgroundColor = .clear
        host.modalPresentationStyle = .overFullScreen
        host.modalTransitionStyle = .crossDissolve
        self.systemTranslationHost = host
        presenter.present(host, animated: false) {
          result(true)
        }
      }
      if let existing = self.systemTranslationHost {
        self.systemTranslationHost = nil
        existing.dismiss(animated: false, completion: launch)
      } else {
        launch()
      }
    }
  }
}

@available(iOS 17.4, *)
private struct SystemTranslationLauncher: View {
  let text: String
  let onFinish: () -> Void

  @State private var presented = false
  @State private var appeared = false

  var body: some View {
    ZStack {
      Color.clear
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture {
          presented = false
          onFinish()
        }
      GeometryReader { proxy in
        Color.clear
          .frame(width: 1, height: 1)
          .position(x: proxy.size.width / 2, y: proxy.size.height * 0.5)
          .translationPresentation(
            isPresented: $presented,
            text: text,
            attachmentAnchor: .rect(.bounds),
            arrowEdge: .bottom
          )
      }
      .allowsHitTesting(false)
      .ignoresSafeArea()
    }
    .background(Color.clear)
    .onAppear {
      appeared = true
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
        guard appeared else { return }
        presented = true
      }
    }
    .onDisappear {
      appeared = false
    }
    .onChange(of: presented) { _, visible in
      if appeared && !visible {
        onFinish()
      }
    }
  }
}

final class BackgroundKeepAlive {
  private var player: AVAudioPlayer?
  private var observers: [NSObjectProtocol] = []
  private var inBackground = false
  private var startedSession = false

  // 1 秒 8kHz 16-bit 单声道 WAV，样本为 ±1 的极微弱信号（约 -90dBFS），
  // 实际听不到，但能让系统认为音频输出仍在持续，从而保留后台运行资格。
  private static let silentWav: Data = {
    let sampleRate: UInt32 = 8_000
    let channels: UInt16 = 1
    let bitsPerSample: UInt16 = 16
    let frameCount = Int(sampleRate)
    let bytesPerFrame = Int(channels) * Int(bitsPerSample / 8)
    let dataSize = UInt32(frameCount * bytesPerFrame)

    var data = Data(capacity: 44 + Int(dataSize))
    func appendUInt32(_ value: UInt32) {
      var little = value.littleEndian
      withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }
    func appendUInt16(_ value: UInt16) {
      var little = value.littleEndian
      withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }

    data.append(contentsOf: Array("RIFF".utf8))
    appendUInt32(36 + dataSize)
    data.append(contentsOf: Array("WAVE".utf8))
    data.append(contentsOf: Array("fmt ".utf8))
    appendUInt32(16)
    appendUInt16(1)
    appendUInt16(channels)
    appendUInt32(sampleRate)
    appendUInt32(sampleRate * UInt32(bytesPerFrame))
    appendUInt16(UInt16(bytesPerFrame))
    appendUInt16(bitsPerSample)
    data.append(contentsOf: Array("data".utf8))
    appendUInt32(dataSize)
    for index in 0..<frameCount {
      var sample: Int16 = (index % 2 == 0) ? 1 : -1
      sample = sample.littleEndian
      withUnsafeBytes(of: &sample) { data.append(contentsOf: $0) }
    }
    return data
  }()

  init() {
    let center = NotificationCenter.default
    observers.append(center.addObserver(
      forName: UIApplication.didEnterBackgroundNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      self?.enterBackground()
    })
    observers.append(center.addObserver(
      forName: UIApplication.willEnterForegroundNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      self?.leaveBackground()
    })
    observers.append(center.addObserver(
      forName: AVAudioSession.interruptionNotification,
      object: nil,
      queue: .main
    ) { [weak self] note in
      guard let self,
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
            let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
      if type == .began {
        self.player?.pause()
        return
      }
      if self.inBackground {
        try? AVAudioSession.sharedInstance().setActive(true)
        self.startPlayer()
      }
    })
    observers.append(center.addObserver(
      forName: AVAudioSession.mediaServicesWereResetNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      guard let self, self.inBackground else { return }
      self.player = nil
      self.enterBackground()
    })
  }

  deinit {
    for observer in observers {
      NotificationCenter.default.removeObserver(observer)
    }
    player?.stop()
  }

  private var isAppMediaPlaying: Bool {
    let rate = MPNowPlayingInfoCenter.default()
      .nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] as? Double ?? 0
    return rate > 0.001
  }

  private func enterBackground() {
    guard UIApplication.shared.applicationState != .active else { return }
    inBackground = true
    let session = AVAudioSession.sharedInstance()
    // 如果本应用正在播放视频/音频，沿用播放器自己的音频会话，避免打断。
    // 否则使用 mixWithOthers，静音保活不会抢走其他应用的音乐。
    if session.category != .playback {
      try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
      startedSession = true
    } else if !isAppMediaPlaying {
      try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
      startedSession = true
    }
    try? session.setActive(true)
    startPlayer()
  }

  private func leaveBackground() {
    guard inBackground else { return }
    inBackground = false
    player?.stop()
    player = nil
    if startedSession && !isAppMediaPlaying {
      try? AVAudioSession.sharedInstance().setActive(
        false,
        options: .notifyOthersOnDeactivation
      )
    }
    startedSession = false
  }

  private func startPlayer() {
    if player == nil {
      player = try? AVAudioPlayer(data: Self.silentWav)
      player?.numberOfLoops = -1
      player?.volume = 0.02
      player?.prepareToPlay()
    }
    if player?.isPlaying != true {
      _ = player?.play()
    }
  }
}

private final class NovelFolderPickerDelegate: NSObject, UIDocumentPickerDelegate {
  private let onPick: (URL?) -> Void

  init(onPick: @escaping (URL?) -> Void) {
    self.onPick = onPick
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    onPick(urls.first)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    onPick(nil)
  }
}

final class MediaControls {
  private let channel: FlutterMethodChannel
  private var targets: [(MPRemoteCommand, Any)] = []
  private var observers: [NSObjectProtocol] = []
  private var artworkPath = ""
  private var artwork: MPMediaItemArtwork?
  private var playing = false
  private var resumeAfterInterruption = false

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "duanju/media", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "update":
        self?.update(call.arguments as? [String: Any] ?? [:])
      case "clear":
        self?.clear()
      default:
        result(FlutterMethodNotImplemented)
        return
      }
      result(nil)
    }
    let center = NotificationCenter.default
    observers.append(center.addObserver(
      forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
    ) { [weak self] note in
      guard let self, !self.targets.isEmpty,
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
            let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
      if type == .began {
        self.resumeAfterInterruption = self.playing
        if self.playing { self.send("pause") }
        return
      }
      let options = AVAudioSession.InterruptionOptions(
        rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
      if self.resumeAfterInterruption && options.contains(.shouldResume) { self.send("play") }
      self.resumeAfterInterruption = false
    })
    observers.append(center.addObserver(
      forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
    ) { [weak self] note in
      guard let self, self.playing,
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
            AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
      self.send("pause")
    })
  }

  private func send(_ command: String, positionMs: Double? = nil) {
    var arguments: [String: Any] = ["command": command]
    if let positionMs { arguments["positionMs"] = positionMs }
    channel.invokeMethod("command", arguments: arguments)
  }

  private func bind(_ command: MPRemoteCommand, _ handler: @escaping (MPRemoteCommandEvent) -> Void) {
    let token = command.addTarget { event in
      handler(event)
      return .success
    }
    targets.append((command, token))
  }

  private func update(_ args: [String: Any]) {
    let commands = MPRemoteCommandCenter.shared()
    if targets.isEmpty {
      let session = AVAudioSession.sharedInstance()
      try? session.setCategory(.playback, mode: .moviePlayback)
      try? session.setActive(true)
      bind(commands.playCommand) { [weak self] _ in self?.send("play") }
      bind(commands.pauseCommand) { [weak self] _ in self?.send("pause") }
      bind(commands.togglePlayPauseCommand) { [weak self] _ in self?.send("toggle") }
      bind(commands.nextTrackCommand) { [weak self] _ in self?.send("next") }
      bind(commands.previousTrackCommand) { [weak self] _ in self?.send("previous") }
      bind(commands.changePlaybackPositionCommand) { [weak self] event in
        guard let event = event as? MPChangePlaybackPositionCommandEvent else { return }
        self?.send("seek", positionMs: event.positionTime * 1000)
      }
    }
    playing = args["playing"] as? Bool ?? false
    commands.previousTrackCommand.isEnabled = args["hasPrevious"] as? Bool ?? false
    commands.nextTrackCommand.isEnabled = args["hasNext"] as? Bool ?? false
    let path = args["artwork"] as? String ?? ""
    if path != artworkPath {
      artworkPath = path
      artwork = path.isEmpty ? nil : UIImage(contentsOfFile: path).map { image in
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
      }
    }
    let rate = (args["rate"] as? NSNumber)?.doubleValue ?? 1
    let duration = ((args["durationMs"] as? NSNumber)?.doubleValue ?? 0) / 1000
    var info: [String: Any] = [
      MPMediaItemPropertyTitle: args["title"] as? String ?? "",
      MPMediaItemPropertyArtist: args["subtitle"] as? String ?? "",
      MPNowPlayingInfoPropertyElapsedPlaybackTime: ((args["positionMs"] as? NSNumber)?.doubleValue ?? 0) / 1000,
      MPNowPlayingInfoPropertyPlaybackRate: playing ? rate : 0,
      MPNowPlayingInfoPropertyDefaultPlaybackRate: rate,
      MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
    ]
    if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
    if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
    let center = MPNowPlayingInfoCenter.default()
    center.nowPlayingInfo = info
  }

  private func clear() {
    for (command, token) in targets { command.removeTarget(token) }
    targets.removeAll()
    playing = false
    resumeAfterInterruption = false
    let center = MPNowPlayingInfoCenter.default()
    center.nowPlayingInfo = nil
  }
}
