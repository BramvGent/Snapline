import SwiftUI
import ImageIO

// A shot can change while its previous preview is still being drawn. Never show
// that old bitmap, even during the first frame after a redaction or a crop.
private struct PreviewKey: Equatable {
 let id: UUID
 let original: ObjectIdentifier?
 let directory: URL?
 let size: CGSize
 let marks: [Mark]

 init(_ shot: Shot) {
  id = shot.id
  original = shot.original.map(ObjectIdentifier.init)
  directory = shot.directory
  size = shot.size
  marks = shot.marks
 }
}

// Only immutable pixels and value data cross to the worker. A stored capture
// needs just its thumbnail file, never the original or the editor's image cache.
private struct PreviewInput: Sendable {
 let pixels: CGImage?
 let directory: URL?
 let size: CGSize
 let marks: [HistoryMark]

 @MainActor init(_ shot: Shot) {
  pixels = shot.original?.cgImage(forProposedRect:nil,context:nil,hints:nil)
  directory = shot.original == nil ? shot.directory : nil
  size = shot.size
  marks = shot.marks.map(HistoryMark.init)
 }

 private func readThumbnail() -> CGImage? {
  guard let file = directory?.appendingPathComponent("thumbnail.png"),
        let source = CGImageSourceCreateWithURL(file as CFURL,nil) else { return nil }
  return CGImageSourceCreateThumbnailAtIndex(source,0,[
   kCGImageSourceCreateThumbnailFromImageAlways:true,
   kCGImageSourceThumbnailMaxPixelSize:512,
   kCGImageSourceShouldCacheImmediately:true
  ] as CFDictionary)
 }

 func render() -> CGImage? {
  guard let input = pixels ?? readThumbnail(), size.width > 0, size.height > 0 else { return nil }
  let annotations = marks.compactMap(\.mark)
  guard annotations.count == marks.count else { return nil }
  let layout = Studio.makeNoteLayout(size,marks:annotations)
  // Fit the whole output, including long notes, in the preview budget.
  let scale = min(1,512/max(layout.canvas.width,layout.canvas.height),CGFloat(input.width)/size.width)
  let width = max(1,Int((size.width*scale).rounded(.down)))
  let height = max(1,Int((size.height*scale).rounded(.down)))
  let source: CGImage
  if width == input.width && height == input.height { source = input }
  else {
   guard let context = CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,
          space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
   context.interpolationQuality = .high
   context.draw(input,in:CGRect(x:0,y:0,width:width,height:height))
   guard let scaled = context.makeImage() else { return nil }
   source = scaled
  }
  guard !annotations.isEmpty else { return source }
  let density = CGFloat(source.width)/size.width
  guard layout.canvas.height*density >= 0.5,
        max(layout.canvas.width,layout.canvas.height)*density <= 513 else { return nil }
  return Studio.paintBitmap(NSImage(cgImage:source,size:size),marks:annotations,layout:layout).cgImage
 }
}

private final class PreviewResult {
 let key: PreviewKey
 let pixels: CGImage
 init(_ key: PreviewKey, _ pixels: CGImage) { self.key = key; self.pixels = pixels }
}

@MainActor final class GalleryPreviewStore {
 static let shared = GalleryPreviewStore()
 private let cache = NSCache<NSUUID,PreviewResult>()
 private let worker = OperationQueue()
 private final class Job {
  let token = UUID()
  let key: PreviewKey
  let operation = BlockOperation()
  var readers: [UUID:(PreviewResult) -> Void] = [:]
  init(_ key: PreviewKey) { self.key = key }
 }
 private var pending: [UUID:Job] = [:]
 // Only warm a small region, even when scrolling through years of captures.
 private var speculative: [UUID] = []

 init() {
  cache.countLimit = 160
  cache.totalCostLimit = 48 * 1024 * 1024
  worker.name = "Snapline.GalleryPreview"
  worker.qualityOfService = .utility
  worker.maxConcurrentOperationCount = 1
 }

 func clear() {
  worker.cancelAllOperations()
  pending.removeAll(); speculative.removeAll()
  cache.removeAllObjects()
 }

 func remove(_ id: UUID) {
  pending.removeValue(forKey:id)?.operation.cancel()
  speculative.removeAll { $0 == id }
  cache.removeObject(forKey:id as NSUUID)
 }

 fileprivate func detach(_ reader: UUID, from id: UUID) {
  guard let job = pending[id], job.readers.removeValue(forKey:reader) != nil,
        job.readers.isEmpty else { return }
  // An operation already drawing the image can finish and warm the cache.
  if !job.operation.isExecuting { remove(id) }
 }

 fileprivate func load(_ shot: Shot, reader: UUID? = nil, receive: ((PreviewResult) -> Void)? = nil) {
  let key = PreviewKey(shot)
  if let hit = cache.object(forKey:shot.id as NSUUID), key == hit.key {
   receive?(hit)
   return
  }
  if let job = pending[shot.id] {
   if key == job.key {
    if let reader {
     job.readers[reader] = receive
     job.operation.queuePriority = .high
     speculative.removeAll { $0 == key.id }
    }
    return
   }
   // A neighbor from an older list cannot displace a visible request.
   if reader == nil { return }
   remove(shot.id)
  }
  if reader == nil {
   // No speculative snapshots of large, not-yet-persisted originals.
   guard shot.original == nil else { return }
   if speculative.count >= 16 { remove(speculative[0]) }
   speculative.append(shot.id)
  }
  let job = Job(key)
  if let reader { job.readers[reader] = receive }
  job.operation.queuePriority = reader == nil ? .low : .high
  pending[key.id] = job
  let input = PreviewInput(shot)
  job.operation.addExecutionBlock { [weak self, token = job.token, id = key.id] in
   let pixels = autoreleasepool { input.render() }
   DispatchQueue.main.async { [weak self] in
    guard let self, let job = self.pending[id], job.token == token else { return }
    self.pending[id] = nil
    self.speculative.removeAll { $0 == id }
    guard let pixels else { return }
    let result = PreviewResult(job.key,pixels)
    self.cache.setObject(result,forKey:id as NSUUID,cost:pixels.bytesPerRow*pixels.height)
    for callback in job.readers.values { callback(result) }
   }
  }
  worker.addOperation(job.operation)
 }
}

@MainActor struct GalleryThumbnail: View {
 let shot: Shot
 let nearby: () -> [Shot]
 @State private var reader = UUID()
 @State private var showing: UUID?
 @State private var result: PreviewResult?

 init(shot: Shot, nearby: @escaping () -> [Shot] = { [] }) {
  self.shot = shot
  self.nearby = nearby
 }

 var body: some View {
  let key = PreviewKey(shot)
  ZStack {
   if let result, result.key == key {
    Image(decorative:result.pixels,scale:1).resizable().interpolation(.high).scaledToFit()
   } else {
    Color.clear.aspectRatio(shot.size.width/max(1,shot.size.height),contentMode:.fit)
   }
  }
  .onAppear {
   load()
   for neighbor in nearby() where neighbor.id != shot.id { GalleryPreviewStore.shared.load(neighbor) }
  }
  .onChange(of:key) { _ in if showing != nil { load() } }
  .onDisappear {
   if let showing { GalleryPreviewStore.shared.detach(reader,from:showing) }
   showing = nil
   result = nil
  }
 }

 private func load() {
  if let showing { GalleryPreviewStore.shared.detach(reader,from:showing) }
  showing = shot.id
  result = nil
  GalleryPreviewStore.shared.load(shot,reader:reader) { result = $0 }
 }
}

private extension GalleryPreviewStore {
 func schedulingTest(_ shot: Shot) -> Bool {
  worker.isSuspended = true
  defer { clear(); worker.isSuspended = false }
  for _ in 0..<32 { load(Shot(image:nil,directory:shot.directory,size:shot.size,name:"Neighbor")) }
  load(shot)
  guard pending.count == 16, let job = pending[shot.id], job.operation.queuePriority == .low else { return false }
  let first = UUID(), second = UUID()
  load(shot,reader:first) { _ in }
  load(shot,reader:second) { _ in }
  detach(first,from:shot.id)
  guard pending[shot.id] === job, job.operation.queuePriority == .high, job.readers.count == 1 else { return false }
  var edited = shot
  edited.marks = []
  load(edited,reader:second) { _ in }
  guard job.operation.isCancelled, pending[shot.id]?.key == PreviewKey(edited) else { return false }
  detach(second,from:shot.id)
  return pending[shot.id] == nil
 }
}

@MainActor func galleryPreviewTest() -> Bool {
 let store = HistoryStore(root:FileManager.default.temporaryDirectory.appendingPathComponent("Preview-\(UUID())"))
 defer { try? store.clear() }
 let size = CGSize(width:1024,height:512)
 let image = NSImage(size:size)
 image.lockFocus()
 NSColor.white.setFill()
 CGRect(origin:.zero,size:size).fill()
 image.unlockFocus()
 var shot = Shot(image:image,name:"Gallery")
 guard let plain = PreviewInput(shot).render(), plain.width == 512, plain.height == 256 else { return false }
 shot.marks = [Mark(tool:"drop.halffull",start:CGPoint(x:0.25,y:0.25),end:CGPoint(x:0.75,y:0.75))]
 guard (try? store.write(HistoryRecord(shot),original:image)) != nil else { return false }
 shot.directory = store.folder(shot.id)
 shot.original = nil
 // Reading a preview must never rely on the original.
 try? FileManager.default.removeItem(at:store.folder(shot.id).appendingPathComponent("original.png"))
 let previews = GalleryPreviewStore()
 defer { previews.clear() }
 var loaded: PreviewResult?
 previews.load(shot,reader:UUID()) { loaded = $0 }
 let deadline = Date().addingTimeInterval(3)
 while loaded == nil && Date() < deadline { RunLoop.current.run(until:Date().addingTimeInterval(0.01)) }
 guard let masked = loaded?.pixels else { return false }
 var cached: PreviewResult?
 previews.load(shot,reader:UUID()) { cached = $0 }
 guard cached === loaded else { return false }
 let rep = NSBitmapImageRep(cgImage:masked)
 guard let inside = rep.colorAt(x:256,y:128)?.usingColorSpace(.deviceRGB),
       let outside = rep.colorAt(x:10,y:10)?.usingColorSpace(.deviceRGB),
       inside.redComponent < 0.05, outside.redComponent > 0.95 else { return false }
 previews.clear()
 return previews.schedulingTest(shot)
}
