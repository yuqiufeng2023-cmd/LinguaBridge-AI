import Foundation

@main struct Build110Stage9TSmoke {
  static func main() {
    var life = RegionVideoLifecycle()
    precondition(!life.requestSelection(active: true))
    precondition(!life.permitsWork(active: true))
    for i in 0..<20_000 {
      life.appear()
      precondition(life.permitsWork(active: true))
      precondition(!life.permitsWork(active: false))
      precondition(!life.requestSelection(active: false))
      precondition(life.requestSelection(active: true))
      precondition(!life.requestSelection(active: true))
      switch i % 4 {
      case 0: // ordinary picker callback, single use
        precondition(life.consumeSelection(active: true))
        precondition(!life.consumeSelection(active: true))
      case 1: // memory pressure or background revokes pending picker
        life.revokeSelection()
        precondition(!life.consumeSelection(active: true))
      case 2: // dismissal, including callback after reappearance
        life.disappear()
        precondition(!life.permitsWork(active: true))
        life.appear()
        precondition(!life.consumeSelection(active: true))
      default: // callback while inactive is rejected, not replayed later
        precondition(!life.consumeSelection(active: false))
        precondition(!life.consumeSelection(active: true))
      }
      precondition(!life.pendingSelection)
      life.disappear()
      precondition(!life.permitsWork(active: true))
    }
    print("PASS Stage 9T: 20000 lifecycle/selection cycles; memory/background revocation, dismissal, inactive callback, single-use acceptance")
  }
}
