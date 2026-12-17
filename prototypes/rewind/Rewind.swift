// Standalone synthetic benchmark. No screen capture, disk cache, or app integration.
import Compression
import CoreGraphics
import CoreText
import Foundation

private let width = 3840, height = 2160, strideBytes = width * 4
private let frameBytes = height * strideBytes
private let budget = 256 * 1024 * 1024
private let period = 200, duration = 5000  // milliseconds

private func milliseconds() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }

private final class Block {
    let payload: Data
    let size: Int
    var owners = 0

    init(_ bytes: UnsafeRawBufferPointer) {
        size = bytes.count
        let src = bytes.baseAddress!.assumingMemoryBound(to: UInt8.self)
        let scratch = UnsafeMutablePointer<UInt8>.allocate(capacity: bytes.count)
        defer { scratch.deallocate() }
        let count = compression_encode_buffer(scratch, bytes.count, src, bytes.count, nil, COMPRESSION_LZ4)
        payload = count > 0 && count < bytes.count ? Data(bytes: scratch, count: count) : Data(bytes)
    }

    func read(into dst: UnsafeMutablePointer<UInt8>) {
        if size == payload.count {
            payload.copyBytes(to: dst, count: size)
        } else {
            let count = payload.withUnsafeBytes { bytes in
                compression_decode_buffer(dst, size, bytes.baseAddress!.assumingMemoryBound(to: UInt8.self),
                                          bytes.count, nil, COMPRESSION_LZ4)
            }
            precondition(count == size)
        }
    }
}

private struct Frame {
    let time: Int
    let blocks: [Block]

    func decode() -> Data {
        var result = Data(count: frameBytes)
        result.withUnsafeMutableBytes { bytes in
            var dst = bytes.baseAddress!.assumingMemoryBound(to: UInt8.self)
            for block in blocks {
                block.read(into: dst)
                dst += block.size
            }
            precondition(dst == bytes.baseAddress!.assumingMemoryBound(to: UInt8.self) + frameBytes)
        }
        return result
    }
}

private final class Buffer {
    enum State { case off, recording, frozen }
    private(set) var state = State.off
    private(set) var frames: [Frame] = []
    private(set) var stored = 0
    private(set) var peak = 0
    private var limit: Int
    private let rows: Int

    init(rows: Int, limit: Int = budget) { self.rows = rows; self.limit = limit }

    func start() { precondition(state == .off); state = .recording }

    private func evict() {
        for block in frames.removeFirst().blocks {
            block.owners -= 1
            if block.owners == 0 { stored -= block.payload.count }
        }
    }

    private func expire(at time: Int) {
        while let first = frames.first, first.time <= time - duration { evict() }
    }

    func append(_ image: Data, at time: Int, dirty: [Range<Int>]) {
        guard state == .recording else { return }
        precondition(image.count == frameBytes && (frames.last?.time ?? -1) < time)
        expire(at: time)
        var blocks = [Block]()
        image.withUnsafeBytes { bytes in
            for y in stride(from: 0, to: height, by: rows) {
                let band = y..<min(y + rows, height)
                let block: Block
                if let last = frames.last, !dirty.contains(where: { $0.overlaps(band) }) {
                    block = last.blocks[blocks.count]
                } else {
                    let range = (band.lowerBound * strideBytes)..<(band.upperBound * strideBytes)
                    block = Block(UnsafeRawBufferPointer(rebasing: bytes[range]))
                }
                blocks.append(block)
            }
        }
        // Account for shared strips exactly once. The incoming frame is staging memory.
        var added = blocks.reduce(0) { $0 + ($1.owners == 0 ? $1.payload.count : 0) }
        while stored + added > limit && !frames.isEmpty {
            evict()
            added = blocks.reduce(0) { $0 + ($1.owners == 0 ? $1.payload.count : 0) }
        }
        guard stored + added <= limit else { stop(); return }
        for block in blocks { block.owners += 1 }
        stored += added
        peak = max(peak, stored)
        frames.append(Frame(time: time, blocks: blocks))
    }

    func freeze(at time: Int) {
        guard state == .recording else { return }
        expire(at: time)
        state = .frozen
    }

    func pressure(limit: Int) {
        self.limit = limit
        while stored > limit { evict() }
        if frames.isEmpty { stop() }
    }

    func stop() {
        while !frames.isEmpty { evict() }
        state = .off
        precondition(stored == 0)
    }
}

private struct Generator: RandomNumberGenerator {
    var seed: UInt64 = 108
    mutating func next() -> UInt64 {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return seed
    }
}

// Render native glyphs once. All subsequent frame inputs are deterministic.
private func desktop() -> Data {
    var image = Data(count: frameBytes)
    image.withUnsafeMutableBytes { bytes in
        let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: strideBytes, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(gray: 0.96, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Helvetica" as CFString, 30, nil)
        for row in 0..<42 {
            let text = NSAttributedString(string: "Snapline    Revision \(row + 1)     Check the settings before sharing the screenshot.",
                                          attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            let line = CTLineCreateWithAttributedString(text)
            for x in [80, 1350, 2620] {
                context.textPosition = CGPoint(x: x, y: 30 + row * 50)
                CTLineDraw(line, context)
            }
        }
    }
    return image
}

private enum Scene: String, CaseIterable { case idle, scroll, motion }
private let background = desktop()
private let events: [Int] = {
    var rng = Generator()
    return (0..<20).map { _ in Int.random(in: 1000...5300, using: &rng) }
}()

private func input(_ scene: Scene, _ time: Int) -> (Data, [Range<Int>]) {
    var data = background
    var dirty = [Range<Int>]()
    if scene == .motion {
        // Incompressible RGB is an adversarial workload, not a video bitrate estimate.
        var rng = Generator(seed: UInt64(time + 1))
        data.withUnsafeMutableBytes { bytes in
            let pixels = bytes.bindMemory(to: UInt64.self)
            for i in pixels.indices { pixels[i] = rng.next() | 0xff000000ff000000 }
        }
        dirty.append(0..<height)
    } else if scene == .scroll {
        let first = 400, span = 1400, shift = time / period * 17 % span
        data.withUnsafeMutableBytes { dst in
            background.withUnsafeBytes { src in
                for y in first..<(first + span) {
                    let sy = first + (y - first + shift) % span
                    memcpy(dst.baseAddress! + y * strideBytes, src.baseAddress! + sy * strideBytes, strideBytes)
                }
            }
        }
        dirty.append(first..<(first + span))
    }
    // Twenty non-overlapping menu stand-ins with independently timed 500 ms lifetimes.
    for (i, start) in events.enumerated() {
        let active = start..<(start + 500)
        let y = 40 + i * 100
        if active.contains(time) != active.contains(time - period) { dirty.append(y..<(y + 60)) }
        if active.contains(time) {
            data.withUnsafeMutableBytes { bytes in
                for row in y..<(y + 60) { memset(bytes.baseAddress! + row * strideBytes, 31 + Int32(i), 900) }
            }
        }
    }
    return (data, dirty)
}

private func p95(_ values: [Double]) -> Double { values.sorted()[Int(ceil(Double(values.count) * 0.95)) - 1] }

private func run(_ scene: Scene, _ rows: Int) {
    let buffer = Buffer(rows: rows)
    buffer.start()
    var encode = [Double](), scrub = [Double]()
    for t in stride(from: 0, to: 6000, by: period) {
        let (image, dirty) = input(scene, t)
        let start = milliseconds()
        buffer.append(image, at: t, dirty: rows == height ? [0..<height] : dirty)
        encode.append(milliseconds() - start)
        precondition(buffer.stored <= budget)
    }
    let start = milliseconds()
    buffer.freeze(at: 5800)
    let freeze = milliseconds() - start
    precondition(buffer.frames.first!.time >= 1000 && buffer.frames.count <= 25)
    var recovered = Set<Int>(), rng = Generator()
    for frame in buffer.frames.shuffled(using: &rng) {
        let before = milliseconds()
        let pixels = frame.decode()
        scrub.append(milliseconds() - before)
        precondition(pixels == input(scene, frame.time).0, "Incorrect reconstruction")
        for (i, onset) in events.enumerated() where (onset..<(onset + 500)).contains(frame.time) {
            if pixels[(40 + i * 100) * strideBytes] == UInt8(31 + i) { recovered.insert(i) }
        }
    }
    let count = buffer.frames.count
    for _ in 0..<max(0, 50 - count) {
        let frame = buffer.frames.randomElement(using: &rng)!
        let start = milliseconds()
        let pixels = frame.decode()
        scrub.append(milliseconds() - start)
        precondition(pixels.count == frameBytes)
    }
    let stop = milliseconds()
    buffer.stop()
    let purge = milliseconds() - stop
    print(scene.rawValue, rows == height ? "frame" : "strip",
          String(format: "%d frames, %.2f MiB peak, %.2f ms encode p95, %.2f ms scrub p95, %.3f ms freeze, %.3f ms purge, %d/20 recovered, %d encodes >200ms",
                 count, Double(buffer.peak) / 1048576, p95(encode), p95(scrub), freeze, purge, recovered.count,
                 encode.filter { $0 > Double(period) }.count))
}

private func checks() {
    let b = Buffer(rows: 128)
    func add(_ t: Int) { b.append(background, at: t, dirty: [0..<height]) }
    add(0)
    precondition(b.frames.isEmpty)
    b.start()
    add(0); add(200); add(5000)
    precondition(b.frames.map(\.time) == [200, 5000])
    b.freeze(at: 5200)
    add(5400)
    precondition(b.frames.map(\.time) == [5000])
    b.stop()
    b.start()
    add(0)
    let single = b.stored
    add(200)
    b.pressure(limit: single)
    precondition(b.frames.map(\.time) == [200])
    b.pressure(limit: 0)
    precondition(b.state == .off && b.stored == 0)
    add(400)
    precondition(b.frames.isEmpty)
}

checks()
for scene in Scene.allCases {
    for rows in [height, 128] { run(scene, rows) }
}
