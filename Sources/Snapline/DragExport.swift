import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor struct DragExport {
 private static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Snapline-Drag-\(UUID().uuidString)",isDirectory:true)
 let png: Data
 let url: URL

 static func filename(_ name: String) -> String {
  let forbidden = CharacterSet.controlCharacters.union(CharacterSet(charactersIn:"/:"))
  let trimmed = name.components(separatedBy:forbidden).joined(separator:"-").trimmingCharacters(in:.whitespacesAndNewlines.union(CharacterSet(charactersIn:".")))
  let stem = trimmed.lowercased().hasSuffix(".png") ? String(trimmed.dropLast(4)) : trimmed
  // Bound UTF-8 bytes because Finder names can contain multibyte characters.
  var safe = ""
  var count = 0
  for character in stem {
   let bytes = String(character).utf8.count
   if count + bytes > 240 { break }
   safe.append(character); count += bytes
  }
  return (safe.isEmpty ? "Capture" : safe) + ".png"
 }

 init(png: Data, name: String) throws {
  let directory = Self.folder.appendingPathComponent(UUID().uuidString,isDirectory:true)
  try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
  url = directory.appendingPathComponent(Self.filename(name))
  do { try png.write(to:url,options:.atomic) }
  catch { try? FileManager.default.removeItem(at:directory); throw error }
  self.png = png
 }

 // Keep files available for apps that read the URL after the drop returns.
 static func cleanUp() { try? FileManager.default.removeItem(at:folder) }

 func pasteboardItem() -> NSPasteboardItem {
  let item = NSPasteboardItem()
  item.setString(url.absoluteString,forType:.fileURL)
  item.setData(png,forType:.png)
  return item
 }

 func itemProvider() -> NSItemProvider {
  let provider = NSItemProvider()
  provider.suggestedName = url.deletingPathExtension().lastPathComponent
  provider.registerObject(url as NSURL,visibility:.all)
  // SwiftUI can vend the PNG as a file or load its bytes from the same representation.
  provider.registerFileRepresentation(forTypeIdentifier:UTType.png.identifier,fileOptions:[],visibility:.all) { [url] complete in
   complete(url,false,nil)
   return nil
  }
  return provider
 }
}

extension Studio {
 func makeDragExport(_ id: UUID) -> DragExport? {
  if id == selected { finishNote() }
  guard let shot = shots.first(where:{$0.id == id}) else { return nil }
  // The open capture reuses the editor's render cache. Any other capture is read on its own (from disk if it is only in history),
  // so the open capture's image stays cached. Encoding stays synchronous: the drop needs the file when the drag begins.
  let open = id == selected
  guard let source = open ? image : shot.detachedImage else { status = "This capture's image could not be loaded"; return nil }
  guard let png = Studio.pngData(render(source,marks:shot.marks,cache:open ? resources(source) : nil)) else { return nil }
  do { return try DragExport(png:png,name:shot.name) }
  catch { status = error.localizedDescription; return nil }
 }
}

// Accept the first click even when another app is active over the floating panel.
struct CaptureDragSurface: NSViewRepresentable {
 var click: () -> Void
 var export: () -> DragExport?
 var started: () -> Void = {}
 var ended: (Bool) -> Void = { _ in }

 func makeNSView(context: Context) -> Surface { Surface() }
 func updateNSView(_ view: Surface, context: Context) { view.actions = self }

 final class Surface: NSView, NSDraggingSource {
  var actions: CaptureDragSurface?
  private var press: NSPoint?
  private var attempted = false

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) { press = event.locationInWindow; attempted = false }
  override func mouseUp(with event: NSEvent) {
   defer { press = nil }
   if press != nil, !attempted, bounds.contains(convert(event.locationInWindow,from:nil)) { actions?.click() }
  }
  override func mouseDragged(with event: NSEvent) {
   guard let press, !attempted, let actions else { return }
   let point = event.locationInWindow
   guard hypot(point.x-press.x,point.y-press.y) >= 4 else { return }
   attempted = true
   guard let export = actions.export() else { return }
   let item = NSDraggingItem(pasteboardWriter:export.pasteboardItem())
   let image = NSImage(data:export.png)
   let size = image?.size ?? bounds.size
   let scale = min(140/max(size.width,1),100/max(size.height,1),1)
   let location = convert(point,from:nil)
   let frame = NSRect(x:location.x-size.width*scale/2,y:location.y-size.height*scale/2,width:size.width*scale,height:size.height*scale)
   item.setDraggingFrame(frame,contents:image)
   actions.started()
   beginDraggingSession(with:[item],event:event,source:self)
  }
  func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
  func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
   press = nil
   actions?.ended(operation != [])
  }
 }
}
