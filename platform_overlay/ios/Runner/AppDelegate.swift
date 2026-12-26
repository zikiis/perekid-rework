import AVFoundation
import CFNetwork
import Flutter
import PhotosUI
import QuickLook
import UIKit
import UniformTypeIdentifiers
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    PerekidNative.shared.attach(engineBridge.applicationRegistrar.messenger())
  }
}

/// Принимает ссылки perekid:// из QR-кода, открытого камерой.
class PerekidSceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    PerekidNative.shared.open(contexts: connectionOptions.urlContexts)
  }

  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    super.scene(scene, openURLContexts: URLContexts)
    PerekidNative.shared.open(contexts: URLContexts)
  }
}

final class PerekidNative: NSObject, UIDocumentPickerDelegate, PHPickerViewControllerDelegate,
  QLPreviewControllerDataSource, UIAdaptivePresentationControllerDelegate
{
  static let shared = PerekidNative()

  private var channel: FlutterMethodChannel?
  private var picking: FlutterResult?
  private var launchLink: String?
  private var preview: URL?
  private var background = UIBackgroundTaskIdentifier.invalid

  private var documents: URL {
    FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
  }
  private var picked: URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("perekid-picked")
  }

  func attach(_ messenger: FlutterBinaryMessenger) {
    try? FileManager.default.removeItem(at: picked)
    channel = FlutterMethodChannel(name: "perekid/native", binaryMessenger: messenger)
    channel?.setMethodCallHandler { [weak self] call, result in self?.handle(call, result) }
  }

  func open(contexts: Set<UIOpenURLContext>) {
    for context in contexts where context.url.scheme == "perekid" {
      launchLink = context.url.absoluteString
      channel?.invokeMethod("onLaunchData", arguments: nil)
    }
  }

  private func top() -> UIViewController? {
    let windows = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
    var controller = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController
    while let next = controller?.presentedViewController { controller = next }
    return controller
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "deviceInfo":
      let support = FileManager.default.urls(
        for: .applicationSupportDirectory, in: .userDomainMask)[0]
      result([
        "name": UIDevice.current.name,
        "dataDir": support.appendingPathComponent("Perekid").path,
        "downloads": documents.path,
      ])
    case "pickFiles":
      pickFiles(result)
    case "takeLaunchData":
      if let link = launchLink {
        result(["link": link])
      } else {
        result(nil)
      }
      launchLink = nil
    case "scanQr":
      scanQr(result)
    case "open":
      result(show(args["location"] as? String ?? ""))
    case "reveal", "openDownloads":
      let path = documents.appendingPathComponent("Pereкид").path
      if let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
        let url = URL(string: "shareddocuments://" + encoded)
      {
        UIApplication.shared.open(url)
      }
      result(nil)
    case "prepareNetwork":
      UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
      result(vpnActive())
    case "notify":
      let content = UNMutableNotificationContent()
      content.title = args["title"] as? String ?? ""
      content.body = args["body"] as? String ?? ""
      content.sound = .default
      UNUserNotificationCenter.current().add(
        UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
      result(nil)
    case "setBusy":
      setBusy(args["busy"] as? Bool ?? false)
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // Выбор файлов: фото и видео или любые файлы.
  private func pickFiles(_ result: @escaping FlutterResult) {
    guard picking == nil, let host = top() else {
      result([String]())
      return
    }
    picking = result
    let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
    sheet.addAction(UIAlertAction(title: "Фото и видео", style: .default) { _ in
      var configuration = PHPickerConfiguration()
      configuration.selectionLimit = 0
      configuration.preferredAssetRepresentationMode = .current
      let picker = PHPickerViewController(configuration: configuration)
      picker.delegate = self
      picker.presentationController?.delegate = self
      self.top()?.present(picker, animated: true)
    })
    sheet.addAction(UIAlertAction(title: "Файлы", style: .default) { _ in
      let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
      picker.allowsMultipleSelection = true
      picker.delegate = self
      picker.presentationController?.delegate = self
      self.top()?.present(picker, animated: true)
    })
    sheet.addAction(UIAlertAction(title: "Отмена", style: .cancel) { _ in self.finishPick([]) })
    sheet.popoverPresentationController?.sourceView = host.view
    sheet.popoverPresentationController?.sourceRect = CGRect(
      x: host.view.bounds.midX, y: host.view.bounds.midY, width: 1, height: 1)
    host.present(sheet, animated: true)
  }

  private func finishPick(_ paths: [String]) {
    picking?(paths)
    picking = nil
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    finishPick([])
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    finishPick(urls.map { $0.path })
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finishPick([])
  }

  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    picker.dismiss(animated: true)
    let group = DispatchGroup()
    let lock = NSLock()
    var paths = [Int: String]()
    let folder = picked
    for (index, item) in results.enumerated() {
      let provider = item.itemProvider
      guard let type = provider.registeredTypeIdentifiers.first else { continue }
      group.enter()
      provider.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
        defer { group.leave() }
        guard let url = url else { return }
        // Временный файл живёт только внутри этого блока, поэтому копируем.
        let target = folder.appendingPathComponent(UUID().uuidString)
        let file = target.appendingPathComponent(url.lastPathComponent)
        do {
          try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
          try FileManager.default.copyItem(at: url, to: file)
          lock.lock()
          paths[index] = file.path
          lock.unlock()
        } catch {}
      }
    }
    group.notify(queue: .main) {
      self.finishPick(paths.keys.sorted().compactMap { paths[$0] })
    }
  }

  // Просмотр полученного файла с кнопкой «Поделиться».
  private func show(_ location: String) -> Bool {
    var url = URL(fileURLWithPath: location)
    if !FileManager.default.fileExists(atPath: url.path),
      let range = location.range(of: "/Documents/")
    {
      // После обновления приложения путь к контейнеру меняется.
      url = documents.appendingPathComponent(String(location[range.upperBound...]))
    }
    guard FileManager.default.fileExists(atPath: url.path), let host = top() else { return false }
    preview = url
    let controller = QLPreviewController()
    controller.dataSource = self
    host.present(controller, animated: true)
    return true
  }

  func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
    preview == nil ? 0 : 1
  }

  func previewController(_ controller: QLPreviewController, previewItemAt index: Int)
    -> QLPreviewItem
  {
    preview! as NSURL
  }

  private func scanQr(_ result: @escaping FlutterResult) {
    AVCaptureDevice.requestAccess(for: .video) { granted in
      DispatchQueue.main.async {
        guard granted, let host = self.top() else {
          result(FlutterError(code: "camera", message: "Нет доступа к камере", details: nil))
          return
        }
        let scanner = ScannerController(result)
        scanner.modalPresentationStyle = .fullScreen
        host.present(scanner, animated: true)
      }
    }
  }

  private func vpnActive() -> Bool {
    guard
      let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any],
      let scoped = settings["__SCOPED__"] as? [String: Any]
    else { return false }
    return scoped.keys.contains { key in
      ["tap", "tun", "ppp", "ipsec", "utun"].contains { key.hasPrefix($0) }
    }
  }

  private func setBusy(_ busy: Bool) {
    UIApplication.shared.isIdleTimerDisabled = busy
    if busy && background == .invalid {
      background = UIApplication.shared.beginBackgroundTask { [weak self] in self?.endBackground() }
    } else if !busy {
      endBackground()
    }
  }

  private func endBackground() {
    if background != .invalid {
      UIApplication.shared.endBackgroundTask(background)
      background = .invalid
    }
  }
}

final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
  private let session = AVCaptureSession()
  private var layer: AVCaptureVideoPreviewLayer?
  private var result: FlutterResult?

  init(_ result: @escaping FlutterResult) {
    self.result = result
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) { nil }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .black
    if let camera = AVCaptureDevice.default(for: .video),
      let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input)
    {
      session.addInput(input)
      let output = AVCaptureMetadataOutput()
      if session.canAddOutput(output) {
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]
      }
      let preview = AVCaptureVideoPreviewLayer(session: session)
      preview.videoGravity = .resizeAspectFill
      view.layer.addSublayer(preview)
      layer = preview
    }
    let close = UIButton(type: .system)
    close.setTitle("Отмена", for: .normal)
    close.titleLabel?.font = .boldSystemFont(ofSize: 20)
    close.tintColor = .white
    close.addTarget(self, action: #selector(cancel), for: .touchUpInside)
    close.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(close)
    NSLayoutConstraint.activate([
      close.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      close.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24),
    ])
    DispatchQueue.global(qos: .userInitiated).async { [session] in session.startRunning() }
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    layer?.frame = view.bounds
  }

  func metadataOutput(
    _ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject],
    from connection: AVCaptureConnection
  ) {
    if let code = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue {
      finish(code)
    }
  }

  @objc private func cancel() { finish(nil) }

  private func finish(_ value: String?) {
    guard let done = result else { return }
    result = nil
    session.stopRunning()
    dismiss(animated: true) { done(value) }
  }
}
