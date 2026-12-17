import AppKit
import ImageIO

enum HistoryRetention: String, CaseIterable {
 case untilQuit = "Until Quit", week = "7 Days", month = "30 Days", forever = "Forever"

 func cutoff(now: Date = Date()) -> Date {
  switch self {
  case .untilQuit: return .distantFuture
  case .week: return now.addingTimeInterval(-7 * 86400)
  case .month: return now.addingTimeInterval(-30 * 86400)
  case .forever: return .distantPast
  }
 }
}

struct HistoryMark: Codable, Sendable {
 var id: UUID
 var tool: String
 var start: CGPoint
 var end: CGPoint
 var text: String
 var points: [CGPoint]
 var rgba: [CGFloat]
 var width: CGFloat
 var note: String
 var counterDiameter: CGFloat?

 init(_ mark: Mark) {
  id = mark.id; tool = mark.tool; start = mark.start; end = mark.end
  text = mark.text; points = mark.points; width = mark.width; note = mark.note; counterDiameter = mark.counterDiameter
  let color = mark.tint.usingColorSpace(.extendedSRGB) ?? .systemPurple.usingColorSpace(.extendedSRGB)!
  rgba = [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent]
 }

 var mark: Mark? {
  guard rgba.count == 4 else { return nil }
  return Mark(id:id,tool:tool,start:start,end:end,text:text,points:points,
              tint:NSColor(srgbRed:rgba[0],green:rgba[1],blue:rgba[2],alpha:rgba[3]),width:width,note:note,counterDiameter:counterDiameter)
 }
}

struct HistoryRecord: Codable, Sendable {
 var version = 1
 var id: UUID
 var name: String
 var date: Date
 var size: CGSize
 var marks: [HistoryMark]
 var savedURL: URL?

 init(_ shot: Shot) {
  id = shot.id; name = shot.name; date = shot.date; size = shot.size
  marks = shot.marks.map(HistoryMark.init); savedURL = shot.savedURL
 }
}

final class HistoryStore: Sendable {
 let root: URL
 let queue = DispatchQueue(label:"Snapline.History",qos:.utility)
 private var files: FileManager { .default }

 init(root: URL) { self.root = root }

 func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString,isDirectory:true) }

 func write(_ record: HistoryRecord, original: NSImage?) throws {
  let directory = folder(record.id)
  let picture = directory.appendingPathComponent("original.png")
  let metadata = directory.appendingPathComponent("capture.json")
  try files.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
  // Metadata is the last file published for a new capture.
  if !files.fileExists(atPath:picture.path) || !files.fileExists(atPath:directory.appendingPathComponent("thumbnail.png").path) {
   guard let original, let png = Studio.pngData(original),
         let source = CGImageSourceCreateWithData(png as CFData,nil),
         let thumbnail = CGImageSourceCreateThumbnailAtIndex(source,0,[
          kCGImageSourceCreateThumbnailFromImageAlways:true,
          kCGImageSourceThumbnailMaxPixelSize:512
         ] as CFDictionary),
         let preview = NSBitmapImageRep(cgImage:thumbnail).representation(using:.png,properties:[:])
   else { throw CocoaError(.fileWriteUnknown) }
   try png.write(to:picture,options:.atomic)
   try preview.write(to:directory.appendingPathComponent("thumbnail.png"),options:.atomic)
  }
  try JSONEncoder().encode(record).write(to:metadata,options:.atomic)
 }

 func load(_ retention: HistoryRetention, now: Date = Date()) -> [Shot] {
  if retention == .untilQuit { try? clear(); return [] }
  let cutoff = retention.cutoff(now:now)
  let directories = (try? files.contentsOfDirectory(at:root,includingPropertiesForKeys:[.creationDateKey])) ?? []
  return directories.compactMap { directory -> Shot? in
   guard let id = UUID(uuidString:directory.lastPathComponent) else { return nil }
   let metadata = directory.appendingPathComponent("capture.json")
   let record = (try? Data(contentsOf:metadata)).flatMap { try? JSONDecoder().decode(HistoryRecord.self,from:$0) }
   // Age out incomplete or damaged entries too, using the folder date if needed.
   let date = record?.date ?? (try? directory.resourceValues(forKeys:[.creationDateKey]))?.creationDate
   if let date, date < cutoff { try? remove(id); return nil }
   guard let record, record.version == 1, record.id == id else { return nil }
   let picture = directory.appendingPathComponent("original.png")
   let thumbnail = directory.appendingPathComponent("thumbnail.png")
   guard pngHeader(picture), pngHeader(thumbnail) else { return nil }
   guard record.size.width.isFinite, record.size.height.isFinite, record.size.width > 0, record.size.height > 0 else { return nil }
   let marks = record.marks.compactMap(\.mark)
   guard marks.count == record.marks.count else { return nil }
   return Shot(id:id,image:nil,directory:directory,size:record.size,name:record.name,date:record.date,marks:marks,savedURL:record.savedURL)
  }.sorted { ($0.date, $0.id.uuidString) > ($1.date, $1.id.uuidString) }
 }

 private func pngHeader(_ url: URL) -> Bool {
  guard let file = try? FileHandle(forReadingFrom:url) else { return false }
  defer { try? file.close() }
  guard let header = try? file.read(upToCount:24), header.count == 24,
        header.prefix(8).elementsEqual([137,80,78,71,13,10,26,10]),
        let length = try? file.seekToEnd(), length >= 45 else { return false }
  try? file.seek(toOffset:length - 12)
  return (try? file.read(upToCount:12)) == Data([0,0,0,0,73,69,78,68,174,66,96,130])
 }

 func remove(_ id: UUID) throws { try removeItem(folder(id)) }
 func clear() throws { try removeItem(root) }

 private func removeItem(_ url: URL) throws {
  do { try files.removeItem(at:url) }
  catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {}
 }
}

// The encoder owns this image copy and uses it only on the history queue.
private struct HistoryOriginal: @unchecked Sendable {
 let image: NSImage
 init?(_ source: NSImage?) {
  guard let image = source?.copy() as? NSImage else { return nil }
  self.image = image
 }
}

extension Studio {
 func loadHistory() {
  guard let historyStore else { return }
  let retention = historyRetention
  let revision = historyRevision
  historyStore.queue.async {
   let restored = historyStore.load(retention)
   DispatchQueue.main.async {
    guard self.historyRevision == revision else { return }
    self.shots.append(contentsOf:restored)
    self.pruneHistory()
    if self.selected == nil, !restored.isEmpty { self.section = "History" }
   }
  }
  historyExpiry = Timer.scheduledTimer(withTimeInterval:60,repeats:true) { [weak self] _ in
   Task { @MainActor in self?.pruneHistory() }
  }
 }

 func historyChanged(_ shot: Shot) {
  guard historyStore != nil, historyRetention != .untilQuit else { return }
  historyPending[shot.id] = shot
  historyDebounce?.cancel()
  let work = DispatchWorkItem { [weak self] in self?.flushHistory() }
  historyDebounce = work
  DispatchQueue.main.asyncAfter(deadline:.now() + 0.45,execute:work)
 }

 func flushHistory(includingActiveArea: Bool = false) {
  historyDebounce?.cancel()
  historyDebounce = nil
  guard let historyStore, !historyPending.isEmpty else { return }
  // Area crops are editable until Quick Markup closes. Only the final crop
  // belongs on disk, never the surrounding frozen display or an interim crop.
  let editing = !includingActiveArea && markupArea != nil ? selected : nil
  let updates = historyPending.values.filter { $0.id != editing }.map { (HistoryRecord($0), HistoryOriginal($0.original)) }
  historyPending = historyPending.filter { $0.key == editing }
  guard !updates.isEmpty else { return }
  historyStore.queue.async {
   for (record, original) in updates {
    do {
     try historyStore.write(record,original:original?.image)
     if original != nil {
      DispatchQueue.main.async {
       if let index = self.shots.firstIndex(where: { $0.id == record.id }) {
        let directory = historyStore.folder(record.id)
        if let image = self.shots[index].original, record.id == self.selected { Shot.adopt(image,directory:directory) }
        self.shots[index].directory = directory
        self.shots[index].original = nil
       }
      }
     }
    } catch { DispatchQueue.main.async { self.status = "Could not save capture history: \(error.localizedDescription)" } }
   }
  }
 }

 func deleteFromHistory(_ id: UUID) {
  historyPending.removeValue(forKey:id)
  guard let historyStore else { return }
  historyStore.queue.async {
   do { try historyStore.remove(id) }
   catch { DispatchQueue.main.async { self.status = "Could not delete capture history: \(error.localizedDescription)" } }
  }
 }

 func clearHistory() {
  stack.close(); stack.clear(); clipboardRequest = UUID()
  historyRevision += 1
  historyDebounce?.cancel()
  historyPending.removeAll()
  dismissPreview(); dismissMarkup(); markupRestore = nil; Shot.clearImageCaches(); resetRenderCaches()
  for pin in pins { pin.close() }; pins = []
  selected = nil; selectedMark = nil; shots = []; marks = []; undoStates = []; redoMarks = []
  clearCaptureSelection()
  guard let historyStore else { return }
  historyStore.queue.async {
   do { try historyStore.clear() }
   catch { DispatchQueue.main.async { self.status = "Could not clear capture history: \(error.localizedDescription)" } }
  }
 }

 func setHistoryRetention(_ retention: HistoryRetention) {
  historyRetention = retention
  if historyStore != nil { UserDefaults.standard.set(retention.rawValue,forKey:"historyRetention") }
  if retention == .untilQuit { clearHistory() }
  else {
   pruneHistory()
   for shot in shots where shot.directory == nil { historyChanged(shot) }
  }
 }

 func pruneHistory() {
  guard historyRetention != .untilQuit else { return }
  let cutoff = historyRetention.cutoff()
  for shot in shots where shot.date < cutoff { remove(shot.id) }
 }
}

func historySelfTest() -> Int {
 let root = FileManager.default.temporaryDirectory.appendingPathComponent("Snapline-History-\(UUID())")
 let store = HistoryStore(root:root)
 defer { try? store.clear() }
 var failures = 0
 func check(_ condition: @autoclosure () -> Bool, line: Int = #line) {
  if !condition() { failures += 1; print("FAIL: history check at line \(line)") }
 }
 do {
  let size = CGSize(width:48,height:24)
  let image = NSImage(size:size)
  image.lockFocus()
  NSColor.red.setFill()
  NSRect(origin:.zero,size:size).fill()
  image.unlockFocus()
  let now = Date()
  let export = root.appendingPathComponent("export.png")
  let mark = Mark(tool:"number.circle",start:CGPoint(x:0.1,y:0.2),end:CGPoint(x:0.8,y:0.7),
                  text:"1",points:[CGPoint(x:0.4,y:0.5)],tint:NSColor(srgbRed:0.1,green:0.2,blue:0.3,alpha:0.4),width:12,note:"Review this")
  var recent = Shot(image:image,name:"Recent",date:now,marks:[mark],savedURL:export)
  let old = Shot(image:image,name:"Old",date:now.addingTimeInterval(-8 * 86400))
  let broken = Shot(image:image,name:"Broken",date:now)
  let badImage = Shot(image:image,name:"Broken PNG",date:now)
  for shot in [old,recent,broken,badImage] { try store.write(HistoryRecord(shot),original:image) }
  try Data("broken".utf8).write(to:store.folder(broken.id).appendingPathComponent("capture.json"))
  try Data("broken".utf8).write(to:store.folder(badImage.id).appendingPathComponent("original.png"))
  recent.name = "Renamed"
  let picture = store.folder(recent.id).appendingPathComponent("original.png")
  let before = try FileManager.default.attributesOfItem(atPath:picture.path)[.systemFileNumber] as? NSNumber
  try store.write(HistoryRecord(recent),original:nil)
  let after = try FileManager.default.attributesOfItem(atPath:picture.path)[.systemFileNumber] as? NSNumber
  check(before != nil && before == after)
  let loaded = HistoryStore(root:root).load(.forever,now:now)
  check(loaded.map(\.id) == [recent.id,old.id])
  if let restored = loaded.first {
   check(restored.original == nil && restored.size == size && restored.name == recent.name && restored.date == now && restored.savedURL == export)
   let bitmap = restored.image?.tiffRepresentation.flatMap { NSBitmapImageRep(data:$0) }
   check(bitmap?.size == size && (bitmap?.colorAt(x:0,y:0)?.usingColorSpace(.deviceRGB)?.redComponent ?? 0) > 0.9)
   check(restored.thumbnail.isValid)
   if let result = restored.marks.first {
    check(result.id == mark.id && result.tool == mark.tool && result.start == mark.start && result.end == mark.end)
    check(result.width == mark.width && result.points == mark.points && result.text == mark.text && result.note == mark.note)
    check(zip(HistoryMark(result).rgba,HistoryMark(mark).rgba).allSatisfy { abs($0 - $1) < 0.001 })
   } else { check(false) }
  } else { check(false) }
  check(store.load(.week,now:now).map(\.id) == [recent.id])
  check(!FileManager.default.fileExists(atPath:store.folder(old.id).path))
  check(store.load(.untilQuit).isEmpty && !FileManager.default.fileExists(atPath:root.path))
 } catch {
  print("FAIL: history check threw \(error)")
  failures += 1
 }
 if failures == 0 { print("PASS: history round trip, lazy image restore, metadata-only updates, retention and corrupt entries") }
 return failures
}
