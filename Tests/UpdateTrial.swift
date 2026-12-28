import AppKit
import CryptoKit
import Sparkle

// Built only by test_update.py with its own random bundle ID and throwaway key.
@MainActor final class Trial: NSObject, NSApplicationDelegate, SPUUpdaterDelegate {
  var controller: SPUStandardUpdaterController!
  func applicationDidFinishLaunching(_ notification: Notification) {
    guard Bundle.main.bundleIdentifier?.hasPrefix("local.stickerbridge.updateTrial.") == true,
      Bundle.main.infoDictionary?["CFBundleVersion"] as? String == "8"
    else { exit(2) }
    if CommandLine.arguments.contains("--preferences") {
      let updates = Updates()
      precondition(updates.checks && !updates.downloads)
      updates.setChecks(false)
      precondition(!updates.checks)
      updates.setChecks(true)
      updates.setDownloads(true)
      precondition(updates.checks && updates.downloads)
      UserDefaults.standard.synchronize()
      print("PASS production updater preferences and defaults")
      NSApp.terminate(nil)
      return
    }
    controller = SPUStandardUpdaterController(
      startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
    let updater = controller.updater
    guard updater.feedURL?.host == "127.0.0.1", updater.automaticallyChecksForUpdates,
      updater.automaticallyDownloadsUpdates else { exit(3) }
    print("PASS automatic updates preference persisted across launches")
    updater.checkForUpdatesInBackground()
    DispatchQueue.main.asyncAfter(deadline: .now() + 40) { exit(4) }
  }
  func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
    print("Update found", item.versionString)
  }
  func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
    print("Update aborted", error as NSError)
    exit(5)
  }
  func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
               immediateInstallationBlock: @escaping () -> Void) -> Bool {
    print("Verified update scheduled for quit")
    DispatchQueue.main.async { NSApp.terminate(nil) }
    return false
  }
}

@main struct UpdateTrial {
  @MainActor static func main() {
    if CommandLine.arguments.contains("--generate-test-key") {
      let key = Curve25519.Signing.PrivateKey()
      FileHandle.standardOutput.write(key.rawRepresentation.base64EncodedData())
      FileHandle.standardOutput.write(key.publicKey.rawRepresentation.base64EncodedData())
      return
    }
    let app = NSApplication.shared
    let trial = Trial()
    app.delegate = trial
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(trial) { app.run() }
  }
}
