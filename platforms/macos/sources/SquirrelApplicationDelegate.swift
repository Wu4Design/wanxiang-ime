//
//  SquirrelApplicationDelegate.swift
//  Squirrel
//
//  Created by Leo Liu on 5/6/24.
//

import UserNotifications
import AppKit
import InputMethodKit

final class SquirrelApplicationDelegate: NSObject, NSApplicationDelegate {
  static let rimeWikiURL = URL(string: "https://github.com/rime/home/wiki")!
  static let notificationIdentifier = "org.wanxiang.inputmethod.Wanxiang.status"

  let rimeAPI: RimeApi_stdbool = rime_get_api_stdbool().pointee
  var config: SquirrelConfig?
  var panel: SquirrelPanel?
  private var notificationPolicy = "appropriate"
  private var globalAscii = false
  private var sharedAscii: Bool?
  private(set) var focusedSession: RimeSessionId = 0
  private var focusedSessionSharesAscii = false
  var showStatusIcon: Bool = true
  var statusItem: NSStatusItem?
  private var settingsWindow: SettingsWindow?
  private var knownSessions = Set<RimeSessionId>()
  private var initialized = false
  private(set) var appearanceRevision = 0

  func trackSession(_ id: RimeSessionId) {
    if id != 0 { knownSessions.insert(id) }
  }

  func forgetSession(_ id: RimeSessionId) {
    endFocus(id)
    knownSessions.remove(id)
  }

  func focus(_ session: RimeSessionId, sharesAscii: Bool) {
    guard session != 0 else { return }
    if focusedSession == session {
      guard sharesAscii != focusedSessionSharesAscii else { return }
    } else {
      endFocus(focusedSession)
      focusedSession = session
    }
    focusedSessionSharesAscii = sharesAscii
    if globalAscii, sharesAscii, let sharedAscii {
      rimeAPI.set_option(session, "ascii_mode", sharedAscii)
    }
  }

  func endFocus(_ session: RimeSessionId) {
    guard session != 0, session == focusedSession else { return }
    if globalAscii && focusedSessionSharesAscii && rimeAPI.find_session(session) {
      sharedAscii = rimeAPI.get_option(session, "ascii_mode")
    }
    focusedSession = 0
    focusedSessionSharesAscii = false
  }

  func refreshCandidateDisplay(sessions: [RimeSessionId]? = nil) {
    if focusedSession != 0 {
      panel?.inputController?.refreshCandidateDisplay(focusedSession: focusedSession, sessions: sessions)
    }
  }

  func sessions(for schema: String) -> [RimeSessionId] {
    knownSessions = knownSessions.filter { rimeAPI.find_session($0) }
    return knownSessions.sorted {
      if $0 == focusedSession { return $1 != focusedSession }
      if $1 == focusedSession { return false }
      return $0 < $1
    }.filter { RimePreferences.schemaID(of: $0) == schema }
  }

  @MainActor @objc func showPreferences() {
    if settingsWindow == nil { settingsWindow = SettingsWindow(owner: self) }
    settingsWindow?.show()
  }

  @MainActor func finishMaintenance(success: Bool) {
    guard initialized else { return }
    rimeAPI.join_maintenance_thread()
    _ = rimeAPI.deploy_config_file("squirrel.yaml", "config_version")
    loadSettings()
    settingsWindow?.maintenanceFinished(success: success)
  }

  func applicationWillFinishLaunching(_ notification: Notification) {
    panel = SquirrelPanel(position: .zero)
    refreshStatusItem()
    addObservers()
  }

  func applicationWillTerminate(_ notification: Notification) {
    // swiftlint:disable:next notification_center_detachment
    NotificationCenter.default.removeObserver(self)
    DistributedNotificationCenter.default().removeObserver(self)
    panel?.hide()
    if let item = statusItem {
      NSStatusBar.system.removeStatusItem(item)
      statusItem = nil
    }
  }

  func updateStatusIcon(asciiMode: Bool, schemaLabel: String?) {
    DispatchQueue.main.async { [weak self] in
      self?.applyStatusIcon(asciiMode: asciiMode, schemaLabel: schemaLabel)
    }
  }

  @MainActor func deploy() {
    guard initialized, !rimeAPI.is_maintenance_mode() else { return }
    panel?.hide()
    config?.close()
    endFocus(focusedSession)
    knownSessions.removeAll()
    rimeAPI.cleanup_all_sessions()
    rimeAPI.release_prewarm()
    if !rimeAPI.start_maintenance(true) {
      finishMaintenance(success: false)
    }
  }

  @discardableResult func syncUserData() -> Bool {
    guard initialized, !rimeAPI.is_maintenance_mode() else { return false }
    return rimeAPI.sync_user_data()
  }

  func openLogFolder() {
    NSWorkspace.shared.open(WanxiangApp.logDir)
  }

  func openRimeFolder() {
    NSWorkspace.shared.open(WanxiangApp.userDir)
  }

  func checkForUpdates() {
    NSWorkspace.shared.open(WanxiangApp.releases)
  }

  func openWiki() {
    NSWorkspace.shared.open(Self.rimeWikiURL)
  }

  static func showMessage(msgText: String?) {
    let center = UNUserNotificationCenter.current()
    center.requestAuthorization(options: [.alert, .provisional]) { _, error in
      if let error = error {
        print("User notification authorization error: \(error.localizedDescription)")
      }
    }
    center.getNotificationSettings { settings in
      if (settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional) && settings.alertSetting == .enabled {
        let content = UNMutableNotificationContent()
        content.title = WanxiangApp.name
        if let msgText = msgText {
          content.subtitle = msgText
        }
        content.interruptionLevel = .active
        let request = UNNotificationRequest(identifier: Self.notificationIdentifier, content: content, trigger: nil)
        center.add(request) { error in
          if let error = error {
            print("User notification request error: \(error.localizedDescription)")
          }
        }
      }
    }
  }

  func setupRime() throws {
    try WanxiangApp.setUpRime(user: WanxiangApp.userDir, logs: WanxiangApp.logDir)
    // swiftlint:disable identifier_name
    let notification_handler: @convention(c) (UnsafeMutableRawPointer?, RimeSessionId, UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> Void = notificationHandler
    let context_object = Unmanaged.passUnretained(self).toOpaque()
    // swiftlint:enable identifier_name
    rimeAPI.set_notification_handler(notification_handler, context_object)

  }

  func startRime(fullCheck: Bool) {
    WanxiangInitialize(rime_get_api_stdbool())
    initialized = true
    if !rimeAPI.start_maintenance(fullCheck) {
      _ = rimeAPI.deploy_config_file("squirrel.yaml", "config_version")
    }
  }

  func shutdownRime() {
    guard initialized else { return }
    initialized = false
    config?.close()
    rimeAPI.finalize()
  }

  func loadSettings() {
    appearanceRevision &+= 1
    config = SquirrelConfig()
    if !config!.openBaseConfig() {
      return
    }

    notificationPolicy = config!.getString("show_notifications_when") ?? "appropriate"
    let currentGlobalAscii = config!.getBool("global_ascii") ?? false
    if globalAscii != currentGlobalAscii { sharedAscii = nil }
    globalAscii = currentGlobalAscii
    showStatusIcon = config!.getBool("status_icon/show") ?? true
    refreshStatusItem()
    if let panel = panel, let config = self.config {
      panel.load(config: config, forDarkMode: false)
      panel.load(config: config, forDarkMode: true)
    }
  }

  func loadSettings(for schemaID: String) {
    if schemaID.count == 0 || schemaID.first == "." {
      return
    }
    let schema = SquirrelConfig()
    if let panel = panel, let config = self.config {
      if schema.open(schemaID: schemaID, baseConfig: config) && schema.has(section: "style") {
        panel.load(config: schema, forDarkMode: false)
        panel.load(config: schema, forDarkMode: true)
      } else {
        panel.load(config: config, forDarkMode: false)
        panel.load(config: config, forDarkMode: true)
      }
    }
    schema.close()
  }

  func addObservers() {
    let center = NSWorkspace.shared.notificationCenter
    center.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: nil, using: workspaceWillPowerOff)

    let notifCenter = DistributedNotificationCenter.default()
    notifCenter.addObserver(self, selector: #selector(reloadRequested(_:)), name: WanxiangApp.reloadNotification,
                            object: nil, suspensionBehavior: .deliverImmediately)
    notifCenter.addObserver(self, selector: #selector(syncRequested(_:)), name: WanxiangApp.syncNotification,
                            object: nil, suspensionBehavior: .deliverImmediately)
    notifCenter.addObserver(self, selector: #selector(settingsRequested(_:)), name: WanxiangApp.preferencesNotification,
                            object: nil, suspensionBehavior: .deliverImmediately)
    // Suspension behavior matters: the default coalescing holds notifications
    // back while the process is inactive, which is exactly the state Squirrel
    // enters when the user switches away — the icon would fail to hide until
    // the next activation. Deliver immediately instead.
    notifCenter.addObserver(self, selector: #selector(inputSourceChanged(_:)),
                            name: .init(kTISNotifySelectedKeyboardInputSourceChanged as String),
                            object: nil, suspensionBehavior: .deliverImmediately)
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    print("Squirrel is quitting.")
    rimeAPI.cleanup_all_sessions()
    return .terminateNow
  }

}

extension RimeStringSlice {
  /// Bridge the slice's pointer + length to a Swift String, honoring `.length`.
  /// librime clips `.length` to the first Unicode character for abbreviated labels
  /// when no explicit `abbrev:` field is defined, so reading past `.length` (e.g. with
  /// `String(cString:)`) would incorrectly return the full `states:` value.
  var asString: String? {
    guard let ptr = str else { return nil }
    let data = Data(bytes: UnsafeRawPointer(ptr), count: Int(length))
    return String(data: data, encoding: .utf8)
  }
}

// swiftlint:disable:next cyclomatic_complexity
private func notificationHandler(contextObject: UnsafeMutableRawPointer?, sessionId: RimeSessionId, messageTypeC: UnsafePointer<CChar>?, messageValueC: UnsafePointer<CChar>?) {
  guard let contextObject else { return }
  let delegate = Unmanaged<SquirrelApplicationDelegate>.fromOpaque(contextObject).takeUnretainedValue()

  let messageType = messageTypeC.map { String(cString: $0) }
  let messageValue = messageValueC.map { String(cString: $0) }

  if messageType == "deploy" {
    switch messageValue {
    case "start":
      SquirrelApplicationDelegate.showMessage(msgText: NSLocalizedString("deploy_start", comment: ""))
    case "success":
      SquirrelApplicationDelegate.showMessage(msgText: NSLocalizedString("deploy_success", comment: ""))
    case "failure":
      SquirrelApplicationDelegate.showMessage(msgText: NSLocalizedString("deploy_failure", comment: ""))
    default:
      break
    }
    if messageValue == "success" || messageValue == "failure" {
      let success = messageValue == "success"
      DispatchQueue.main.async { delegate.finishMaintenance(success: success) }
    }
    return
  } else if messageType == "option" {
    let state = messageValue?.first != "!"
    let optionName: String?
    if state {
      optionName = messageValue
    } else if let value = messageValue {
      optionName = String(value[value.index(after: value.startIndex)...])
    } else {
      optionName = nil
    }
    if let optionName = optionName {
      optionName.withCString { name in
        func shortLabel() -> String? {
          let stateLabelShort = delegate.rimeAPI.get_state_label_abbreviated(sessionId, name, state, true)
          return stateLabelShort.asString
        }
        func longLabel() -> String? {
          let stateLabelLong = delegate.rimeAPI.get_state_label_abbreviated(sessionId, name, state, false)
          return stateLabelLong.asString
        }
        if optionName == "ascii_mode", sessionId == delegate.focusedSession {
          delegate.updateStatusIcon(asciiMode: state, schemaLabel: shortLabel())
        }
        if delegate.allowsStatus(sessionId) {
          delegate.showStatusMessage(msgTextLong: longLabel(), msgTextShort: shortLabel())
        }
      }
    }
    return
  } else if messageType == "property", let messageValue = messageValue,
            let eqIndex = messageValue.firstIndex(of: "="), messageValue.first == "_" {
    let key = String(messageValue[..<eqIndex])
    let value = String(messageValue[messageValue.index(after: eqIndex)...])
    Task.detached { @MainActor in
      do {
        try delegate.panel?.inputController?.handleReservedProperty(key: key, value: value, for: sessionId)
      } catch {
        print("Error processing handleReservedProperty: \(error)")
      }
    }
    return
  }

  if messageType == "schema", delegate.allowsStatus(sessionId), let messageValue,
     let schemaName = try? /^[^\/]*\/(.*)$/.firstMatch(in: messageValue)?.output.1 {
    delegate.showStatusMessage(msgTextLong: String(schemaName), msgTextShort: String(schemaName))
  }
}

private extension SquirrelApplicationDelegate {
  func allowsStatus(_ session: RimeSessionId) -> Bool {
    guard session == focusedSession, notificationPolicy != "never" else { return false }
    return notificationPolicy == "always" || (rimeAPI.get_input(session)?.pointee ?? 0) == 0
  }

  func showStatusMessage(msgTextLong: String?, msgTextShort: String?) {
    if !(msgTextLong ?? "").isEmpty || !(msgTextShort ?? "").isEmpty {
      panel?.updateStatus(long: msgTextLong ?? "", short: msgTextShort ?? "", deferWhileTyping: notificationPolicy == "always")
    }
  }

  func refreshStatusItem() {
    if showStatusIcon {
      if statusItem == nil {
        setupStatusItem()
      }
    } else if let item = statusItem {
      NSStatusBar.system.removeStatusItem(item)
      statusItem = nil
    }
  }

  func setupStatusItem() {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    if let button = item.button {
      button.font = NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
      button.toolTip = WanxiangApp.name
    }
    item.button?.target = self
    item.button?.action = #selector(showPreferences)
    statusItem = item
    applyStatusIcon(asciiMode: false, schemaLabel: nil)
    updateStatusItemVisibility()
  }

  @objc func inputSourceChanged(_: Notification) {
    DispatchQueue.main.async { [weak self] in
      self?.updateStatusItemVisibility()
      self?.finalizeStrandedComposition()
    }
  }

  func updateStatusItemVisibility() {
    guard let statusItem = statusItem else { return }
    let currentInputSourceID = SquirrelInstaller.currentInputSourceID() ?? ""
    statusItem.isVisible = WanxiangApp.isInputSource(currentInputSourceID)
  }

  // macOS 26 does not call deactivateServer when the input source is switched
  // away by another process via TISSelectInputSource() (e.g. macism, Input
  // Source Pro): the pending composition is stranded and the candidate panel
  // is left orphaned on screen (#1140). The input-source-changed notification
  // is still delivered, so finalize the composition here as a fallback.
  // Switching via the menu bar calls deactivateServer first, making this a
  // no-op.
  func finalizeStrandedComposition() {
    let currentInputSourceID = SquirrelInstaller.currentInputSourceID() ?? ""
    guard !WanxiangApp.isInputSource(currentInputSourceID) else { return }
    if let inputController = panel?.inputController {
      inputController.deactivateServer(inputController.client())
    }
  }

  func applyStatusIcon(asciiMode: Bool, schemaLabel: String?) {
    guard let button = statusItem?.button else { return }
    if let schemaLabel = schemaLabel, !schemaLabel.isEmpty {
      button.title = schemaLabel
    } else {
      button.title = asciiMode ? "Ａ" : "中"
    }
  }

  func workspaceWillPowerOff(_: Notification) {
    print("Finalizing before logging out.")
    self.shutdownRime()
  }

  @objc func reloadRequested(_: Notification) {
    DispatchQueue.main.async { [weak self] in self?.deploy() }
  }

  @objc func syncRequested(_: Notification) {
    DispatchQueue.main.async { [weak self] in self?.syncUserData() }
  }

  @objc func settingsRequested(_: Notification) {
    DispatchQueue.main.async { [weak self] in self?.showPreferences() }
  }
}

extension NSApplication {
  var squirrelAppDelegate: SquirrelApplicationDelegate {
    self.delegate as! SquirrelApplicationDelegate
  }
}
