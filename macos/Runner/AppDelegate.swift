import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  private var lifecycleChannel: FlutterMethodChannel?
  private var isTerminating = false
  private var terminateReplied = false

  // Keep running in the macOS menu-bar tray when the main window is hidden/closed.
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  // Restore the main window when the user clicks the Dock icon while minimized to tray.
  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !flag {
      mainFlutterWindow?.makeKeyAndOrderFront(self)
    }
    return true
  }

  // Coordinate graceful shutdown with Flutter (flush config & stop child gateway processes)
  // before macOS terminates the app via Cmd+Q, Dock Quit, or system logout.
  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if isTerminating {
      return .terminateLater
    }
    guard let controller = mainFlutterWindow?.contentViewController as? FlutterViewController else {
      return .terminateNow
    }
    isTerminating = true
    if lifecycleChannel == nil {
      lifecycleChannel = FlutterMethodChannel(
        name: "webrtc_gateway_gui/lifecycle",
        binaryMessenger: controller.engine.binaryMessenger
      )
    }

    terminateReplied = false
    let finishTerminate: () -> Void = { [weak self] in
      guard let self = self, !self.terminateReplied else { return }
      self.terminateReplied = true
      sender.reply(toApplicationShouldTerminate: true)
    }

    // Failsafe timeout so macOS termination/logout can never hang indefinitely,
    // while still covering core 6s SIGKILL escalation + output drain + config flush.
    DispatchQueue.main.asyncAfter(deadline: .now() + 10.0) {
      finishTerminate()
    }

    lifecycleChannel?.invokeMethod("requestTerminate", arguments: nil) { _ in
      DispatchQueue.main.async {
        finishTerminate()
      }
    }

    return .terminateLater
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
