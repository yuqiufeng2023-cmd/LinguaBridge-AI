import Foundation
@main struct BackupMergeBoundaryProbe {
  static func main() throws {
    let original = Provider(name: "Example", base: "https://api.example.com/v1", model: "m", mode: .chat)
    let preferences = BackupPreferences(theme: "经典蓝", fontSize: 23, speechRate: 0.5, speechPitch: 1, autoTextDirection: true, flipRemote: true)
    func backup(_ p: Provider) -> ConfigurationBackup {
      ConfigurationBackup(providers: [p], favorites: [p.id.uuidString: ["imported"]], phrases: [], preferences: preferences)
    }
    let oldStars = [original.id.uuidString: ["existing"]]
    var altered = original; altered.base = "https://other.example.com/v1"
    let (other, otherStars) = try backup(altered).mergedProviders(existing: [original], existingFavorites: oldStars)
    precondition(other.count == 2 && other[0] == original && other[1].id != original.id && otherStars[original.id.uuidString] == ["existing"] && otherStars[other[1].id.uuidString] == ["imported"])
    print("PASS same UUID with different endpoint receives fresh ID and isolated favorites")
    altered = original; altered.base = "https://API.EXAMPLE.COM:443/v1/"
    let (same, sameStars) = try backup(altered).mergedProviders(existing: [original], existingFavorites: oldStars)
    precondition(same == [original] && sameStars[original.id.uuidString] == ["existing", "imported"])
    print("PASS equivalent scope retains original provider and merges favorites")
    altered = original; altered.temperature = 0.8
    let (changed, changedStars) = try backup(altered).mergedProviders(existing: [original], existingFavorites: oldStars)
    precondition(changed.count == 2 && changed[0] == original && changed[1].id != original.id && changedStars[original.id.uuidString] == ["existing"])
    print("PASS different parameters do not overwrite existing provider")
    altered = original; altered.name = "%73%6B%2D" + String(repeating: "a", count: 20)
    do { _ = try backup(altered).encoded(); fatalError("percent-encoded secret accepted") } catch { print("PASS percent-encoded known-pattern secret rejected") }
    altered = original; altered.name = "custom-token-for-probe-only"
    do { _ = try backup(altered).encoded(knownKeys: [altered.name]); fatalError("known arbitrary key accepted") } catch { print("PASS explicitly known arbitrary key rejected") }
  }
}
