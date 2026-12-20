import Foundation

@main struct Fix12HSmoke {
  static func main() {
    var assertions = 0
    func check(_ value: Bool, _ label: String) {
      precondition(value, label); assertions += 1
    }
    let p = Provider.presets[0]
    var changed = p; changed.model += "-different"
    let text = TextTranslationSnapshot(input: "ciao", sourceID: "it-IT", targetID: "zh-CN")
    let edit = TextTranslationSnapshot(input: "ciao!", sourceID: "it-IT", targetID: "zh-CN")
    let reverse = TextTranslationSnapshot(input: "ciao", sourceID: "zh-CN", targetID: "it-IT")
    func route(_ provider: Provider = p, _ local: String = "zh-CN", _ remote: String = "it-IT", _ offline: Bool = false, _ writable: Bool = true) -> InterpreterRequestRoute {
      .init(provider: provider, localID: local, remoteID: remote, offline: offline, configurationAvailable: writable)
    }
    let base = route()
    check(base.permits(current: base), "normal cloud route")
    check(!base.permits(current: route(changed)), "model changed")
    var differentID = p; differentID.id = UUID()
    check(!base.permits(current: route(differentID)), "provider changed")
    var differentBase = p; differentBase.base += "/changed"
    check(!base.permits(current: route(differentBase)), "endpoint changed")
    check(!base.permits(current: route(p, "it-IT", "zh-CN")), "pair reversed")
    check(!base.permits(current: route(p, "zh-CN", "en-US")), "language changed")
    check(!base.permits(current: route(p, "zh-CN", "it-IT", true)), "engine changed")
    check(!base.permits(current: route(p, "zh-CN", "it-IT", false, false)), "configuration unreadable")
    let blocked = route(p, "zh-CN", "it-IT", false, false)
    check(!blocked.permits(current: blocked), "unavailable even if unchanged")
    let equal = route(p, "it-IT", "it-IT")
    check(!equal.permits(current: equal), "same language invalid")
    let offline = route(p, "zh-CN", "it-IT", true)
    check(offline.permits(current: route(changed, "zh-CN", "it-IT", true, false)), "offline independent of cloud config")
    check(!offline.permits(current: base), "offline must not switch to cloud")
    let key = DraftAutoKey(snapshot: text, enabled: true, active: true, composing: false, route: base)
    check(key != DraftAutoKey(snapshot: text, enabled: true, active: true, composing: false, route: route(changed)), "old debounce key invalidated")
    check(key != DraftAutoKey(snapshot: reverse, enabled: true, active: true, composing: false, route: base), "old direction key invalidated")
    check(key != DraftAutoKey(snapshot: text, enabled: true, active: true, composing: true, route: base), "IME cancels old debounce")
    check(key != DraftAutoKey(snapshot: text, enabled: true, active: false, composing: false, route: base), "inactive cancels old debounce")
    for enabled in [true, false] { for active in [true, false] { for busy in [true, false] { for composing in [true, false] { for mismatch in [true, false] {
      let expected = enabled && active && !busy && !composing && !mismatch
      check(InterpreterDraftPolicy.shouldSubmit(text, current: text, baseline: "", enabled: enabled, active: active, busy: busy, composing: composing, mismatch: mismatch) == expected, "initial submission")
      check(!InterpreterDraftPolicy.shouldSubmit(text, current: text, baseline: text.input, enabled: enabled, active: active, busy: busy, composing: composing, mismatch: mismatch), "claimed attempt not repeated even after failure or foreground return")
      check(InterpreterDraftPolicy.shouldSubmit(edit, current: edit, baseline: text.input, enabled: enabled, active: active, busy: busy, composing: composing, mismatch: mismatch) == expected, "changed input eligible")
    } } } } }
    check(!InterpreterDraftPolicy.shouldSubmit(text, current: edit, baseline: "", enabled: true, active: true, busy: false), "stale draft")
    print("PASS \(assertions) route and draft policy assertions (portable; not native UI)")
  }
}
