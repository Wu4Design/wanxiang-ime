/* SPDX-License-Identifier: GPL-3.0-or-later */
import Foundation

struct Scheme: Identifiable {
  let id: String
  let name: String
}

struct RuntimeSetting: Identifiable {
  struct Choice: Identifiable {
    let id: String
    let label: String
    let selected: Bool
  }

  let id: String
  let label: String
  let fixed: Bool
  let mode: RimeSettingMode
  let choices: [Choice]
  var selected: [String] { choices.filter(\.selected).map(\.id) }
}

enum RimePreferences {
  private static let api = rime_get_api_stdbool()

  private static func withStrings(
    _ values: [String], _ body: (UnsafeMutablePointer<UnsafePointer<CChar>?>?, Int) -> Bool
  ) -> Bool {
    let owned = values.map { strdup($0) }
    defer { owned.forEach { free($0) } }
    guard owned.allSatisfy({ $0 != nil }) else { return false }
    var pointers = owned.map { $0.map { UnsafePointer($0) } }
    return pointers.withUnsafeMutableBufferPointer { body($0.baseAddress, $0.count) }
  }

  static func schemas() -> (available: [Scheme], enabled: [String], deployed: Set<String>)? {
    guard let levers = WanxiangLevers(api)?.pointee,
          let settings = levers.switcher_settings_init() else { return nil }
    defer { levers.custom_settings_destroy(settings) }
    guard levers.load_settings(settings) || levers.is_first_run(settings) else { return nil }

    var all = RimeSchemaList()
    var enabled = RimeSchemaList()
    defer {
      levers.schema_list_destroy(&all)
      levers.schema_list_destroy(&enabled)
    }
    guard levers.get_available_schema_list(settings, &all),
          levers.get_selected_schema_list(settings, &enabled) else { return nil }

    func read(_ list: RimeSchemaList) -> [Scheme] {
      UnsafeBufferPointer(start: list.list, count: list.size).compactMap { item in
        guard let id = item.schema_id else { return nil }
        return Scheme(id: String(cString: id), name: String(cString: item.name ?? id))
      }
    }
    let rime = api!.pointee
    var deployed = RimeSchemaList()
    defer { rime.free_schema_list(&deployed) }
    _ = rime.get_schema_list(&deployed)
    return (read(all), read(enabled).map(\.id), Set(read(deployed).map(\.id)))
  }

  static func saveSchemas(_ enabled: [String]) -> Bool {
    guard !enabled.isEmpty, let levers = WanxiangLevers(api)?.pointee,
          let settings = levers.switcher_settings_init() else { return false }
    defer { levers.custom_settings_destroy(settings) }
    guard levers.load_settings(settings) || levers.is_first_run(settings) else { return false }
    return withStrings(enabled) { levers.select_schemas(settings, $0, Int32($1)) } &&
      levers.save_settings(settings)
  }

  static func settings(schema: String, session: RimeSessionId = 0) -> [RuntimeSetting] {
    let rime = api!.pointee
    guard WanxiangHasRuntimeSettings(api) else { return [] }

    // Keep parsed configs alive for the whole query as the Windows settings page does.
    var config = RimeConfig()
    var user = RimeConfig()
    guard rime.schema_open(schema, &config) else { return [] }
    _ = rime.user_config_open("user", &user)
    defer {
      _ = rime.config_close(&config)
      if user.ptr != nil { _ = rime.config_close(&user) }
    }

    var groups = RimeStringList()
    guard rime.get_settings(schema, &groups) else { return [] }
    defer { rime.free_string_list(&groups) }
    let result: [RuntimeSetting] = UnsafeBufferPointer(start: groups.list, count: groups.size)
      .compactMap { key in
        guard let key else { return nil }
        let id = String(cString: key)
        let labelSize = 2048
        var label = [CChar](repeating: 0, count: labelSize)
        var fixed = false
        var mode = kRimeSettingSingle
        var choices: UnsafeMutablePointer<RimeSettingValue>?
        var count = 0
        guard rime.get_setting_info(schema, id, &label, labelSize, &fixed),
              rime.get_setting(session, schema, id, &mode, &choices, &count) else { return nil }
        defer { rime.free_setting_values(choices, count) }
        let values = UnsafeBufferPointer(start: choices, count: count).compactMap { value -> RuntimeSetting.Choice? in
          guard let key = value.value else { return nil }
          return .init(id: String(cString: key), label: String(cString: value.label ?? key),
                       selected: value.selected)
        }
        return RuntimeSetting(id: id, label: String(cString: label), fixed: fixed, mode: mode, choices: values)
      }
    let priority = ["input_types", "page_size", "aux_types", "fuzzy_types"]
    return result.enumerated().sorted { lhs, rhs in
      let left = priority.firstIndex(of: lhs.element.id) ?? priority.count
      let right = priority.firstIndex(of: rhs.element.id) ?? priority.count
      return left == right ? lhs.offset < rhs.offset : left < right
    }.map(\.element)
  }

  static func select(schema: String, group: String, values: [String], sessions: [RimeSessionId]) -> Bool {
    guard WanxiangHasRuntimeSettings(api) else { return false }
    let rime = api!.pointee
    let targets: [RimeSessionId] = sessions.isEmpty ? [0] : sessions
    return withStrings(values) { items, count in
      targets.allSatisfy { rime.select_setting($0, schema, group, items.map { UnsafePointer($0) }, count) }
    }
  }

  enum AppearanceValue {
    case text(String)
    case flag(Bool)
    case size(Int)
  }

  static func saveAppearance(_ changes: [(String, AppearanceValue)]) -> Bool {
    guard !changes.isEmpty else { return true }
    let rime = api!.pointee
    guard let levers = WanxiangLevers(api)?.pointee,
          let settings = levers.custom_settings_init("squirrel", WanxiangApp.id) else { return false }
    defer { levers.custom_settings_destroy(settings) }
    guard levers.load_settings(settings) || levers.is_first_run(settings) else { return false }
    for (key, value) in changes {
      let changed: Bool
      switch value {
      case .text(let text): changed = levers.customize_string(settings, key, text)
      case .flag(let on): changed = levers.customize_bool(settings, key, on)
      case .size(let points): changed = levers.customize_int(settings, key, Int32(points))
      }
      guard changed else { return false }
    }
    return levers.save_settings(settings) && rime.deploy_config_file("squirrel.yaml", "config_version")
  }
}
