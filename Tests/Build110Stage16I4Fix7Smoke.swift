import Foundation

@main struct Fix7Smoke {
  static func main() {
    var checks = 0
    func expect(_ result: Bool, _ label: String) {
      precondition(result, label); checks += 1
    }
    for pending in [false, true] {
      for active in [false, true] {
        for suspended in [false, true] {
          let terminal = RegionPiPRetirementPolicy.canReleaseFailedStart(pending: pending, active: active, suspended: suspended)
          expect(terminal == (pending && !active && !suspended), "only matching inactive failed-start terminal")
          if pending && (active || suspended) {
            expect(RegionPiPRetirementPolicy.requiresAcknowledgement(starting: pending, active: false, systemActive: active || suspended, terminalCallback: terminal), "contradictory callback must retain ownership")
          }
        }
      }
    }
    for _ in 0..<100 {
      var lifetime = RegionPiPSurfaceLifetime()
      expect(lifetime.valid, "new surface")
      lifetime.invalidate()
      expect(!lifetime.valid, "dismantled before deferred attachment")
      lifetime.invalidate()
      expect(!lifetime.valid, "idempotent dismantle")
      var fence = RegionPiPAudioResetFence()
      let old = UUID(), new = UUID()
      expect(!fence.accepts(old), "no owner")
      fence.bind(old)
      expect(fence.accepts(old), "current owner")
      expect(!fence.accepts(new), "foreign token")
      // Retirement keeps the same token until terminal acknowledgement.
      expect(fence.accepts(old), "retiring owner still accepts reset")
      fence.clear()
      expect(!fence.accepts(old), "release clears old owner")
      fence.bind(new)
      expect(!fence.accepts(old), "late reset for old generation")
      expect(fence.accepts(new), "replacement owner")
    }
    print("PASS \(checks) portable PiP lifecycle assertions")
  }
}
