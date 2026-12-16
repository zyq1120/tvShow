import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var originalFrame: NSRect?
  private var originalMinSize = NSSize(width: 680, height: 460)
  private var originalLevel: NSWindow.Level = .normal
  private var originalCollectionBehavior: NSWindow.CollectionBehavior = []

  override func awakeFromNib() {
    let controller = FlutterViewController()
    self.contentViewController = controller
    self.setFrame(NSRect(x: 0, y: 0, width: 1280, height: 800), display: true)
    minSize = originalMinSize
    center()
    RegisterGeneratedPlugins(registry: controller)
    let channel = FlutterMethodChannel(name: "tv_show/picture_in_picture", binaryMessenger: controller.engine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "setEnabled", let enabled = call.arguments as? Bool, let window = self else {
        result(FlutterMethodNotImplemented)
        return
      }
      if enabled {
        guard !window.styleMask.contains(.fullScreen) else {
          result(FlutterError(code: "fullscreen", message: "请先退出系统全屏，再开启画中画", details: nil))
          return
        }
        if window.originalFrame == nil {
          window.originalFrame = window.frame
          window.originalMinSize = window.minSize
          window.originalLevel = window.level
          window.originalCollectionBehavior = window.collectionBehavior
          window.minSize = NSSize(width: 320, height: 180)
          window.level = .floating
          window.collectionBehavior.insert(.canJoinAllSpaces)
          if let visible = window.screen?.visibleFrame {
            window.setFrame(NSRect(x: visible.maxX - 440, y: visible.minY + 20, width: 420, height: 260), display: true, animate: true)
          }
        }
      } else if let frame = window.originalFrame {
        window.level = window.originalLevel
        window.collectionBehavior = window.originalCollectionBehavior
        window.minSize = window.originalMinSize
        window.setFrame(frame, display: true, animate: true)
        window.originalFrame = nil
      }
      result(true)
    }
    super.awakeFromNib()
  }
}
