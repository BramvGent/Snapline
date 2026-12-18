import AppKit
import ImageIO
import Vision

// Search is opt-in by typing. Keep just recognized lines in memory, never
// another screenshot on disk. A single worker handles both decoding and OCR.
@MainActor final class HistorySearch {
 fileprivate struct Line: Sendable {
  let text: String
  let region: CGRect
  init(_ text: String, visionBounds: CGRect) {
   self.text = text
   region = CGRect(x:visionBounds.minX,y:1-visionBounds.maxY,width:visionBounds.width,height:visionBounds.height)
  }
 }
 private var lines: [UUID:[Line]] = [:]
 private(set) var revision = 0
 private var hits: [UUID:Line] = [:] { didSet { revision &+= 1 } }
 private var query = ""
 private var job: Task<Void,Never>?
 private let worker = DispatchQueue(label:"Snapline.HistorySearch",qos:.utility)

 private func hit(_ id: UUID, _ term: String) -> Line? {
  let term = term.trimmingCharacters(in:.whitespacesAndNewlines)
  guard term.count >= 2 else { return nil }
  if term == query { return hits[id] }
  return lines[id]?.first { $0.text.localizedCaseInsensitiveContains(term) }
 }
 func matches(_ id: UUID, query: String) -> Bool { hit(id,query) != nil }
 func region(_ id: UUID, query: String) -> CGRect? { hit(id,query)?.region }
 func snippet(_ id: UUID, query: String) -> String? {
  guard let text = hit(id,query)?.text else { return nil }
  let term = query.trimmingCharacters(in:.whitespacesAndNewlines)
  guard let range = text.range(of:term,options:.caseInsensitive,locale:.current) else { return text }
  let start = text.index(range.lowerBound,offsetBy:-16,limitedBy:text.startIndex) ?? text.startIndex
  let end = text.index(range.upperBound,offsetBy:48,limitedBy:text.endIndex) ?? text.endIndex
  return (start == text.startIndex ? "" : "…") + String(text[start..<end]) + (end == text.endIndex ? "" : "…")
 }

 func invalidate(_ id: UUID, in studio: Studio) {
  invalidate([id],in:studio)
 }
 func invalidate(_ ids: Set<UUID>, in studio: Studio) {
  for id in ids {
   lines[id] = nil
   if hits[id] != nil { hits[id] = nil }
  }
  if job != nil || (studio.section == "History" && !studio.search.isEmpty) { refresh(studio) }
 }
 func clear(_ studio: Studio) {
  job?.cancel(); job = nil
  lines.removeAll(); hits.removeAll(); query = ""
  studio.searchProgress = nil
 }

 private func eligible(_ studio: Studio) -> Bool {
  !studio.isPrivate && studio.privateDraft == nil && studio.section == "History" &&
  !studio.capturing && studio.markup == nil && studio.editorWindow?.isVisible == true &&
  studio.editorWindow?.isMiniaturized == false && query.count >= 2
 }

 func refresh(_ studio: Studio) {
  job?.cancel(); job = nil
  let next = studio.search.trimmingCharacters(in:.whitespacesAndNewlines)
  if query != next {
   query = next
   hits = next.count < 2 ? [:] : lines.compactMapValues { rows in
    rows.first { $0.text.localizedCaseInsensitiveContains(next) }
   }
  }
  guard eligible(studio) else {
   if studio.searchProgress != nil { studio.searchProgress = nil }
   return
  }
  let pending = studio.shots.lazy.map(\.id).filter { self.lines[$0] == nil }
  let ids = Array(pending)
  guard !ids.isEmpty else { studio.searchProgress = nil; return }
  studio.searchProgress = "Searching screenshot text…"
  job = Task { [weak self,weak studio] in
   do { try await Task.sleep(nanoseconds:350_000_000) } catch { return }
   guard let self, let studio else { return }
   var failed = 0
   for (offset,id) in ids.enumerated() {
    guard !Task.isCancelled else { return }
    guard eligible(studio) else { break }
    let result = await self.recognize(id,in:studio)
    // Every edit, deletion and query change cancels the previous job. Vision
    // can finish a cancelled request, so check again before publishing text.
    guard !Task.isCancelled else { return }
    guard eligible(studio) else { break }
    if let result {
     self.add(result,for:id)
    } else { failed += 1 }
    studio.searchProgress = "Searched \(offset+1) of \(ids.count) screenshots"
    if offset + 1 < ids.count {
     do { try await Task.sleep(nanoseconds:90_000_000) } catch { return }
    }
   }
   if failed > 0 && eligible(studio) { studio.status = "Some screenshot text couldn’t be read. Search again to retry." }
   studio.searchProgress = nil; job = nil
  }
 }

 fileprivate func add(_ result: [Line], for id: UUID) {
  lines[id] = result
  if query.count >= 2, let line = result.first(where:{ $0.text.localizedCaseInsensitiveContains(query) }) {
   hits[id] = line
  } else if hits[id] != nil { hits[id] = nil }
 }

 private func recognize(_ id: UUID, in studio: Studio) async -> [Line]? {
  guard let shot = studio.shots.first(where:{ $0.id == id }) else { return nil }
  let file = shot.directory?.appendingPathComponent("original.png")
  let memory = shot.original?.cgImage(forProposedRect:nil,context:nil,hints:nil)
  let pixels: CGImage? = await withCheckedContinuation { continuation in
   worker.async {
    continuation.resume(returning:autoreleasepool { Self.decode(file:file,memory:memory) })
   }
  }
  guard !Task.isCancelled, eligible(studio), let pixels,
        let safe = autoreleasepool(invoking:{ Self.searchImage(pixels,shot:shot,studio:studio) }) else { return nil }
  return await withCheckedContinuation { continuation in
   worker.async {
    continuation.resume(returning:autoreleasepool { Self.read(safe) })
   }
  }
 }

 // Retain enough resolution for small UI labels without decoding a gallery's
 // worth of Retina originals. ImageIO reads stored files off the main actor.
 nonisolated private static func decode(file: URL?, memory: CGImage?) -> CGImage? {
  let limit = 2304
  if let image = memory {
   let edge = max(image.width,image.height)
   guard edge > limit else { return image }
   let width = max(1,image.width*limit/edge), height = max(1,image.height*limit/edge)
   guard let context = CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,
          space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
   context.interpolationQuality = .high
   context.draw(image,in:CGRect(x:0,y:0,width:width,height:height))
   return context.makeImage()
  }
  guard let file, let source = CGImageSourceCreateWithURL(file as CFURL,nil) else { return nil }
  return CGImageSourceCreateThumbnailAtIndex(source,0,[
   kCGImageSourceCreateThumbnailFromImageAlways:true,
   kCGImageSourceShouldCacheImmediately:true,
   kCGImageSourceThumbnailMaxPixelSize:limit
  ] as CFDictionary)
 }

 // Notes already have their own searchable text. Omit their margin so Vision
 // boxes map directly to the capture. Use solid masks for cosmetic effects
 // too, since blurred text can still be recognizable. Never fall back to the
 // raw pixels if rendering fails.
 fileprivate static func searchImage(_ pixels: CGImage, shot: Shot, studio: Studio) -> CGImage? {
  guard !studio.isPrivate, studio.privateDraft == nil else { return nil }
  if shot.marks.isEmpty { return pixels }
  let size = shot.size
  guard size.width > 0, size.height > 0,
        abs(size.height * CGFloat(pixels.width) / size.width - CGFloat(pixels.height)) < 8 else { return nil }
  let marks = shot.marks.map { original in
   var mark = original
   if mark.tool == "number.circle" { mark.note = "" }
   if mark.tool == "aqi.medium" || mark.tool == "squareshape.split.3x3" { mark.tool = "drop.halffull" }
   return mark
  }
  let image = NSImage(cgImage:pixels,size:size)
  return studio.paint(image,marks:marks,cache:nil).cgImage
 }

 nonisolated private static func read(_ pixels: CGImage) -> [Line]? {
  guard min(pixels.width,pixels.height) >= 16 else { return [] }
  let request = VNRecognizeTextRequest()
  request.preferBackgroundProcessing = true
  request.recognitionLevel = .fast
  request.usesLanguageCorrection = false
  request.minimumTextHeight = 7 / Float(pixels.height)
  do { try VNImageRequestHandler(cgImage:pixels).perform([request]) } catch { return nil }
  return (request.results ?? []).compactMap { observation in
   guard let best = observation.topCandidates(1).first, best.confidence >= 0.3 else { return nil }
   return Line(best.string,visionBounds:observation.boundingBox)
  }
 }
}

@MainActor func historySearchSelfTest() -> Bool {
 let s = Studio()
 let image = NSImage(size:CGSize(width:120,height:80))
 image.lockFocus()
 NSColor.white.setFill(); CGRect(origin:.zero,size:image.size).fill()
 image.unlockFocus()
 s.add(image,name:"Example")
 guard let id = s.selected, let pixels = image.cgImage(forProposedRect:nil,context:nil,hints:nil) else { return false }
 let line = HistorySearch.Line("Change notification volume",visionBounds:CGRect(x:0.1,y:0.5,width:0.4,height:0.25))
 s.historySearch.add([line],for:id)
 s.search = "volume"
 guard s.visibleCaptures.count == 1, s.historySearch.region(id,query:"VOLUME")?.minY == 0.25,
       s.historySearch.snippet(id,query:"volume")?.contains("volume") == true else { return false }
 s.commit([Mark(tool:"drop.halffull",start:CGPoint(x:0.2,y:0.1),end:CGPoint(x:0.8,y:0.4))])
 guard s.visibleCaptures.isEmpty, s.historySearch.snippet(id,query:"volume") == nil,
       let masked = HistorySearch.searchImage(pixels,shot:s.shots[0],studio:s) else { return false }
 let result = NSBitmapImageRep(cgImage:masked)
 guard let covered = result.colorAt(x:result.pixelsWide/2,y:result.pixelsHigh/4)?.usingColorSpace(.deviceRGB),
       let visible = result.colorAt(x:result.pixelsWide/2,y:result.pixelsHigh*3/4)?.usingColorSpace(.deviceRGB),
       covered.redComponent < 0.05, visible.redComponent > 0.95,
       HistorySearch.searchImage(pixels,shot:s.shots[0],studio:Studio(isPrivate:true)) == nil else { return false }
 s.historySearch.add([line],for:id)
 s.remove(id)
 guard !s.historySearch.matches(id,query:"volume") else { return false }
 s.historySearch.add([line],for:id)
 s.clearHistory()
 return !s.historySearch.matches(id,query:"volume")
}

// Optional end-to-end Vision check, separate from the deterministic model
// tests so an unavailable language model never blocks ordinary capture.
extension HistorySearch {
 static func verifyRecognition() -> Bool {
  let studio = Studio()
  let image = NSImage(size:CGSize(width:650,height:200))
  image.lockFocus()
  NSColor.white.setFill()
  CGRect(origin:.zero,size:image.size).fill()
  let style: [NSAttributedString.Key:Any] = [.font:NSFont.systemFont(ofSize:34,weight:.medium),.foregroundColor:NSColor.black]
  ("Orchard" as NSString).draw(at:CGPoint(x:38,y:128),withAttributes:style)
  ("Mountain" as NSString).draw(at:CGPoint(x:38,y:32),withAttributes:style)
  image.unlockFocus()
  guard let pixels = image.cgImage(forProposedRect:nil,context:nil,hints:nil),
        let lines = read(pixels), lines.contains(where:{ $0.text.localizedCaseInsensitiveContains("Orchard") && $0.region.midY < 0.5 }) else { return false }
  let mask = Mark(tool:"drop.halffull",start:.zero,end:CGPoint(x:1,y:0.5))
  let shot = Shot(image:image,name:"Fixture",marks:[mask])
  guard let safe = searchImage(pixels,shot:shot,studio:studio), let visible = read(safe) else { return false }
  return !visible.contains(where:{ $0.text.localizedCaseInsensitiveContains("Orchard") }) &&
         visible.contains(where:{ $0.text.localizedCaseInsensitiveContains("Mountain") && $0.region.midY > 0.5 })
 }
}
