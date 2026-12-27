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
  @Published var message = ""
  @Published var panel = PanelOptions()

  private var savedPanel = PanelOptions()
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
      created.title = "万象设置"
      created.setContentSize(NSSize(width: 830, height: 590))
      created.contentMinSize = NSSize(width: 690, height: 490)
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
    if let config = owner.config {
      let current = PanelOptions(config)
      if panel == savedPanel { panel = current }
      savedPanel = current
    }
  }

  func loadOptions(_ id: String) {
    guard !busy, deployed.contains(id) else { return }
    options[id] = RimePreferences.settings(schema: id, session: owner.sessions(for: id).first ?? 0)
  }

  func apply(_ setting: RuntimeSetting, values: [String], to id: String) {
    guard !busy, enabled.contains(id), deployed.contains(id), !setting.fixed else { return }
    let changed = RimePreferences.select(schema: id, group: setting.id, values: values,
                                         sessions: owner.sessions(for: id))
    loadOptions(id)
    message = changed ? "已应用 · 即时生效" : "未能保存运行时设置"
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
    message = "部署中…"
    owner.deploy()
    busy = owner.rimeAPI.is_maintenance_mode()
  }

  func maintenanceFinished(success: Bool) {
    message = success ? "操作完成" : "操作失败，详情见日志"
    reload()
  }

  func sync() {
    guard !busy else { return }
    message = owner.syncUserData() ? "同步中…" : "无法启动同步"
    busy = owner.rimeAPI.is_maintenance_mode()
  }

  var panelDirty: Bool { panel != savedPanel }

  func savePanel() {
    guard !busy, panelDirty else { return }
    let changes = panel.changes(from: savedPanel)
    guard RimePreferences.saveAppearance(changes) else {
      message = "未能应用界面配置"
      return
    }
    owner.loadSettings()
    savedPanel = panel
    reload()
    message = "已保存界面设置"
  }

  func showData() { owner.openRimeFolder() }
  func showLogs() { owner.openLogFolder() }
}

struct PanelOptions: Equatable {
  var layout = "stacked"
  var orientation = "horizontal"
  var inline = true
  var paging = false
  var menuIcon = true
  var font = "Avenir"
  var points = 16
  var colors = "native"
  var darkColors = ""
  var notices = "appropriate"
  var schemes: [Scheme] = []

  static func == (lhs: Self, rhs: Self) -> Bool { lhs.changes(from: rhs).isEmpty }

  init() {}

  init(_ config: SquirrelConfig) {
    layout = config.getString("style/candidate_list_layout") ?? layout
    orientation = config.getString("style/text_orientation") ?? orientation
    inline = config.getBool("style/inline_preedit") ?? inline
    paging = config.getBool("style/show_paging") ?? paging
    menuIcon = config.getBool("status_icon/show") ?? menuIcon
    font = config.getString("style/font_face") ?? font
    if let size = config.getDouble("style/font_point"), size.isFinite, (4...144).contains(size) {
      points = Int(size.rounded())
    }
    colors = config.getString("style/color_scheme") ?? colors
    darkColors = config.getString("style/color_scheme_dark") ?? darkColors
    notices = config.getString("show_notifications_when") ?? notices
    schemes = config.colorSchemes()
  }

  func changes(from original: Self) -> [(String, RimePreferences.AppearanceValue)] {
    var result: [(String, RimePreferences.AppearanceValue)] = []
    if layout != original.layout { result.append(("style/candidate_list_layout", .text(layout))) }
    if orientation != original.orientation { result.append(("style/text_orientation", .text(orientation))) }
    if inline != original.inline { result.append(("style/inline_preedit", .flag(inline))) }
    if paging != original.paging { result.append(("style/show_paging", .flag(paging))) }
    if menuIcon != original.menuIcon { result.append(("status_icon/show", .flag(menuIcon))) }
    if font != original.font { result.append(("style/font_face", .text(font))) }
    if points != original.points { result.append(("style/font_point", .size(points))) }
    if colors != original.colors { result.append(("style/color_scheme", .text(colors))) }
    if darkColors != original.darkColors { result.append(("style/color_scheme_dark", .text(darkColors))) }
    if notices != original.notices { result.append(("show_notifications_when", .text(notices))) }
    return result
  }
}

private struct PreferencesView: View {
  enum Page: String, CaseIterable, Identifiable {
    case schemas = "输入方案"
    case appearance = "界面风格"
    case general = "通用设置"
    case data = "用户词管理"
    case about = "关于"

    var id: Self { self }
    var icon: String {
      switch self {
      case .schemas: return "keyboard"
      case .appearance: return "paintpalette"
      case .general: return "slider.horizontal.3"
      case .data: return "folder"
      case .about: return "info.circle"
      }
    }
  }

  @ObservedObject var model: SettingsWindow
  @State private var page: Page? = .schemas
  @State private var expanded = Set<String>()

  var body: some View {
    NavigationSplitView {
      List(Page.allCases, selection: $page) { item in
        Label(item.rawValue, systemImage: item.icon).tag(item)
      }
      .listStyle(.sidebar)
      .navigationSplitViewColumnWidth(min: 154, ideal: 170)
    } detail: {
      VStack(alignment: .leading, spacing: 0) {
        switch page ?? .schemas {
        case .schemas: schemaPage
        case .appearance: appearancePage
        case .general: generalPage
        case .data: dataPage
        case .about: aboutPage
        }
        Divider()
        HStack {
          if model.busy { ProgressView().controlSize(.small) }
          Text(model.message).foregroundStyle(.secondary)
          Spacer()
          Button("完成") { NSApp.keyWindow?.close() }
        }
        .padding(14)
      }
      .navigationTitle((page ?? .schemas).rawValue)
    }
  }

  private var schemaPage: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        if model.available.isEmpty {
          Text(model.busy ? "正在部署输入方案…" : "未发现可用方案").foregroundStyle(.secondary)
        }
        ForEach(orderedSchemes) { schema in
          let isEnabled = model.enabled.contains(schema.id)
          GroupBox {
            VStack(alignment: .leading, spacing: 10) {
              HStack {
                Toggle(schema.name, isOn: Binding(
                  get: { model.enabled.contains(schema.id) },
                  set: { on in
                    if on { model.enabled.append(schema.id) }
                    else { model.enabled.removeAll { $0 == schema.id } }
                  }
                ))
                .toggleStyle(.checkbox)
                .disabled(model.busy || (isEnabled && model.enabled.count == 1))
                Spacer()
                if model.enabled.first == schema.id {
                  Text("首选方案").font(.caption).foregroundStyle(.secondary)
                } else if isEnabled {
                  Button("设为首选") {
                    model.enabled.removeAll { $0 == schema.id }
                    model.enabled.insert(schema.id, at: 0)
                  }.disabled(model.busy)
                }
              }
              Text(schema.id).font(.caption).foregroundStyle(.secondary)
              if isEnabled && model.deployed.contains(schema.id) {
                DisclosureGroup("更多设置", isExpanded: binding(for: schema.id)) {
                  if let settings = model.options[schema.id], settings.isEmpty {
                    Text("此方案没有运行时选项").foregroundStyle(.secondary)
                  }
                  ForEach(model.options[schema.id] ?? []) { setting in
                    runtimeRow(setting, schema: schema.id)
                  }
                }
              } else if isEnabled {
                Text("部署后可设置此方案的运行时选项").font(.caption).foregroundStyle(.secondary)
              }
            }.padding(5)
          }
        }
      }
      .padding(20)
    }
    .toolbar {
      Button("应用并部署") { model.saveSchemes() }
        .disabled(model.busy || model.enabled.isEmpty || model.enabled == model.applied)
    }
  }

  private var orderedSchemes: [Scheme] {
    model.enabled.compactMap { id in model.available.first { $0.id == id } } +
      model.available.filter { !model.enabled.contains($0.id) }
  }

  private func binding(for id: String) -> Binding<Bool> {
    Binding(get: { expanded.contains(id) }, set: { open in
      if open {
        expanded.insert(id)
        model.loadOptions(id)
      } else {
        expanded.remove(id)
      }
    })
  }

  @ViewBuilder private func runtimeRow(_ setting: RuntimeSetting, schema: String) -> some View {
    Group {
      if setting.mode == kRimeSettingBoolean && setting.choices.contains(where: { $0.id == "true" }) {
        Toggle(setting.label, isOn: Binding(
          get: { setting.selected.contains("true") },
          set: { model.apply(setting, values: [$0 ? "true" : "false"], to: schema) }
        ))
      } else if setting.mode == kRimeSettingMultiple {
        VStack(alignment: .leading, spacing: 5) {
          Text(setting.label).font(.callout.weight(.medium))
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), alignment: .leading)], alignment: .leading) {
            ForEach(setting.choices) { choice in
              Toggle(choice.label, isOn: Binding(
                get: { choice.selected },
                set: { isOn in
                  let others = setting.selected.filter { $0 != choice.id }
                  model.apply(setting, values: isOn ? others + [choice.id] : others, to: schema)
                }
              )).toggleStyle(.checkbox)
            }
          }
        }
      } else if let current = setting.selected.first ?? setting.choices.first?.id {
        Picker(setting.label, selection: Binding(get: { current }, set: {
          model.apply(setting, values: [$0], to: schema)
        })) {
          ForEach(setting.choices) { Text($0.label).tag($0.id) }
        }
      }
    }
    .padding(.vertical, 4)
    .disabled(model.busy || setting.fixed)
  }

  private var appearancePage: some View {
    Form {
      Section("候选窗口") {
        Picker("候选排列", selection: $model.panel.layout) {
          Text("横排").tag("linear")
          Text("竖排").tag("stacked")
        }
        Picker("文字方向", selection: $model.panel.orientation) {
          Text("横写").tag("horizontal")
          Text("竖写").tag("vertical")
        }
        Toggle("在输入框内显示编码", isOn: $model.panel.inline)
        Toggle("显示翻页箭头", isOn: $model.panel.paging)
      }
      Section("字体和配色") {
        TextField("字体名称", text: $model.panel.font)
        Stepper("字号 \(model.panel.points)", value: $model.panel.points, in: 4...144)
        Picker("浅色配色", selection: $model.panel.colors) { colorOptions }
        Picker("深色配色", selection: $model.panel.darkColors) {
          Text("跟随浅色配色").tag("")
          colorOptions
        }
      }
    }
    .formStyle(.grouped)
    .disabled(model.busy)
    .toolbar { savePanelButton }
  }

  @ViewBuilder private var colorOptions: some View {
    Text("系统配色").tag("native")
    ForEach(model.panel.schemes.filter { $0.id != "native" }) {
      Text($0.name).tag($0.id)
    }
  }

  private var generalPage: some View {
    Form {
      Section("状态显示") {
        Toggle("在菜单栏显示中英状态", isOn: $model.panel.menuIcon)
        Picker("输入状态提示", selection: $model.panel.notices) {
          Text("适时").tag("appropriate")
          Text("总是").tag("always")
          Text("关闭").tag("never")
        }
      }
    }
    .formStyle(.grouped)
    .disabled(model.busy)
    .toolbar { savePanelButton }
  }

  private var savePanelButton: some View {
    Button("应用") { model.savePanel() }
      .disabled(model.busy || !model.panelDirty)
  }

  private var dataPage: some View {
    Form {
      Section("用户数据") {
        Button("打开用户目录", action: model.showData)
        Button("同步用户数据", action: model.sync).disabled(model.busy)
      }
      Section("维护") {
        Button("重新部署", action: model.redeploy).disabled(model.busy)
        Button("打开日志目录", action: model.showLogs)
      }
    }
    .formStyle(.grouped)
  }

  private var aboutPage: some View {
    Form {
      Section(WanxiangApp.name) {
        LabeledContent("版本", value: WanxiangApp.version)
        Link("正式版本", destination: WanxiangApp.releases)
        Link("macOS 测试包", destination: WanxiangApp.builds)
        Link("鼠须管上游", destination: URL(string: "https://github.com/rime/squirrel")!)
      }
    }
    .formStyle(.grouped)
  }
}
