import Foundation

@main struct Stage16H2Smoke {
  static func main() throws {
    let id = "LinguaBridge.H2." + UUID().uuidString
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(id)
    let defaults = UserDefaults(suiteName: id)!
    defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: id) }
    let disk = LocalJSONStorage(directory: directory, defaults: defaults)
    let legacy = try JSONEncoder().encode(["legacy"])
    // Either ordering is valid. Migration may never overwrite a later save.
    for i in 0..<64 {
      let key = "migration-\(i)"
      defaults.set(legacy, forKey: key)
      DispatchQueue.concurrentPerform(iterations: 2) { task in
        if task == 0 {
          let loaded = try! disk.load([String].self, key: key, empty: [], maximumBytes: 128)
          precondition(loaded == ["legacy"] || loaded == ["new"])
        } else { try! disk.save(["new"], key: key, maximumBytes: 128) }
      }
      let current = try disk.existing([String].self, key: key, maximumBytes: 128)
      precondition(current == ["new"])
      precondition(disk.legacyData(forKey: key) == nil)
    }
    // All unique writes remain readable under concurrent use of one store.
    DispatchQueue.concurrentPerform(iterations: 64) { index in
      let key = "unique-\(index)"
      try! disk.save([index], key: key, maximumBytes: 128)
      let loaded = try! disk.existing([Int].self, key: key, maximumBytes: 128)
      precondition(loaded == [index])
    }
    // Readers see complete JSON, never a partial file; final value may be any writer.
    try disk.save([0], key: "shared", maximumBytes: 128)
    DispatchQueue.concurrentPerform(iterations: 128) { index in
      if index % 2 == 0 { try! disk.save([index], key: "shared", maximumBytes: 128) }
      else {
        let values = try! disk.existing([Int].self, key: "shared", maximumBytes: 128)!
        precondition(values.count == 1 && (0..<128).contains(values[0]) && values[0] % 2 == 0)
      }
    }
    for limit in [-1, Int.max] {
      do { _ = try disk.existing([Int].self, key: "shared", maximumBytes: limit); preconditionFailure("invalid limit accepted") } catch {}
      do { try disk.save([999], key: "shared", maximumBytes: limit); preconditionFailure("invalid limit accepted") } catch {}
    }
    let final = try disk.existing([Int].self, key: "shared", maximumBytes: 128)!
    precondition(final.count == 1 && final[0] < 128)
    print("PASS: 64 concurrent migration/save races (192 checks), 64 independent keys, 64 shared reads, 4 rejected invalid limits and final preservation")
  }
}
