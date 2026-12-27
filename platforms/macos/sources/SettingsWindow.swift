/* SPDX-License-Identifier: GPL-3.0-or-later */
import AppKit
import SwiftUI

@MainActor
final class SettingsWindow: ObservableObject {
  @Published private(set) var available: [Scheme] = []
  @Published private(set) var applied: [String] = []
  @Published private(set) var deployed = Set<String>()
  @Published var enabled: [String] = []
  @Published private(set) var options: [String: [RuntimeSetting]] = [:]
  @Published private(set) var busy = false
  @Published private(set) var themes: [Scheme] = []
  @Published var message = ""
  @Published var frontend = FrontendSettings()

  private var savedFrontend = FrontendSettings()
  private var window: NSWindow?
  private unowned let owner: SquirrelApplicationDelegate

  init(owner: SquirrelApplicationDelegate) {
    self.owner = owner
  }

  func show() {
    reload()
    if window == nil {
      let host = NSHostingController(rootView: PreferencesView(model: self))
      let created = NSWindow(contentViewController: host)
      created.title = "万象拼音 · 设置"
      created.setContentSize(NSSize(width: 920, height: 640))
      created.contentMinSize = NSSize(width: 710, height: 510)
      created.isReleasedWhenClosed = false
      created.center()
      window = created
    }
    window?.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  func reload() {
    busy = owner.rimeAPI.is_maintenance_mode()
    guard !busy else { return }
    if let schemes = RimePreferences.schemas() {
      if enabled == applied { enabled = schemes.enabled }
      applied = schemes.enabled
      deployed = schemes.deployed
      available = schemes.available
    }
    options = options.filter { deployed.contains($0.key) }
    for id in Array(options.keys) { loadOptions(id) }
    reloadFrontend()
  }

  private func reloadFrontend() {
    let current = FrontendSettings(owner.config)
    var merged = current
    for (key, value) in frontend.changes(from: savedFrontend) {
      merged.apply(value, at: key)
    }
    savedFrontend = current
    frontend = merged
    themes = owner.config?.colorSchemes() ?? []
  }

  func loadOptions(_ id: String) {
    guard !busy, deployed.contains(id) else { return }
    options[id] = RimePreferences.settings(schema: id, session: owner.sessions(for: id).first ?? 0)
  }

  func apply(_ setting: RuntimeSetting, values: [String], to id: String) {
    guard !busy, enabled.contains(id), deployed.contains(id), !setting.fixed else { return }
    let sessions = owner.sessions(for: id)
    let changed = RimePreferences.select(schema: id, group: setting.id, values: values, sessions: sessions)
    loadOptions(id)
    owner.refreshCandidateDisplay(sessions: sessions)
    message = changed ? "已应用 · 即时生效" : "内核未能保存设置，已重新读取选项"
  }

  func saveSchemes() {
    guard !busy, !enabled.isEmpty, enabled != applied else { return }
    guard RimePreferences.saveSchemas(enabled) else {
      message = "未能保存输入方案"
      return
    }
    redeploy()
  }

  func redeploy() {
    guard !busy else { return }
    message = "正在部署…"
    owner.deploy()
    busy = owner.rimeAPI.is_maintenance_mode()
  }

  func maintenanceFinished(success: Bool) {
    message = success ? "操作完成" : "操作失败，详情见日志"
    reload()
  }

  func sync() {
    guard !busy else { return }
    message = owner.syncUserData() ? "正在同步…" : "无法启动同步"
    busy = owner.rimeAPI.is_maintenance_mode()
  }

  var appearanceDirty: Bool { frontend != savedFrontend }
  var schemesDirty: Bool { enabled != applied }
  func discardFrontend() { frontend = savedFrontend }
  func discardSchemes() { enabled = applied }

  func saveFrontend() {
    guard !busy, appearanceDirty else { return }
    guard RimePreferences.saveAppearance(frontend.changes(from: savedFrontend)) else {
      message = "无法应用设置，请查看日志"
      return
    }
    // All changes in the macOS preference draft were saved in one patch.
    savedFrontend = frontend
    appearanceChanged("设置已应用")
  }

  func preview(scheme: String, dark: Bool, colors: [String: RimePreferences.AppearanceValue] = [:]) -> SquirrelTheme {
    frontend.preview(over: owner.config, from: savedFrontend, scheme: scheme, dark: dark, colors: colors)
  }

  func themeDraft(_ scheme: Scheme, dark: Bool, copy: Bool) -> CandidateThemeDraft {
    var draft = CandidateThemeDraft(theme: scheme, dark: dark, copy: copy)
    if copy && scheme.id == "native" {
      let theme = preview(scheme: scheme.id, dark: dark)
      NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
        for field in ThemeColor.allCases {
          draft.colors[field.rawValue] = ThemeColor.encode(field.color(in: theme), in: .sRGB)
        }
      }
    }
    return draft
  }

  func colorSpace(for scheme: String) -> NSColorSpace {
    owner.config?.getString("preset_color_schemes/\(scheme)/color_space") == "display_p3" ? .displayP3 : .sRGB
  }

  func save(theme draft: CandidateThemeDraft) -> Bool {
    guard !busy else { return false }
    let key = draft.dark ? "style/color_scheme_dark" : "style/color_scheme"
    let changes: [(String, RimePreferences.AppearanceValue)] = draft.isExisting ? [] : [(key, .text(draft.id))]
    guard RimePreferences.saveAppearance(changes, theme: .save(draft)) else {
      message = "无法保存主题，请查看日志"
      return false
    }
    if !draft.isExisting {
      frontend[text: key] = draft.id
      savedFrontend[text: key] = draft.id
    }
    appearanceChanged("主题已保存")
    return true
  }

  func remove(theme: Scheme) {
    guard !busy, theme.id.hasPrefix(CandidateThemeDraft.prefix) else { return }
    let replacements = [("style/color_scheme", "native"), ("style/color_scheme_dark", "")]
    let changes: [(String, RimePreferences.AppearanceValue)] = replacements
      .filter { savedFrontend[text: $0.0] == theme.id }
      .map { ($0.0, .text($0.1)) }
    guard RimePreferences.saveAppearance(changes, theme: .remove(theme.id)) else {
      message = "无法删除主题，请查看日志"
      return
    }
    for (key, fallback) in replacements {
      if savedFrontend[text: key] == theme.id { savedFrontend[text: key] = fallback }
      if frontend[text: key] == theme.id { frontend[text: key] = fallback }
    }
    appearanceChanged("主题已删除")
  }

  private func appearanceChanged(_ status: String) {
    owner.loadSettings()
    owner.refreshCandidateDisplay()
    reloadFrontend()
    message = status
  }

  func showData() { owner.openRimeFolder() }
  func showLogs() { owner.openLogFolder() }
}
