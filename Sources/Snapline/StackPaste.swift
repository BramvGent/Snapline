import AppKit
import Carbon.HIToolbox

@MainActor enum StackPaste {
 // Each image has two representations on the same item. A file-aware chat can read
 // all the URLs in order, while an image editor can request PNG bytes directly.
 @discardableResult static func write(_ pngs: [Data], to board: NSPasteboard) throws -> [DragExport] {
  guard !pngs.isEmpty else { throw CocoaError(.fileNoSuchFile) }
  let change = board.changeCount
  var files: [DragExport] = []
  do {
   for (index, png) in pngs.enumerated() {
    files.append(try DragExport(png:png,name:String(format:"Snapline-%03d.png",index + 1)))
   }
   guard publish(files,to:board,ifUnchanged:change) else { throw CocoaError(.fileWriteUnknown) }
  } catch {
   discard(files.map(\.url))
   throw error
  }
  return files
 }

 private static func publish(_ files: [DragExport], to board: NSPasteboard, ifUnchanged stamp: Int) -> Bool {
  let items = files.map { $0.pasteboardItem() }
  guard board.changeCount == stamp else { return false }
  board.clearContents()
  return board.writeObjects(items)
 }

 private static func discard(_ urls: [URL]) {
  for url in urls { try? FileManager.default.removeItem(at:url.deletingLastPathComponent()) }
 }

 private static func retire(_ urls: [URL], after change: Int) {
  DispatchQueue.main.asyncAfter(deadline:.now()+60) {
   if NSPasteboard.general.changeCount == change { retire(urls,after:change) }
   else { discard(urls) }
  }
 }

 // Stack rendering hands off fresh flattened images, just as Studio.copy does.
 private struct Images: @unchecked Sendable { let values: [NSImage] }
 private static let encoder = DispatchQueue(label:"Snapline stack PNG",qos:.userInitiated)
 private static var latest = UUID()

 static func deliver(_ images: [NSImage], prompt: String?, to target: NSRunningApplication?,
                     isCurrent: @escaping () -> Bool = { true }, didPaste: @escaping () -> Void = {}, completion: @escaping (String) -> Void) {
  guard !images.isEmpty else { completion("Choose at least one capture."); return }
  let request = UUID(), board = NSPasteboard.general, input = Images(values:images)
  let change = board.changeCount
  latest = request
  Task { @MainActor in
   let pngs: [Data] = await withCheckedContinuation { continuation in
    encoder.async {
     continuation.resume(returning:input.values.compactMap { image in autoreleasepool { Studio.pngData(image) } })
    }
   }
   @MainActor func unchanged(_ stamp: Int) -> Bool { latest == request && isCurrent() && board.changeCount == stamp }
   guard unchanged(change) else { completion("Clipboard changed. Stack paste cancelled."); return }
   guard pngs.count == input.values.count else { completion("Could not encode all captures."); return }
   let files: [DragExport]
   do { files = try write(pngs,to:board) }
   catch { completion("Could not copy the stack. \(error.localizedDescription)"); return }
   var stamp = board.changeCount
   // Some receivers defer reading files until after the paste. Leave the URLs
   // intact while the clipboard owns them. DragExport also cleans up on quit.
   defer { retire(files.map(\.url),after:stamp) }
   let text = prompt?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
   let copied = pngs.count == 1 ? "Image copied." : "\(pngs.count) images copied."
   let manual = copied + " Paste with ⌘V." + (text.isEmpty ? "" : " Copy instructions separately.")
   guard let target, target != .current, !target.isTerminated else { completion(manual); return }
   guard AXIsProcessTrusted() else { completion(manual + " Automatic paste needs Accessibility access."); return }
   if NSWorkspace.shared.frontmostApplication != target {
    // Don't pull focus back if the user moved on during encoding.
    guard NSWorkspace.shared.frontmostApplication == .current, target.activate(options:[]) else { completion(manual); return }
   }
   // Let the picker close and the shortcut's physical modifiers come up.
   for _ in 0..<40 {
    try? await Task.sleep(nanoseconds:30_000_000)
    guard unchanged(stamp) else { completion("Clipboard changed. Stack paste cancelled."); return }
    guard !target.isTerminated else { break }
    let front = NSWorkspace.shared.frontmostApplication
    if front == .current { continue }
    guard front == target else { break }
    guard ready(target) else { continue }
    let focus = text.isEmpty ? nil : focusedElement(target)
    guard unchanged(stamp), sendPaste(to:target) else { break }
    didPaste()
    guard !text.isEmpty else { completion("Paste requested for \(target.localizedName ?? "the active app")."); return }
    // Never replace a newer clipboard or paste text into a different field.
    try? await Task.sleep(nanoseconds:600_000_000)
    guard unchanged(stamp), ready(target), let focus, let current = focusedElement(target),
          CFEqual(focus,current), unchanged(stamp), ready(target) else {
     completion("Image paste requested. Copy instructions separately."); return
    }
    board.clearContents()
    guard board.setString(text,forType:.string) else { completion("Could not copy instructions."); return }
    let promptStamp = board.changeCount
    guard sendPaste(to:target) else { completion("Instructions copied. Paste with ⌘V."); return }
    // Leave the images ready for another paste, unless the user has copied something new.
    try? await Task.sleep(nanoseconds:600_000_000)
    if unchanged(promptStamp), publish(files,to:board,ifUnchanged:promptStamp) { stamp = board.changeCount }
    completion("Image and instruction pastes requested.")
    return
   }
   completion(manual)
  }
 }

 private static func ready(_ target: NSRunningApplication) -> Bool {
  let flags = CGEventSource.flagsState(.combinedSessionState)
  return !target.isTerminated && NSWorkspace.shared.frontmostApplication == target && AXIsProcessTrusted()
   && flags.intersection([.maskShift,.maskControl,.maskAlternate,.maskCommand]).isEmpty
   && !CGEventSource.keyState(.combinedSessionState,key:CGKeyCode(kVK_ANSI_V))
 }

 private static func focusedElement(_ target: NSRunningApplication) -> AXUIElement? {
  let app = AXUIElementCreateApplication(target.processIdentifier)
  AXUIElementSetMessagingTimeout(app,0.15)
  var element: CFTypeRef?
  guard AXUIElementCopyAttributeValue(app,kAXFocusedUIElementAttribute as CFString,&element) == .success,
        let element, CFGetTypeID(element) == AXUIElementGetTypeID() else { return nil }
  return (element as! AXUIElement)
 }

 private static func sendPaste(to target: NSRunningApplication) -> Bool {
  guard ready(target), let source = CGEventSource(stateID:.privateState),
        let down = CGEvent(keyboardEventSource:source,virtualKey:CGKeyCode(kVK_ANSI_V),keyDown:true),
        let up = CGEvent(keyboardEventSource:source,virtualKey:CGKeyCode(kVK_ANSI_V),keyDown:false) else { return false }
  down.flags = .maskCommand; up.flags = .maskCommand
  down.postToPid(target.processIdentifier); up.postToPid(target.processIdentifier)
  return true
 }
}
