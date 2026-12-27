import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    if UserDefaults.standard.bool(forKey: "CalculatorIcon"),
       let name = Bundle.main.object(forInfoDictionaryKey: "NoctCalculatorIcon") as? String {
      if let path = Bundle.main.path(forResource: name, ofType: nil) {
        NSApp.applicationIconImage = NSImage(contentsOfFile: path)
      }
    }
    super.awakeFromNib()
  }
}
