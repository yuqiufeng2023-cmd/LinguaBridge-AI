import Foundation

@main struct Build110Stage9ESmoke {
  final class Image {
    let caption: String
    init(_ text: String) { caption = text }
  }
  static func main() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: dir) }
    let channel = RegionCaptureChannel(directory: dir)
    let config = RegionCaptureConfig(id: UUID(), armedAt: 10, x: 0, y: 0, width: 1, height: 1, landscape: true, language: "it")
    let owner = UUID(), other = UUID(), hash = String(repeating: "1", count: 64)
    let run = RegionCaptureRun(sessionID: config.id, segmentID: UUID())
    try channel.arm(config)
    func permit(_ id: UUID, _ time: Double = 12, _ tick: Double = 21, source: String = "ciao", frame: Double = 11) -> Bool {
      channel.permitsLiveDisplay(digest: hash, rendererID: id, for: config, run: run, source: source,
                                 frameTime: frame, now: time, uptime: tick)
    }
    func publish(_ id: UUID) throws {
      try channel.publishFeedback(.init(sessionID: config.id, rendererID: id, created: 20, digest: hash), for: config)
    }
    try publish(owner)
    precondition(!permit(owner))
    try channel.publish(.init(id: config.id, time: 11, state: .running, text: " ciao\n", segmentID: run.segmentID))
    precondition(permit(owner) && !permit(other) && !permit(owner, source: "ciao!"))
    precondition(!permit(owner, frame: 11.1) && !permit(owner, frame: .nan))
    precondition(!permit(owner, 12, 19.9) && !permit(owner, 12, 35) && !permit(owner, 15.01))
    try publish(other)
    precondition(permit(other) && !permit(owner))
    precondition(channel.feedbackMatches(digest: hash, for: config, uptime: 21))
    try channel.publish(.init(id: config.id, time: 12, state: .running, text: "altro", segmentID: run.segmentID))
    precondition(!permit(other))
    try channel.publish(.init(id: config.id, time: 13, state: .paused, text: "", segmentID: run.segmentID))
    precondition(!permit(other, 13))
    try channel.publish(.init(id: config.id, time: 14, state: .running, text: "ciao", segmentID: run.segmentID))
    precondition(permit(other, 14, frame: 14))
    let url = channel.sessionDirectory(for: config.id).appendingPathComponent("foreground-feedback.json")
    try Data("invalid".utf8).write(to: url)
    precondition(!permit(other, 14, frame: 14))
    try channel.stop()
    precondition(!permit(owner))
    var cache = RegionLiveRasterCache<Image>()
    var draws = 0
    func draw(_ s: String) -> Image { draws += 1; return Image(s) }
    weak var old: Image?
    for i in 0..<100_000 {
      let caption = "字幕 \(i / 100)"
      precondition(cache.select(caption) == i.isMultiple(of: 100))
      if i.isMultiple(of: 100) { precondition(old == nil) }
      let image = cache.image(make: draw)!
      precondition(image.caption == caption)
      old = image
    }
    precondition(draws == 1000)
    precondition(cache.select(nil) && old == nil)
    precondition(cache.image(make: { _ in nil }) == nil)
    precondition(cache.image(make: draw)?.caption == "")
    precondition(!cache.select(nil) && cache.image(make: draw)?.caption == "" && draws == 1001)
    print("PASS Stage 9E: real mailbox owner/source/expiry checks; 100000 synthetic ticks, 1000 raster builds plus one marker; revocation and allocation retry")
  }
}
