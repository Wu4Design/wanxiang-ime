/* SPDX-License-Identifier: GPL-3.0-or-later */
import Foundation

/// Runs the installed app's own symbols, dylibs and scheme in a fresh temporary data directory.
enum InstallationCheck {
  struct Failure: Error { let message: String }

  static func run() throws {
    let fm = FileManager.default
    let user = fm.temporaryDirectory.appendingPathComponent("wanxiang-smoke-\(UUID().uuidString)", isDirectory: true)
    defer { try? fm.removeItem(at: user) }
    try WanxiangApp.setUpRime(user: user, logs: user.appendingPathComponent("log"))

    let api = rime_get_api_stdbool()!
    let rime = api.pointee
    WanxiangInitialize(api)
    defer { rime.finalize() }
    try require(WanxiangLevers(api) != nil && WanxiangHasRuntimeSettings(api), "EVO settings API")
    for plugin in ["lua", "octagram", "predict"] {
      try require(rime.find_module(plugin) != nil, "bundled \(plugin) module")
    }
    try require(rime.deploy(), "bundled scheme deployment")
    try require(rime.deploy_config_file("squirrel.yaml", "config_version"), "candidate style deployment")

    let manager = RimePreferences.schemas()
    try require(manager?.enabled.first == "wanxiang", "Wanxiang as the default scheme")
    try require(manager?.available.contains { $0.id == "wanxiang_english" } == true, "standalone English in scheme list")
    let session = rime.create_session()
    try require(session != 0, "Rime session")
    defer { _ = rime.destroy_session(session) }
    try require(rime.select_schema(session, "wanxiang"), "select Wanxiang")
    try expect("你好", for: "nihao", in: session, using: rime)

    let groups = RimePreferences.settings(schema: "wanxiang", session: session)
    guard let ways = groups.first(where: { $0.id == "input_types" }),
          let natural = ways.choices.first(where: { $0.label == "自然码" }) else {
      throw Failure(message: "read input methods; groups: \(groups.map(\.id))")
    }
    try require(groups.contains { $0.id == "enable_correction" && $0.mode == kRimeSettingBoolean },
                "read correction toggle")
    try require(RimePreferences.select(schema: "wanxiang", group: "input_types", values: [natural.id], sessions: [session]),
                "apply Natural Code while the session is live")
    try expect("你好", for: "nihk", in: session, using: rime)
    try require(RimePreferences.settings(schema: "wanxiang").contains { $0.id == "input_types" && $0.selected == [natural.id] },
                "runtime selection persists")
    try require(RimePreferences.saveSchemas(["wanxiang_english", "wanxiang"]), "save scheme order")
    rime.cleanup_all_sessions()
    try require(rime.deploy(), "deploy enabled schemes and default order")
    try require(RimePreferences.schemas()?.enabled == ["wanxiang_english", "wanxiang"], "read saved scheme order")
    try require(RimePreferences.saveAppearance([("style/candidate_list_layout", .text("linear"))]), "save candidate layout")
    let style = SquirrelConfig()
    try require(style.openBaseConfig() && style.getString("style/candidate_list_layout") == "linear", "read compiled candidate layout")
    print("PASS: bundled EVO, full pinyin, Natural Code, runtime settings, scheme order and candidate style")
  }

  private static func expect(_ text: String, for input: String, in session: RimeSessionId, using rime: RimeApi_stdbool) throws {
    rime.clear_composition(session)
    for key in input.utf8 {
      try require(rime.process_key(session, Int32(key), 0), "accept '\(input)'")
    }
    var context = RimeContext_stdbool.rimeStructInit()
    try require(rime.get_context(session, &context), "read candidates for '\(input)'")
    defer { _ = rime.free_context(&context) }
    let candidates = UnsafeBufferPointer(start: context.menu.candidates, count: Int(context.menu.num_candidates))
    try require(candidates.contains { $0.text.map { String(cString: $0) } == text }, "'\(text)' for '\(input)'")
  }

  private static func require(_ ok: @autoclosure () -> Bool, _ message: String) throws {
    if !ok() { throw Failure(message: message) }
  }
}
