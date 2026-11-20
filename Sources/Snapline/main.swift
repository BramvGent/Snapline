import SwiftUI
import AppKit
import ScreenCaptureKit
import Vision
import Carbon

struct Mark: Identifiable { let id = UUID(); var tool: String; var start: CGPoint; var end: CGPoint; var text: String = "Note"; var points: [CGPoint] = []; var tint: NSColor = .systemPurple; var width: CGFloat = 4; var note: String = "" }
struct Shot: Identifiable { let id = UUID(); var image: NSImage; var name: String; var date = Date(); var marks: [Mark] = []; var redo: [[Mark]] = []; var undo: [[Mark]] = []; var savedURL: URL? }
struct CapturePreferences: Codable {
 var destination = "Thumbnail"
 var copyAutomatically = true
 var delay = 0
 var includeCursor = false
 var windowShadow = true
}
struct CaptureWorkflow: Codable {
 var modes = Dictionary(uniqueKeysWithValues: ["Area", "Window", "Fullscreen"].map { ($0, CapturePreferences()) })
 var corner = "Bottom right"
 var duration = 4
 var thumbnailWidth = 220
 var sound = false
}
struct CaptureShortcut: Codable, Equatable {
 var key: String
 var code: UInt16
 var modifiers: UInt
 var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }
 var label: String { (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "") + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "") + key.uppercased() }
 static let defaults: [String: CaptureShortcut] = ["Area": .init(key: "2", code: 19, modifiers: NSEvent.ModifierFlags([.command,.shift]).rawValue), "Window": .init(key: "3", code: 20, modifiers: NSEvent.ModifierFlags([.command,.shift]).rawValue), "Fullscreen": .init(key: "4", code: 21, modifiers: NSEvent.ModifierFlags([.command,.shift]).rawValue)]
}
final class GlobalShortcuts {
 var handler: EventHandlerRef?
 var refs: [EventHotKeyRef] = []
 var actions: [UInt32: String] = [:]
 var fire: ((String) -> Void)?
 init() {
  var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
  InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
   guard let event, let context else { return OSStatus(eventNotHandledErr) }
   var id = EventHotKeyID()
   guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr, id.signature == 0x534E4150 else { return OSStatus(eventNotHandledErr) }
   let owner = Unmanaged<GlobalShortcuts>.fromOpaque(context).takeUnretainedValue()
   if let action = owner.actions[id.id] { owner.fire?(action) }
   return noErr
  }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
 }
 func register(_ shortcuts: [String: CaptureShortcut]) -> [String] {
  clear()
  var failures: [String] = []
  for (index, action) in ["Area", "Window", "Fullscreen"].enumerated() {
   guard let shortcut = shortcuts[action] else { continue }
   var modifiers: UInt32 = 0
   if shortcut.flags.contains(.command) { modifiers |= UInt32(cmdKey) }
   if shortcut.flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
   if shortcut.flags.contains(.option) { modifiers |= UInt32(optionKey) }
   if shortcut.flags.contains(.control) { modifiers |= UInt32(controlKey) }
   var ref: EventHotKeyRef?
   let id = UInt32(index + 1)
   if RegisterEventHotKey(UInt32(shortcut.code), modifiers, EventHotKeyID(signature: 0x534E4150, id: id), GetApplicationEventTarget(), 0, &ref) == noErr, let ref { refs.append(ref); actions[id] = action }
   else { failures.append(action) }
  }
  return failures
 }
 func clear() { refs.forEach { UnregisterEventHotKey($0) }; refs.removeAll(); actions.removeAll() }
 deinit { clear(); if let handler { RemoveEventHandler(handler) } }
}
@MainActor final class Studio: ObservableObject {
 // One studio for the window and the menu bar item, so both act on the same captures.
 static let shared = Studio()
 @Published var shots: [Shot] = []
 @Published var selected: UUID?
 @Published var marks: [Mark] = [] { didSet { if let i = shots.firstIndex(where: {$0.id == selected}) { shots[i].marks = marks } } }
 @Published var redoMarks: [[Mark]] = [] { didSet { if let i = shots.firstIndex(where: {$0.id == selected}) { shots[i].redo = redoMarks } } }
 @Published var tool = "arrow.up.right"
 @Published var section = "Workspace"
 @Published var status = "Ready"
 @Published var settings = false
 @Published var padding: Double = 36
 @Published var radius: Double = 12
 @Published var shadow = true
 @Published var background = 0
 @Published var delay = 0
 @Published var workflow = CaptureWorkflow() { didSet { if let data = try? JSONEncoder().encode(workflow) { UserDefaults.standard.set(data, forKey: "captureWorkflow") } } }
 @Published var settingsMode = "Area"
 weak var editorWindow: NSWindow?
 var preview: NSPanel?
 var previewDismissal: DispatchWorkItem?
 func dismissPreview() { previewDismissal?.cancel(); previewDismissal = nil; preview?.orderOut(nil); preview = nil }
 func showEditor(_ id: UUID) {
  dismissPreview(); select(id); settings = false
  NSApp.unhide(nil); editorWindow?.deminiaturize(nil); editorWindow?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
 }
 func showPreview(_ shot: Shot, screen: NSScreen?, copied: Bool) {
  dismissPreview()
  let width = CGFloat(workflow.thumbnailWidth)
  let panel = NSPanel(contentRect: NSRect(x:0,y:0,width:width,height:210), styleMask:[.borderless,.nonactivatingPanel], backing:.buffered, defer:false)
  panel.isReleasedWhenClosed = false; panel.level = .floating; panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]; panel.backgroundColor = .clear; panel.isOpaque = false; panel.hasShadow = true
  panel.contentView = NSHostingView(rootView: CapturePreview(image:shot.image, copied:copied, edit:{ [weak self] in self?.showEditor(shot.id) }, copy:{ [weak self] in self?.select(shot.id); return self?.copy() ?? false }, save:{ [weak self] in self?.showEditor(shot.id); self?.save() }, dismiss:{ [weak self] in self?.dismissPreview() }))
  let frame = (screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x:0,y:0,width:1200,height:800)
  panel.setFrameOrigin(NSPoint(x:workflow.corner.contains("right") ? frame.maxX-width-20 : frame.minX+20, y:workflow.corner.contains("Top") ? frame.maxY-230 : frame.minY+20))
  preview = panel; panel.orderFrontRegardless()
  if workflow.duration > 0 { let work = DispatchWorkItem { [weak self] in self?.dismissPreview() }; previewDismissal = work; DispatchQueue.main.asyncAfter(deadline:.now()+Double(workflow.duration),execute:work) }
 }
 @Published var selectedMark: UUID?
 @Published var lineWidth: Double = 4
 var undoStates: [[Mark]] = [] { didSet { if let i = shots.firstIndex(where: {$0.id == selected}) { shots[i].undo = undoStates } } }
 func commit(_ next: [Mark]) { undoStates.append(marks); marks = next; redoMarks = []; lastStyleEdit = nil }
 var lastStyleEdit: (id: UUID, at: Date)?
 // Applies a color or width change to the selected mark right away. Dragging a slider or the color wheel is one undo step, not dozens.
 func applyStyle(_ change: (inout Mark) -> Void) {
  guard let id = selectedMark, let i = marks.firstIndex(where:{$0.id == id}) else { return }
  var next = marks; change(&next[i])
  if let last = lastStyleEdit, last.id == id, Date().timeIntervalSince(last.at) < 1.2, !undoStates.isEmpty { marks = next } else { commit(next) }
  lastStyleEdit = (id, Date())
 }
 func deleteMark() {
  guard let id = selectedMark else { return }
  var next = marks.filter {$0.id != id}
  // Close the gap so the remaining numbers stay 1, 2, 3 and the next one placed does not repeat.
  let order = next.indices.filter { next[$0].tool == "number.circle" }.sorted { (Int(next[$0].text) ?? 0) < (Int(next[$1].text) ?? 0) }
  for (n, i) in order.enumerated() { next[i].text = String(n+1) }
  commit(next); selectedMark = nil
 }
 // Which numbered note is under a point of the exported canvas (points, origin top-left): its row in the notes column, or its circle on the capture.
 func numberedNote(at p: CGPoint) -> UUID? {
  guard let im = image else { return nil }
  if p.x >= im.size.width {
   var top: CGFloat = 24
   for row in noteLayout(im.size,marks:marks).rows { if p.y >= top-8 && p.y <= top+row.height+8 { return row.mark.id }; top += row.height+16 }
   return nil
  }
  return marks.reversed().first { $0.tool == "number.circle" && hypot($0.start.x*im.size.width-p.x,$0.start.y*im.size.height-p.y) <= 20 }?.id
 }
 func restyle() { guard let i = marks.firstIndex(where: {$0.id == selectedMark}) else { return }; var next = marks; next[i].tint = NSColor(color); next[i].width = lineWidth; if next[i].tool == "textformat" { next[i].text = text }; commit(next) }
 @Published var text = "Add your note"
 @Published var color: Color = markPink
 @Published var shortcuts = CaptureShortcut.defaults
 @Published var recording: String? { didSet { if recording != nil { globalShortcuts.clear() } else { _ = globalShortcuts.register(shortcuts) } } }
 @Published var shortcutMessage = "Click a shortcut, then press a new combination. Escape cancels."
 @Published var search = ""
 let globalShortcuts = GlobalShortcuts()
 var keyMonitor: Any?
 init() {
  if let data = UserDefaults.standard.data(forKey:"captureWorkflow"), let saved = try? JSONDecoder().decode(CaptureWorkflow.self,from:data) { workflow = saved }
  if let data = UserDefaults.standard.data(forKey: "captureShortcuts"), let saved = try? JSONDecoder().decode([String: CaptureShortcut].self, from: data), Set(saved.keys) == Set(CaptureShortcut.defaults.keys) { shortcuts = saved }
 }
 func persistShortcuts() { if let data = try? JSONEncoder().encode(shortcuts) { UserDefaults.standard.set(data, forKey: "captureShortcuts") } }
 func updateShortcuts(_ proposed: [String: CaptureShortcut]) -> Bool {
  let failed = globalShortcuts.register(proposed)
  guard failed.isEmpty else {
   _ = globalShortcuts.register(shortcuts)
   shortcutMessage = "Shortcut unavailable for \(failed.joined(separator: ", ")). Choose a combination not used by another app."
   return false
  }
  shortcuts = proposed; persistShortcuts(); return true
 }
 func installKeyboard() {
  guard keyMonitor == nil else { return }
  globalShortcuts.fire = { [weak self] action in
   Task { @MainActor [weak self] in
    guard let self, self.recording == nil, !(NSApp.isActive && self.settings) else { return }
    self.capture(action)
   }
  }
  let failed = globalShortcuts.register(shortcuts)
  if !failed.isEmpty { shortcutMessage = "Global shortcuts unavailable for \(failed.joined(separator: ", ")). Choose new combinations in Settings."; status = shortcutMessage }
  keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
   guard let self else { return event }
   let flags = event.modifierFlags.intersection([.command,.shift,.option,.control])
   if let action = self.recording {
    if event.keyCode == 53 { self.recording = nil; return nil }
    guard !flags.intersection([.command,.control,.option]).isEmpty, let key = event.charactersIgnoringModifiers?.lowercased(), key.count == 1, key.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) }) else { self.shortcutMessage = "Use a letter or number with Command, Control or Option."; return nil }
    let candidate = CaptureShortcut(key: key, code: event.keyCode, modifiers: flags.rawValue)
    if self.shortcuts.contains(where: { $0.key != action && $0.value.code == candidate.code && $0.value.modifiers == candidate.modifiers }) { self.shortcutMessage = "That combination is already assigned to another capture."; return nil }
    if flags == .command && ["o","v","c","s","z","q","w",","].contains(key) || flags == [.command,.shift] && key == "z" { self.shortcutMessage = "That combination is reserved for a standard app action."; return nil }
    var proposed = self.shortcuts; proposed[action] = candidate
    if self.updateShortcuts(proposed) { self.recording = nil; self.shortcutMessage = "Shortcut saved. Works in every app." }; return nil
   }
   if self.settings { return event }
   if flags.isEmpty, self.section == "Workspace", self.image != nil, let window = NSApp.keyWindow, window.title == "Snapline", !(window.firstResponder is NSTextView) {
    if event.keyCode == 51 || event.keyCode == 117 { if self.selectedMark != nil { self.deleteMark(); return nil } }
    else if event.keyCode == 53 { if self.selectedMark != nil { self.selectedMark = nil; return nil } }
    else if let key = event.charactersIgnoringModifiers?.lowercased(), let tool = tools.first(where:{$0.key == key}) { self.tool = tool.icon; return nil }
   }
   if let action = self.shortcuts.first(where: { $0.value.code == event.keyCode && $0.value.modifiers == flags.rawValue })?.key { if !event.isARepeat { self.capture(action) }; return nil }
   return event
  }
 }
 func select(_ id: UUID) { guard let shot = shots.first(where: {$0.id == id}) else { return }; selected = id; marks = shot.marks; redoMarks = shot.redo; undoStates = shot.undo; selectedMark = nil; section = "Workspace" }
 func remove(_ id: UUID) { shots.removeAll {$0.id == id}; if selected == id { selected = nil; marks = []; redoMarks = []; if let next = shots.first { select(next.id) } }; status = "Capture removed from this session" }
 func paste() { guard let im = NSImage(pasteboard: .general) else { status = "No image on the clipboard"; return }; add(im, name: "Clipboard image") }
 func undo() { if let previous = undoStates.popLast() { redoMarks.append(marks); marks = previous; selectedMark = nil; lastStyleEdit = nil } }
 func redo() { if let next = redoMarks.popLast() { undoStates.append(marks); marks = next; selectedMark = nil } }
 var savedURL: URL? { shots.first(where: {$0.id == selected})?.savedURL }
 func revealSavedImage() { if let url = savedURL { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
 var image: NSImage? { shots.first(where: {$0.id == selected})?.image }
 @Published var capturing = false
 var pins: [NSWindow] = []
 func load(_ url: URL) { guard let image = NSImage(contentsOf: url) else { status = "This file could not be opened"; return }; add(image, name: url.deletingPathExtension().lastPathComponent) }
 func add(_ image: NSImage, name: String) { let s = Shot(image: image, name: name); shots.insert(s, at: 0); selected = s.id; marks = []; redoMarks = []; undoStates = []; selectedMark = nil; section = "Workspace"; status = "Capture ready. Kept until you quit." }
 func open() { let p = NSOpenPanel(); p.allowedContentTypes = [.png,.jpeg,.heic,.tiff]; if p.runModal() == .OK, let url = p.url { load(url) } }
 func capture(_ mode: String) {
  guard !capturing else { return }; capturing = true
  let preferences = workflow.modes[mode] ?? CapturePreferences()
  settingsMode = mode
  if editorWindow == nil { editorWindow = NSApp.windows.first(where: { $0.title == "Snapline" }) }
  let wasActive = NSApp.isActive
  let previousApp = NSWorkspace.shared.frontmostApplication
  let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation,$0.frame,false) })
  dismissPreview()
  status = preferences.delay > 0 ? "Capturing \(mode.lowercased()) in \(preferences.delay) seconds…" : "Preparing \(mode.lowercased()) capture…"
  let windows = NSApp.windows.filter { $0.isVisible }; windows.forEach {$0.orderOut(nil)}
  DispatchQueue.main.asyncAfter(deadline: .now() + Double(preferences.delay) + 0.4) {
   let temp = FileManager.default.temporaryDirectory.appendingPathComponent("Snapline-\(UUID()).png")
   let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
   var arguments = mode == "Area" ? ["-i","-s"] : mode == "Window" ? ["-i","-w"] : ["-m"]
   if preferences.includeCursor { arguments.append("-C") }
   if mode == "Window" && !preferences.windowShadow { arguments.append("-o") }
   p.arguments = arguments + ["-x",temp.path]
   DispatchQueue.global(qos: .userInitiated).async {
    let failure: String?
    do { try p.run(); p.waitUntilExit(); failure = p.terminationStatus == 0 ? nil : "Capture cancelled or Screen Recording permission needed" }
    catch { failure = error.localizedDescription }
    DispatchQueue.main.async {
     defer { try? FileManager.default.removeItem(at: temp) }
     self.capturing = false
     if failure == nil, let image = NSImage(contentsOf: temp) {
      self.add(image, name: "\(mode) capture")
      let copied = preferences.copyAutomatically && self.copy()
      if self.workflow.sound { NSSound(named:"Pop")?.play() }
      if preferences.destination == "Editor", let id = self.selected { self.showEditor(id) }
      else {
       if wasActive { NSApp.deactivate() } else { previousApp?.activate(options:[]) }
       self.status = copied ? "Copied to clipboard. Click the thumbnail to edit." : "Capture added to this session"
       if preferences.destination == "Thumbnail", let shot = self.shots.first { self.showPreview(shot,screen:screen,copied:copied) }
      }
     } else {
      windows.forEach { $0.orderFront(nil) }
      if wasActive { self.editorWindow?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps:true) }
      self.status = failure ?? "No image captured. Press Escape to cancel area or window selection."
     }
    }
   }
  }
 }

 func output(extra: Mark? = nil) -> NSImage? {
 guard let im = image else { return nil }
 return render(im, marks: marks.filter { $0.id != extra?.id } + (extra.map { [$0] } ?? []))
 }
 // Numbered notes are listed in a white column to the right of the image, so they never cover the capture.
 static let noteStyle: [NSAttributedString.Key: Any] = [.font:NSFont.systemFont(ofSize:17),.foregroundColor:NSColor(calibratedWhite:0.08,alpha:1)]
 struct NoteLayout { var canvas: NSSize; var panel: CGFloat; var rows: [(mark: Mark, height: CGFloat)] }
 func noteLayout(_ size: NSSize, marks: [Mark]) -> NoteLayout {
  let noted = marks.filter { $0.tool == "number.circle" && !$0.note.isEmpty }.sorted { (Int($0.text) ?? 0) < (Int($1.text) ?? 0) }
  guard !noted.isEmpty else { return NoteLayout(canvas:size,panel:0,rows:[]) }
  // As wide as the longest note needs, within limits; longer notes wrap.
  let widest = noted.map { ceil(($0.note as NSString).size(withAttributes:Studio.noteStyle).width) }.max() ?? 0
  let panel = min(380,max(220,widest+86))
  let rows = noted.map { m in (mark:m,height:max(28,ceil((m.note as NSString).boundingRect(with:NSSize(width:panel-84,height:.greatestFiniteMagnitude),options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:Studio.noteStyle).height))) }
  let needed = rows.reduce(CGFloat(48)) { $0 + $1.height } + CGFloat(rows.count-1)*16
  return NoteLayout(canvas:NSSize(width:size.width+panel,height:max(size.height,needed)),panel:panel,rows:rows)
 }
 func canvasSize(extra: Mark? = nil) -> NSSize {
  guard let im = image else { return .zero }
  return noteLayout(im.size,marks:marks.filter { $0.id != extra?.id } + (extra.map { [$0] } ?? [])).canvas
 }
 func render(_ im: NSImage, marks: [Mark]) -> NSImage {
 let size = im.size
 let layout = noteLayout(size,marks:marks)
 let canvas = layout.canvas
 let lift = canvas.height-size.height
 let pixels = im.cgImage(forProposedRect:nil,context:nil,hints:nil)
 let density = pixels.map { CGFloat($0.width)/max(1,size.width) } ?? 1
 let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:Int((canvas.width*density).rounded()),pixelsHigh:Int((canvas.height*density).rounded()),bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
 bitmap.size = canvas
 NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:bitmap)
 if layout.panel > 0 { NSColor.white.setFill(); NSRect(origin:.zero,size:canvas).fill() }
 im.draw(in:NSRect(x:0,y:lift,width:size.width,height:size.height))
 NSGraphicsContext.current?.cgContext.saveGState(); NSBezierPath(rect:NSRect(x:0,y:lift,width:size.width,height:size.height)).addClip()
 for m in marks {
 let a = CGPoint(x:m.start.x*size.width,y:lift+(1-m.start.y)*size.height), b = CGPoint(x:m.end.x*size.width,y:lift+(1-m.end.y)*size.height)
 let r = NSRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(a.x-b.x),height:abs(a.y-b.y))
 m.tint.setStroke(); m.tint.setFill()
 let path = NSBezierPath(); path.lineWidth = m.width; path.lineCapStyle = .round; path.lineJoinStyle = .round
 switch m.tool {
 case "pencil":
 // Freehand strokes are drawn as a curve through the midpoints of the sampled points, so they come out round instead of as visible straight segments.
 let pts = m.points.map { CGPoint(x:$0.x*size.width,y:lift+(1-$0.y)*size.height) }
 if let first = pts.first {
 path.move(to:first)
 if pts.count < 3 { pts.dropFirst().forEach { path.line(to:$0) } } else {
 var from = first
 for i in 1..<pts.count-1 {
 let control = pts[i], mid = CGPoint(x:(pts[i].x+pts[i+1].x)/2,y:(pts[i].y+pts[i+1].y)/2)
 path.curve(to:mid,controlPoint1:CGPoint(x:from.x+(control.x-from.x)*2/3,y:from.y+(control.y-from.y)*2/3),controlPoint2:CGPoint(x:mid.x+(control.x-mid.x)*2/3,y:mid.y+(control.y-mid.y)*2/3))
 from = mid
 }
 path.line(to:pts[pts.count-1])
 }
 // A single click leaves a dot.
 if pts.count == 1 || pts.allSatisfy({ $0 == first }) { path.line(to:first) }
 path.stroke()
 }
 case "rectangle": path.appendRect(r); path.stroke()
 case "circle": path.appendOval(in:r); path.stroke()
 case "rectangle.fill": r.fill()
 case "highlighter": m.tint.withAlphaComponent(0.28).setFill(); r.fill()
 case "textformat": (m.text as NSString).draw(at:CGPoint(x:a.x,y:a.y-28),withAttributes:[.font:Studio.textFont(m),.foregroundColor:m.tint])
 case "number.circle": badge(m,center:a,diameter:32)
 case "drop.halffull": NSColor.black.setFill(); r.fill()
 default:
 path.move(to:a);path.line(to:b)
 if m.tool != "line.diagonal" { let angle = atan2(b.y-a.y,b.x-a.x); let l = max(14,m.width*4); path.move(to:CGPoint(x:b.x-l*cos(angle-0.5),y:b.y-l*sin(angle-0.5)));path.line(to:b);path.line(to:CGPoint(x:b.x-l*cos(angle+0.5),y:b.y-l*sin(angle+0.5))) };path.stroke()
 }
 }
 NSGraphicsContext.current?.cgContext.restoreGState()
 if layout.panel > 0 {
 NSColor(calibratedWhite:0.9,alpha:1).setFill(); NSRect(x:size.width,y:0,width:1,height:canvas.height).fill()
 var top = canvas.height-24
 for row in layout.rows {
 badge(row.mark,center:CGPoint(x:size.width+34,y:top-14),diameter:28)
 (row.mark.note as NSString).draw(in:NSRect(x:size.width+60,y:top-3-row.height,width:layout.panel-84,height:row.height),withAttributes:Studio.noteStyle)
 top -= row.height+16
 }
 }
 NSGraphicsContext.restoreGraphicsState(); let result = NSImage(size:canvas); result.addRepresentation(bitmap); return result
 }
 func badge(_ m: Mark, center: CGPoint, diameter: CGFloat) {
 let circle = NSBezierPath(ovalIn:NSRect(x:center.x-diameter/2,y:center.y-diameter/2,width:diameter,height:diameter))
 m.tint.setFill(); circle.fill()
 // White and yellow circles get a dark digit and a thin edge so they stay readable on any background.
 let rgb = m.tint.usingColorSpace(.deviceRGB)
 let light = rgb.map { 0.299*$0.redComponent+0.587*$0.greenComponent+0.114*$0.blueComponent > 0.72 } ?? false
 if light { NSColor(calibratedWhite:0,alpha:0.35).setStroke(); circle.lineWidth = 1; circle.stroke() }
 let style: [NSAttributedString.Key: Any] = [.font:NSFont.boldSystemFont(ofSize:diameter*(m.text.count > 1 ? 0.5 : 0.62)),.foregroundColor:light ? NSColor(calibratedWhite:0.1,alpha:1) : NSColor.white]
 let size = (m.text as NSString).size(withAttributes:style)
 (m.text as NSString).draw(at:CGPoint(x:center.x-size.width/2,y:center.y-size.height/2),withAttributes:style)
 }
 static func textFont(_ m: Mark) -> NSFont { NSFont.boldSystemFont(ofSize:max(14,m.width*5)) }
 func save() { guard let im = output(),let t = im.tiffRepresentation,let rep = NSBitmapImageRep(data:t),let data = rep.representation(using:.png,properties:[:]) else {return}; let p = NSSavePanel();p.allowedContentTypes = [.png];p.nameFieldStringValue = "Snapline-\(Int(Date().timeIntervalSince1970)).png"; if p.runModal() == .OK,let url=p.url { do {try data.write(to:url); if let i = shots.firstIndex(where: {$0.id == selected}) { shots[i].savedURL = url }; status="Saved to \(url.path)"} catch {status=error.localizedDescription} } }
 @discardableResult func copy() -> Bool { guard let im=output() else{return false}; NSPasteboard.general.clearContents(); let success = NSPasteboard.general.writeObjects([im]);status = success ? "Copied to clipboard" : "Clipboard unavailable. Your capture is still in this session."; return success }
 func pin() { guard let im=output() else{return};let w=NSWindow(contentRect:NSRect(x:100,y:100,width:480,height:320),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false);w.title="Pinned capture";w.level = .floating; let view=NSImageView();view.image=im;view.imageScaling = .scaleProportionallyUpOrDown;w.contentView=view;w.isReleasedWhenClosed=false;w.makeKeyAndOrderFront(nil);pins.append(w);status="Pinned above other windows" }
 func ocr() { guard let im=image,let cg=im.cgImage(forProposedRect:nil,context:nil,hints:nil) else{return}; let request=VNRecognizeTextRequest();do {try VNImageRequestHandler(cgImage:cg).perform([request]);let text=(request.results ?? []).compactMap{$0.topCandidates(1).first?.string}.joined(separator:"\n");NSPasteboard.general.clearContents();NSPasteboard.general.setString(text,forType:.string);status=text.isEmpty ? "No text found" : "Recognized text copied"}catch{status=error.localizedDescription} }
}
// Interface tokens. See DESIGN.md for the reasoning behind them.
let ink = Color(red:0.09,green:0.07,blue:0.23)
let muted = Color(red:0.42,green:0.40,blue:0.53)
let surface = Color(red:0.96,green:0.953,blue:0.988)
let rule = Color(red:0.886,green:0.87,blue:0.945)
let violet = Color(red:0.45,green:0.42,blue:0.92)
let markPink = Color(red:1,green:0.18,blue:0.576)
let amber = Color(red:0.96,green:0.6,blue:0.22)
let mint = Color(red:0.07,green:0.79,blue:0.61)
let stage = Color(red:0.11,green:0.095,blue:0.2)
let stageLight = Color(red:0.985,green:0.982,blue:0.996)
let tile = Color(red:0.93,green:0.92,blue:0.97)
// One accent hue. `accentFill` sits behind white text; `accentTint` is its near-white partner for outlines and tiles.
let accentFill = violet
let accentTint = Color(red:0.9,green:0.89,blue:0.98)
func display(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font { .system(size:size,weight:weight).width(.expanded) }

let swatches: [(String, Color)] = [
 ("Pink", markPink), ("Red", Color(red:0.95,green:0.2,blue:0.18)), ("Orange", Color(red:1,green:0.54,blue:0.12)),
 ("Yellow", Color(red:1,green:0.8,blue:0)), ("Green", Color(red:0.16,green:0.75,blue:0.35)),
 ("Blue", Color(red:0.04,green:0.52,blue:1)), ("Violet", Color(red:0.357,green:0.18,blue:1)),
 ("Black", Color(red:0.05,green:0.05,blue:0.07)), ("White", Color.white)
]
let tools: [(icon: String, title: String, key: String, hint: String)] = [
 ("cursorarrow","Select","v","Click a mark to select it, drag to move it"),
 ("arrow.up.right","Arrow","a","Drag from the tail to the point"),
 ("rectangle","Rectangle","r","Drag to outline an area"),
 ("circle","Ellipse","o","Drag to circle an area"),
 ("line.diagonal","Line","l","Drag to draw a straight line"),
 ("rectangle.fill","Fill","f","Drag to cover an area with color"),
 ("highlighter","Highlight","h","Drag over what you want to stand out"),
 ("number.circle","Counter","n","Click to place the next number and type its note. Click a number or its note to edit or delete it"),
 ("pencil","Draw","d","Drag to draw freehand"),
 ("textformat","Text","t","Click where the text should start, then type. Click text with Select to change it"),
 ("drop.halffull","Redact","x","Drag to black out an area for good")
]

struct QuietButtonStyle: ButtonStyle {
 var dark = false
 @Environment(\.isEnabled) private var enabled
 func makeBody(configuration: Configuration) -> some View {
  configuration.label.font(.system(size:12,weight:.medium)).lineLimit(1)
   .padding(.horizontal,11).frame(height:28)
   .foregroundStyle(dark ? Color.white : ink)
   .background(dark ? Color.white.opacity(configuration.isPressed ? 0.26 : 0.13) : (configuration.isPressed ? surface : Color.white))
   .clipShape(RoundedRectangle(cornerRadius:7))
   .overlay(RoundedRectangle(cornerRadius:7).stroke(dark ? Color.white.opacity(0.18) : rule,lineWidth:1))
   .opacity(enabled ? 1 : 0.4)
 }
}
struct SignalButtonStyle: ButtonStyle {
 @Environment(\.isEnabled) private var enabled
 func makeBody(configuration: Configuration) -> some View {
  configuration.label.font(.system(size:12,weight:.semibold)).lineLimit(1)
   .padding(.horizontal,13).frame(height:28)
   .foregroundStyle(Color.white).background(accentFill)
   .clipShape(RoundedRectangle(cornerRadius:7))
   .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.8 : 1)
 }
}
struct Keycap: View {
 var text: String
 var onColor = false
 var body: some View {
  Text(text).font(.system(size:10,weight:.semibold)).monospacedDigit().lineLimit(1).fixedSize()
   .padding(.horizontal,6).frame(height:18)
   .foregroundStyle(onColor ? Color.white : muted)
   .background(onColor ? Color.white.opacity(0.22) : surface)
   .clipShape(RoundedRectangle(cornerRadius:5))
   .overlay(RoundedRectangle(cornerRadius:5).stroke(onColor ? Color.clear : rule,lineWidth:1))
 }
}
struct Segmented<T: Hashable>: View {
 var options: [(String, T)]
 @Binding var selection: T
 var body: some View {
  HStack(spacing:2) {
   ForEach(options.indices,id:\.self) { i in
    let on = options[i].1 == selection
    Button { selection = options[i].1 } label: {
     Text(options[i].0).font(.system(size:11,weight:on ? .semibold : .regular)).lineLimit(1)
      .frame(maxWidth:.infinity).frame(height:22)
      .foregroundStyle(on ? Color.white : muted)
      .background(on ? ink : Color.clear)
      .clipShape(RoundedRectangle(cornerRadius:5)).contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
   }
  }.padding(2).background(surface).clipShape(RoundedRectangle(cornerRadius:7)).overlay(RoundedRectangle(cornerRadius:7).stroke(rule,lineWidth:1))
 }
}
// A fine static noise tile, generated once and laid over the stage so the gradient does not band.
let grain: NSImage = {
 let side = 160
 let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:side,pixelsHigh:side,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
 if let data = rep.bitmapData { for i in 0..<(side*side) { let v = UInt8.random(in:0...255); let a = UInt8.random(in:0...38); let lit = UInt8(Int(v)*Int(a)/255); data[i*4] = lit; data[i*4+1] = lit; data[i*4+2] = lit; data[i*4+3] = a } }
 let image = NSImage(size:NSSize(width:side/2,height:side/2)); image.addRepresentation(rep); return image
}()
// The stage: near white, with a barely-there wash of the accent hue and a little grain.
struct StageBackdrop: View {
 var body: some View {
  Canvas { context, size in
   let full = Path(CGRect(origin:.zero,size:size))
   let reach = max(size.width,size.height)*1.15
   context.fill(full,with:.color(stageLight))
   context.fill(full,with:.radialGradient(Gradient(colors:[violet.opacity(0.11),violet.opacity(0.04),violet.opacity(0)]),center:CGPoint(x:size.width*0.1,y:0),startRadius:0,endRadius:reach))
  }
  .overlay(Image(nsImage:grain).resizable(resizingMode:.tile).opacity(0.3).blendMode(.multiply))
  .accessibilityHidden(true)
 }
}

struct ContentView: View {
 @StateObject var s=Studio.shared
 @State var dragStart: CGPoint?
 @State var drawing: [CGPoint] = []
 @State var draft: Mark?
 @State var moveOriginal: Mark?
 @State var editingNote: UUID?
 @State var pressedNote: UUID?
 @State var noteDraft = ""
 @FocusState var noteFocused: Bool
 func editsInline(_ mark: Mark) -> Bool { mark.tool == "number.circle" || mark.tool == "textformat" }
 func beginNote(_ mark: Mark) { s.selectedMark = mark.id; editingNote = mark.id; noteDraft = mark.tool == "textformat" ? mark.text : mark.note; DispatchQueue.main.async { noteFocused = true } }
 func deleteNote() { guard let id = editingNote else { return }; editingNote = nil; noteFocused = false; s.selectedMark = id; s.deleteMark() }
 func finishNote(save: Bool = true) {
  guard let id = editingNote else { return }
  editingNote = nil; noteFocused = false
  guard let i = s.marks.firstIndex(where:{$0.id == id}) else { return }
  let typed = noteDraft.trimmingCharacters(in:.whitespaces)
  if s.marks[i].tool == "textformat" {
   // Text that ends up empty is removed, so cancelled or cleared text leaves nothing invisible behind.
   let final = save ? typed : s.marks[i].text
   if final.isEmpty { s.selectedMark = id; s.deleteMark() }
   else if final != s.marks[i].text { var next = s.marks; next[i].text = final; s.commit(next) }
  } else if save, s.marks[i].note != typed { var next = s.marks; next[i].note = typed; s.commit(next) }
 }
 // While you type, the canvas previews the text or note live.
 var noteBeingEdited: Mark? {
  guard var m = s.marks.first(where:{$0.id == editingNote}) else { return nil }
  let typed = noteDraft.trimmingCharacters(in:.whitespaces)
  if m.tool == "textformat" { m.text = typed } else { m.note = typed }
  return m
 }
 var body: some View {
  HStack(spacing:0) {
   sidebar
   Rectangle().fill(rule).frame(width:1)
   VStack(spacing:0) {
    topBar
    Rectangle().fill(rule).frame(height:1)
    if s.section == "History" { history } else { workspace }
    Rectangle().fill(rule).frame(height:1)
    statusBar
   }
  }
  .frame(minWidth:1080,minHeight:720).background(Color.white).foregroundStyle(ink).preferredColorScheme(.light)
  .tint(violet).buttonStyle(QuietButtonStyle())
  .sheet(isPresented:$s.settings) { settings.foregroundStyle(ink).preferredColorScheme(.light).tint(violet).buttonStyle(QuietButtonStyle()) }
  .onAppear { s.installKeyboard(); if CommandLine.arguments.contains("--demo") {
   let demo = NSImage(size:NSSize(width:1000,height:620));demo.lockFocus();NSColor(calibratedRed:0.95,green:0.96,blue:0.99,alpha:1).setFill();NSRect(x:0,y:0,width:1000,height:620).fill()
   ("A clearer way to share an idea." as NSString).draw(at:NSPoint(x:90,y:430),withAttributes:[.font:NSFont.systemFont(ofSize:38,weight:.bold),.foregroundColor:NSColor.darkGray])
   ("Capture. Mark it up. Make your point." as NSString).draw(at:NSPoint(x:90,y:370),withAttributes:[.font:NSFont.systemFont(ofSize:22),.foregroundColor:NSColor.gray])
   NSColor.white.setFill();NSBezierPath(roundedRect:NSRect(x:90,y:90,width:820,height:220),xRadius:18,yRadius:18).fill();demo.unlockFocus();s.add(demo,name:"Example capture")
   s.commit([Mark(tool:"rectangle",start:CGPoint(x:0.07,y:0.23),end:CGPoint(x:0.84,y:0.39),tint:.systemPurple,width:4),Mark(tool:"arrow.up.right",start:CGPoint(x:0.5,y:0.72),end:CGPoint(x:0.35,y:0.43),tint:.systemRed,width:5),Mark(tool:"number.circle",start:CGPoint(x:0.14,y:0.62),end:CGPoint(x:0.14,y:0.62),text:"1",tint:NSColor(markPink),note:"Note goes here"),Mark(tool:"number.circle",start:CGPoint(x:0.14,y:0.74),end:CGPoint(x:0.14,y:0.74),text:"2",tint:NSColor(markPink)),Mark(tool:"pencil",start:CGPoint(x:0.62,y:0.6),end:CGPoint(x:0.62,y:0.6),points:[CGPoint(x:0.62,y:0.6),CGPoint(x:0.7,y:0.56),CGPoint(x:0.78,y:0.6),CGPoint(x:0.8,y:0.7),CGPoint(x:0.74,y:0.78),CGPoint(x:0.64,y:0.78),CGPoint(x:0.59,y:0.7),CGPoint(x:0.63,y:0.61)],tint:NSColor(markPink),width:4)])
  }; if CommandLine.arguments.contains("--history") { s.section = "History" }; if CommandLine.arguments.contains("--settings") { s.settings = true }; if CommandLine.arguments.contains("--self-test") { selfTest() }; screenshotIfNeeded() }
  .onChange(of:s.settings) { if !$0 { s.recording = nil } }
  .onChange(of:s.selected) { _ in editingNote = nil }
  .background(Group {
   Button(""){s.open()}.keyboardShortcut("o")
   Button(""){s.paste()}.keyboardShortcut("v")
   Button(""){s.save()}.keyboardShortcut("s").disabled(s.image == nil)
   Button(""){s.undo()}.keyboardShortcut("z").disabled(s.undoStates.isEmpty)
   Button(""){s.redo()}.keyboardShortcut("z",modifiers:[.command,.shift]).disabled(s.redoMarks.isEmpty)
   Button(""){s.settings = true}.keyboardShortcut(",")
  }.hidden())
 }

 // MARK: Sidebar: capture first, then everything taken this session.
 var sidebar: some View {
  VStack(alignment:.leading,spacing:0) {
   HStack(spacing:9) {
    ZStack { RoundedRectangle(cornerRadius:8).fill(accentTint).frame(width:28,height:28).overlay(RoundedRectangle(cornerRadius:8).stroke(rule,lineWidth:1)); Image(systemName:"viewfinder").font(.system(size:15,weight:.bold)).foregroundStyle(violet) }.accessibilityHidden(true)
    Text("Snapline").font(display(17,.heavy)).lineLimit(1).fixedSize()
    Text("beta").font(.system(size:10,weight:.medium)).foregroundStyle(muted)
   }.padding(.bottom,18)
   captureButton("Area","Capture area","rectangle.dashed",primary:true)
   captureButton("Window","Capture window","macwindow")
   captureButton("Fullscreen","Capture screen","display")
   HStack {
    Text("This session").font(.system(size:12,weight:.semibold))
    Text("\(s.shots.count)").font(.system(size:11)).monospacedDigit().foregroundStyle(muted)
    Spacer()
    Button { s.section = s.section == "History" ? "Workspace" : "History" } label: {
     Image(systemName:"square.grid.2x2").font(.system(size:12,weight:.medium)).frame(width:26,height:24)
      .foregroundStyle(s.section == "History" ? Color.white : muted)
      .background(s.section == "History" ? ink : Color.clear).clipShape(RoundedRectangle(cornerRadius:6)).contentShape(Rectangle())
    }.buttonStyle(.plain).help("Browse, search and rename all captures").accessibilityLabel("Browse all captures")
   }.padding(.top,18).padding(.bottom,6)
   if s.shots.isEmpty {
    Text("Captures appear here and stay until you quit.").font(.system(size:11)).foregroundStyle(muted).lineSpacing(3).fixedSize(horizontal:false,vertical:true).padding(.top,2)
    Spacer(minLength:8)
   } else {
    ScrollView { LazyVStack(spacing:2) { ForEach(s.shots) { sessionRow($0) } } }
   }
   Button { s.settings = true } label: {
    HStack(spacing:8) { Image(systemName:"gearshape").frame(width:18); Text("Settings"); Spacer(); Keycap(text:"⌘,") }
     .font(.system(size:12,weight:.medium)).padding(.horizontal,8).frame(height:32).contentShape(Rectangle())
   }.buttonStyle(.plain).padding(.top,8)
  }.padding(.horizontal,14).padding(.top,46).padding(.bottom,10).frame(width:252).background(surface)
 }
 func captureButton(_ mode:String,_ title:String,_ icon:String,primary:Bool=false)->some View {
  Button { s.capture(mode) } label: {
   HStack(spacing:9) {
    Image(systemName:icon).font(.system(size:13,weight:.semibold)).frame(width:18)
    Text(title).font(.system(size:13,weight:primary ? .semibold : .medium)).lineLimit(1)
    Spacer(minLength:4)
    Keycap(text:s.shortcuts[mode]?.label ?? "",onColor:primary)
   }
   .padding(.horizontal,11).frame(height:primary ? 40 : 34)
   .foregroundStyle(primary ? Color.white : ink)
   .background(primary ? AnyShapeStyle(accentFill) : AnyShapeStyle(Color.white))
   .clipShape(RoundedRectangle(cornerRadius:9))
   .overlay(RoundedRectangle(cornerRadius:9).stroke(primary ? Color.clear : rule,lineWidth:1))
   .contentShape(Rectangle())
  }.buttonStyle(.plain).disabled(s.capturing).padding(.bottom,6)
 }
 func sessionRow(_ shot: Shot) -> some View {
  let on = shot.id == s.selected && s.section == "Workspace"
  return Button { s.select(shot.id) } label: {
   HStack(spacing:9) {
    Image(nsImage:shot.image).resizable().aspectRatio(contentMode:.fit).frame(width:44,height:30).background(tile)
     .clipShape(RoundedRectangle(cornerRadius:5))
     .overlay(RoundedRectangle(cornerRadius:5).stroke(on ? violet : rule,lineWidth:on ? 2 : 1))
    VStack(alignment:.leading,spacing:1) {
     Text(shot.name).font(.system(size:12,weight:on ? .semibold : .regular)).lineLimit(1)
     Text(shot.date,style:.time).font(.system(size:10)).foregroundStyle(muted)
    }
    Spacer(minLength:0)
    if shot.savedURL == nil { Circle().fill(amber).frame(width:6,height:6).help("Not saved yet").accessibilityLabel("Not saved") }
   }.padding(6).background(on ? Color.white : Color.clear).clipShape(RoundedRectangle(cornerRadius:8)).contentShape(Rectangle())
  }.buttonStyle(.plain).contextMenu { Button("Delete capture",role:.destructive){ s.remove(shot.id) } }
 }
 func nameBinding(_ id: UUID) -> Binding<String> {
  Binding(get:{ s.shots.first(where:{$0.id == id})?.name ?? "" },set:{ name in if let i = s.shots.firstIndex(where:{$0.id == id}) { s.shots[i].name = name } })
 }

 // MARK: Top bar: what you are looking at, and how to get it out.
 var topBar: some View {
  HStack(spacing:8) {
   if s.section == "History" {
    Text("All captures").font(display(15))
    Text("Kept in memory until you quit. Save a PNG to keep one.").font(.system(size:12)).foregroundStyle(muted).lineLimit(1).padding(.leading,6)
   } else if let shot = s.shots.first(where:{$0.id == s.selected}) {
    TextField("Capture name",text:nameBinding(shot.id)).textFieldStyle(.plain).font(display(15)).frame(width:230).help("Click to rename")
    Text("\(Int(shot.image.size.width)) × \(Int(shot.image.size.height)) px" + ({ let c = s.canvasSize(); return c == shot.image.size ? "" : ", \(Int(c.width)) × \(Int(c.height)) with notes" })()).font(.system(size:12)).monospacedDigit().foregroundStyle(muted).lineLimit(1).fixedSize()
    HStack(spacing:5) { Circle().fill(shot.savedURL == nil ? amber : mint).frame(width:6,height:6); Text(shot.savedURL == nil ? "Not saved" : "Saved") }
     .font(.system(size:12)).foregroundStyle(muted).fixedSize().padding(.leading,6)
     .help(shot.savedURL == nil ? "Kept in memory only. Save a PNG to keep it after you quit." : "Saved. Save again to include later edits.")
   } else {
    Text("No capture open").font(display(15)).foregroundStyle(muted)
   }
   Spacer(minLength:12)
   Button { s.open() } label: { Label("Open image",systemImage:"photo.badge.plus") }.help("Open an image file (⌘O)")
   if s.section != "History" {
    Button { s.copy() } label: { Label("Copy",systemImage:"doc.on.doc") }.disabled(s.image == nil).help("Copy with annotations")
    Button { s.save() } label: { Label("Save PNG",systemImage:"square.and.arrow.down") }.buttonStyle(SignalButtonStyle()).disabled(s.image == nil).help("Save a PNG at original resolution (⌘S)")
   }
  }.padding(.horizontal,16).padding(.top,30).padding(.bottom,10).background(Color.white)
 }

 // MARK: Workspace
 var workspace: some View {
  HStack(spacing:0) {
   stageView.frame(maxWidth:.infinity,maxHeight:.infinity)
   Rectangle().fill(rule).frame(width:1)
   inspector.frame(width:236).background(Color.white)
  }
 }
 var stageView: some View {
  ZStack {
   StageBackdrop()
   if let image=s.image {
    let live = draft ?? noteBeingEdited
    let canvas = s.canvasSize(extra:live)
    GeometryReader { g in
    // The image occupies the top-left of the canvas; any notes column sits to its right.
    let iw = g.size.width*image.size.width/max(1,canvas.width), ih = g.size.height*image.size.height/max(1,canvas.height)
    Image(nsImage:s.output(extra:live) ?? image).resizable().frame(width:g.size.width,height:g.size.height)
    .overlay(alignment:.topLeading) { if editingNote == nil, draft == nil, let mark = s.marks.first(where: {$0.id == s.selectedMark}), mark.tool != "number.circle" { Circle().fill(Color.white).frame(width:12,height:12).overlay(Circle().stroke(violet,lineWidth:3)).shadow(color:.black.opacity(0.3),radius:2).position(x:mark.start.x*iw,y:mark.start.y*ih) } }
    .overlay(alignment:.topLeading) { if let mark = s.marks.first(where: {$0.id == s.selectedMark}), mark.tool == "number.circle" { let d = 32*iw/image.size.width+8; Circle().stroke(violet,lineWidth:2).frame(width:d,height:d).position(x:mark.start.x*iw,y:mark.start.y*ih) } }
    .overlay(alignment:.topLeading) { if let mark = s.marks.first(where: {$0.id == editingNote}) {
     let scale = iw/image.size.width, isText = mark.tool == "textformat"
     HStack(spacing:6) {
      TextField(isText ? "Type your text" : "Note goes here",text:$noteDraft).textFieldStyle(.plain).font(.system(size:13)).foregroundStyle(ink).focused($noteFocused)
       .onSubmit { finishNote() }.onExitCommand { finishNote(save:false) }
       .padding(.horizontal,12).frame(width:230,height:30).background(Color.white).clipShape(Capsule())
       .overlay(Capsule().stroke(violet,lineWidth:1.5))
      Button { deleteNote() } label: {
       Image(systemName:"trash").font(.system(size:12,weight:.semibold)).foregroundStyle(Color(red:0.82,green:0.16,blue:0.2)).frame(width:30,height:30)
        .background(Color.white).clipShape(Circle()).overlay(Circle().stroke(rule,lineWidth:1)).contentShape(Circle())
      }.buttonStyle(.plain).help(isText ? "Delete this text" : "Delete this number and its note").accessibilityLabel(isText ? "Delete this text" : "Delete this number and its note")
     }.shadow(color:ink.opacity(0.18),radius:8,y:3)
      .offset(x:min(isText ? mark.start.x*iw : mark.start.x*iw+16*scale+10,max(0,g.size.width-266)),y:isText ? mark.start.y*ih+30*scale+6 : mark.start.y*ih-15)
    } }
    .contentShape(Rectangle())
    .gesture(DragGesture(minimumDistance:0).onChanged { v in
     if editingNote != nil { finishNote() }
     if pressedNote != nil { return }
     // A press on a note in the column (any tool), or on a number with the Counter tool, selects that note instead of drawing.
     let inColumn = v.startLocation.x > iw
     if draft == nil, moveOriginal == nil, inColumn || s.tool == "number.circle",
        let hit = s.numberedNote(at:CGPoint(x:v.startLocation.x/g.size.width*canvas.width,y:v.startLocation.y/g.size.height*canvas.height)) { pressedNote = hit; return }
     guard !inColumn, v.startLocation.y <= ih else { return }
     let a = CGPoint(x:min(1,max(0,v.startLocation.x/iw)),y:min(1,max(0,v.startLocation.y/ih)))
     let b = CGPoint(x:min(1,max(0,v.location.x/iw)),y:min(1,max(0,v.location.y/ih)))
     if s.tool == "cursorarrow" {
      if moveOriginal == nil { if let m = s.marks.reversed().first(where: { m in var r = CGRect(x:min(m.start.x,m.end.x),y:min(m.start.y,m.end.y),width:abs(m.start.x-m.end.x),height:abs(m.start.y-m.end.y)); if m.tool == "textformat" { let t = (m.text as NSString).size(withAttributes:[.font:Studio.textFont(m)]); r = CGRect(x:m.start.x,y:m.start.y+(28-t.height)/image.size.height,width:t.width/image.size.width,height:t.height/image.size.height) }; return r.insetBy(dx:-0.025,dy:-0.025).contains(a) }) { s.selectedMark = m.id; moveOriginal = m } else { s.selectedMark = nil } }
      if var m = moveOriginal { let dx = b.x-a.x, dy = b.y-a.y; m.start.x += dx; m.start.y += dy; m.end.x += dx; m.end.y += dy; m.points = m.points.map { CGPoint(x:$0.x+dx,y:$0.y+dy) }; draft = m }
     } else {
      if s.tool == "pencil" { if drawing.isEmpty { drawing.append(a) }; drawing.append(b) }
      draft = Mark(tool:s.tool,start:a,end:b,text:s.tool == "number.circle" ? String(s.marks.filter {$0.tool == "number.circle"}.count+1) : "",points:drawing,tint:NSColor(s.color),width:s.lineWidth)
     }
    }.onEnded { v in
     // Clicking the canvas takes the keyboard back from the name field, so tool keys and Delete work.
     if !noteFocused { NSApp.keyWindow?.makeFirstResponder(nil) }
     if let id = pressedNote { pressedNote = nil; draft = nil; drawing = []; moveOriginal = nil; if let m = s.marks.first(where:{$0.id == id}) { beginNote(m) }; return }
     if let d = draft { if let original = moveOriginal {
      // A click without a drag on a number reopens its note; a real drag moves the mark.
      if abs(v.translation.width)+abs(v.translation.height) > 3 { var next = s.marks; if let i = next.firstIndex(where: {$0.id == original.id}) { next[i] = d }; s.commit(next) }
      else if editsInline(original) { beginNote(original) }
     } else { s.commit(s.marks + [d]); s.selectedMark = d.id; if editsInline(d) { beginNote(d) } } }
     draft = nil; drawing = []; moveOriginal = nil
    })
   }.aspectRatio(canvas.width / max(1,canvas.height), contentMode: .fit).overlay(Rectangle().stroke(rule,lineWidth:1)).shadow(color:ink.opacity(0.16),radius:22,y:10).padding(.horizontal,32).padding(.top,28).padding(.bottom,88) } else { emptyStage }
  }
  .overlay(alignment:.bottom) { dock.padding(.bottom,18) }
  .clipped()
  .onDrop(of:[.fileURL],isTargeted:nil){providers in guard let p=providers.first else{return false};_ = p.loadObject(ofClass:URL.self){url,_ in if let url {Task{@MainActor in s.load(url)}}};return true}
 }
 // The empty stage is a selection marquee, because that is the first thing you do here.
 var emptyStage: some View {
  GeometryReader { g in
   let w = max(320,min(480,g.size.width-96)), h: CGFloat = 236
   let x = (g.size.width-w)/2, y = max(40,(g.size.height-h)/2-34)
   ZStack(alignment:.topLeading) {
    Path { p in
     for gx in [x,x+w] { p.move(to:CGPoint(x:gx,y:0)); p.addLine(to:CGPoint(x:gx,y:g.size.height)) }
     for gy in [y,y+h] { p.move(to:CGPoint(x:0,y:gy)); p.addLine(to:CGPoint(x:g.size.width,y:gy)) }
    }.stroke(rule,lineWidth:1).accessibilityHidden(true)
    Rectangle().fill(Color.white.opacity(0.6)).overlay(Rectangle().stroke(accentTint,lineWidth:1.5)).frame(width:w,height:h).offset(x:x,y:y).accessibilityHidden(true)
    ForEach(0..<4,id:\.self) { i in Rectangle().fill(Color.white).frame(width:8,height:8).overlay(Rectangle().stroke(violet,lineWidth:1.5)).position(x:i % 2 == 0 ? x : x+w,y:i < 2 ? y : y+h) }.accessibilityHidden(true)
    Text("\(Int(w)) × \(Int(h))").font(.system(size:10,weight:.semibold)).monospacedDigit().foregroundStyle(Color.white).padding(.horizontal,6).frame(height:18).background(accentFill).offset(x:x-1,y:y-24).accessibilityHidden(true)
    VStack(spacing:10) {
     Text("Drag out an area to capture it").font(display(19)).foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.7)
     Text("Or open an image, paste one with ⌘V,\nor drop a file anywhere on this stage.").font(.system(size:12)).foregroundStyle(muted).multilineTextAlignment(.center).lineSpacing(4)
     HStack(spacing:8) {
      Button { s.capture("Area") } label: { HStack(spacing:8) { Text("Capture area"); Keycap(text:s.shortcuts["Area"]?.label ?? "",onColor:true) } }.buttonStyle(SignalButtonStyle()).disabled(s.capturing)
      Button { s.open() } label: { Text("Open image") }
     }.padding(.top,8)
    }.padding(.horizontal,20).frame(width:w,height:h).offset(x:x,y:y)
   }
  }
 }
 var dock: some View {
  HStack(spacing:2) {
   ForEach(tools,id:\.icon) { t in
    Button { s.tool = t.icon } label: {
     Image(systemName:t.icon).font(.system(size:14,weight:.medium)).frame(width:34,height:34)
      .foregroundStyle(s.tool == t.icon ? Color.white : ink)
      .background(s.tool == t.icon ? AnyShapeStyle(accentFill) : AnyShapeStyle(Color.clear))
      .clipShape(RoundedRectangle(cornerRadius:9)).contentShape(Rectangle())
    }.buttonStyle(.plain).help("\(t.title) (\(t.key.uppercased()))").accessibilityLabel(t.title).accessibilityAddTraits(s.tool == t.icon ? .isSelected : [])
   }
   Rectangle().fill(rule).frame(width:1,height:20).padding(.horizontal,6)
   dockAction("arrow.uturn.backward","Undo (⌘Z)",s.undoStates.isEmpty) { s.undo() }
   dockAction("arrow.uturn.forward","Redo (⇧⌘Z)",s.redoMarks.isEmpty) { s.redo() }
  }.padding(6).background(Color.white).clipShape(RoundedRectangle(cornerRadius:15)).overlay(RoundedRectangle(cornerRadius:15).stroke(rule,lineWidth:1)).shadow(color:ink.opacity(0.12),radius:16,y:6)
 }
 func dockAction(_ icon:String,_ title:String,_ off:Bool,_ action:@escaping ()->Void)->some View {
  Button(action:action) { Image(systemName:icon).font(.system(size:14,weight:.medium)).frame(width:34,height:34).foregroundStyle(ink).opacity(off ? 0.3 : 1).contentShape(Rectangle()) }
   .buttonStyle(.plain).disabled(off).help(title).accessibilityLabel(title)
 }

 // MARK: Inspector
 func heading(_ title:String)->some View { Text(title).font(.system(size:12,weight:.semibold)) }
 var inspector: some View {
  VStack(alignment:.leading,spacing:10) {
   heading("Style")
   LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:6),count:5),spacing:8) {
    ForEach(swatches.indices,id:\.self) { i in
     Button { s.color = swatches[i].1 } label: {
      Circle().fill(swatches[i].1).frame(width:22,height:22)
       .overlay(Circle().stroke(rule,lineWidth:1))
       .padding(4).overlay(Circle().stroke(ink,lineWidth:s.color == swatches[i].1 ? 2 : 0))
     }.buttonStyle(.plain).help(swatches[i].0).accessibilityLabel(swatches[i].0).accessibilityAddTraits(s.color == swatches[i].1 ? .isSelected : [])
    }
    ColorPicker("Custom color",selection:$s.color,supportsOpacity:false).labelsHidden().frame(width:30,height:22).help("Custom color")
   }
   HStack(spacing:8) {
    Text("Width")
    Slider(value:Binding(get:{ s.lineWidth },set:{ s.lineWidth = $0.rounded() }),in:2...18).controlSize(.small)
    Text("\(Int(s.lineWidth))").monospacedDigit().foregroundStyle(muted).frame(width:18,alignment:.trailing)
   }.font(.system(size:12))
   Button(role:.destructive) { s.deleteMark() } label: { HStack(spacing:6) { Image(systemName:"trash"); Text("Delete selected mark"); Spacer(minLength:0); Keycap(text:"⌫") }.frame(maxWidth:.infinity) }.disabled(s.selectedMark == nil)
   Text(s.tool == "drop.halffull" ? "Redaction is burned into the copied and saved image. It cannot be recovered from the file." : s.selectedMark == nil ? "To change a mark, pick Select and click it." : "Mark selected. Drag to move it. Color and width changes apply to it right away.")
    .font(.system(size:11)).foregroundStyle(muted).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
   Rectangle().fill(rule).frame(height:1).padding(.vertical,6)
   heading("Delay before capture")
   Segmented(options:[("Area","Area"),("Window","Window"),("Screen","Fullscreen")],selection:$s.settingsMode)
   Segmented(options:[("Off",0),("3 s",3),("5 s",5),("10 s",10)],selection:modeBinding(\.delay))
   Spacer(minLength:8)
   Group {
    Button { s.ocr() } label: { Label("Copy text from image",systemImage:"text.viewfinder").frame(maxWidth:.infinity,alignment:.leading) }
    Button { s.pin() } label: { Label("Pin above windows",systemImage:"pin").frame(maxWidth:.infinity,alignment:.leading) }
   }.disabled(s.image == nil)
   if let url = s.savedURL {
    VStack(alignment:.leading,spacing:6) {
     Text("Saved to").font(.system(size:11,weight:.semibold))
     Text(url.path).font(.system(size:10)).foregroundStyle(muted).textSelection(.enabled).lineLimit(3).help(url.path)
     Button("Show in Finder") { s.revealSavedImage() }
     Text("Save again to include later edits.").font(.system(size:10)).foregroundStyle(muted)
    }.padding(.top,4)
   }
  }.padding(16)
  .onChange(of:s.color) { color in s.applyStyle { $0.tint = NSColor(color) } }
  .onChange(of:s.lineWidth) { width in s.applyStyle { $0.width = width } }
 }

 // MARK: All captures
 var history: some View {
  let shown = s.shots.filter { s.search.isEmpty || $0.name.localizedCaseInsensitiveContains(s.search) }
  return VStack(spacing:0) {
   HStack(spacing:8) {
    Image(systemName:"magnifyingglass").foregroundStyle(muted)
    TextField("Search captures by name",text:$s.search).textFieldStyle(.plain)
   }.font(.system(size:13)).padding(.horizontal,10).frame(height:32).background(Color.white).clipShape(RoundedRectangle(cornerRadius:8)).overlay(RoundedRectangle(cornerRadius:8).stroke(rule,lineWidth:1)).padding(.horizontal,20).padding(.top,16).padding(.bottom,4)
   ScrollView {
    if shown.isEmpty {
     VStack(spacing:10) {
      Text(s.shots.isEmpty ? "No captures yet" : "No capture matches “\(s.search)”").font(display(17))
      Text(s.shots.isEmpty ? "Take one, or open an image, and it shows up here." : "Search looks at capture names only.").font(.system(size:12)).foregroundStyle(muted)
      if s.shots.isEmpty { Button { s.capture("Area") } label: { HStack(spacing:8) { Text("Capture area"); Keycap(text:s.shortcuts["Area"]?.label ?? "",onColor:true) } }.buttonStyle(SignalButtonStyle()).padding(.top,6) }
     }.frame(maxWidth:.infinity).padding(.top,120)
    } else {
     LazyVGrid(columns:[GridItem(.adaptive(minimum:220),spacing:16)],spacing:16) { ForEach(shown) { historyCard($0) } }.padding(20)
    }
   }
  }.frame(maxWidth:.infinity,maxHeight:.infinity).background(surface)
 }
 func historyCard(_ shot: Shot) -> some View {
  let on = shot.id == s.selected
  return VStack(alignment:.leading,spacing:0) {
   Button { s.select(shot.id) } label: {
    Image(nsImage:shot.image).resizable().aspectRatio(contentMode:.fit).padding(10).frame(height:150).frame(maxWidth:.infinity).background(tile).contentShape(Rectangle())
   }.buttonStyle(.plain).help("Open in the editor")
   VStack(alignment:.leading,spacing:3) {
    TextField("Capture name",text:nameBinding(shot.id)).textFieldStyle(.plain).font(.system(size:13,weight:.semibold))
    HStack(spacing:6) {
     Text(shot.date,style:.time)
     Text("\(Int(shot.image.size.width)) × \(Int(shot.image.size.height))").monospacedDigit()
     Spacer()
     Circle().fill(shot.savedURL == nil ? amber : mint).frame(width:6,height:6)
     Text(shot.savedURL == nil ? "Not saved" : "Saved")
    }.font(.system(size:11)).foregroundStyle(muted)
   }.padding(10)
  }.background(Color.white).clipShape(RoundedRectangle(cornerRadius:10))
   .overlay(RoundedRectangle(cornerRadius:10).stroke(on ? violet : rule,lineWidth:on ? 2 : 1))
   .contextMenu { Button("Delete capture",role:.destructive){ s.remove(shot.id) } }
 }

 var statusBar: some View {
  HStack(spacing:7) {
   Circle().fill(s.capturing ? amber : mint).frame(width:6,height:6)
   Text(s.status).lineLimit(1)
   Spacer()
   if s.section != "History", let t = tools.first(where:{$0.icon == s.tool}) { Text("\(t.title) (\(t.key.uppercased())): \(t.hint.prefix(1).lowercased() + t.hint.dropFirst())").lineLimit(1).truncationMode(.tail) }
  }.font(.system(size:11)).foregroundStyle(muted).padding(.horizontal,16).frame(height:28).background(Color.white)
 }

 // MARK: Settings
 func card<V: View>(_ title:String,@ViewBuilder _ content:()->V)->some View {
  VStack(alignment:.leading,spacing:12) { Text(title).font(display(13)); content() }
   .padding(16).frame(maxWidth:.infinity,alignment:.leading).background(Color.white).clipShape(RoundedRectangle(cornerRadius:12)).overlay(RoundedRectangle(cornerRadius:12).stroke(rule,lineWidth:1))
 }
 func row<V: View>(_ title:String,@ViewBuilder _ control:()->V)->some View { HStack { Text(title).font(.system(size:13)); Spacer(); control() }.frame(minHeight:26) }
 func toggleRow(_ title:String,_ isOn:Binding<Bool>)->some View { row(title) { Toggle(title,isOn:isOn).labelsHidden().toggleStyle(.switch).controlSize(.small) } }
 func note(_ text:String)->some View { Text(text).font(.system(size:11)).foregroundStyle(muted).lineSpacing(3).fixedSize(horizontal:false,vertical:true) }
 var settings: some View {
  VStack(spacing:0) {
   HStack { Text("Settings").font(display(20)); Spacer() }.padding(.horizontal,24).padding(.top,22).padding(.bottom,14)
   ScrollView { VStack(alignment:.leading,spacing:14) { afterCaptureCard; thumbnailCard; shortcutCard; everydayCard }.padding(.horizontal,24).padding(.bottom,16) }.frame(maxHeight:540)
   Rectangle().fill(rule).frame(height:1)
   HStack {
    Button("Open Screen Recording settings"){NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)}
    Spacer()
    Button("Done"){s.settings=false}.buttonStyle(SignalButtonStyle()).keyboardShortcut(.defaultAction)
   }.padding(.horizontal,24).padding(.vertical,14).background(Color.white)
  }.frame(width:600).background(surface)
 }
 var afterCaptureCard: some View {
  card("After a capture") {
   Segmented(options:[("Area","Area"),("Window","Window"),("Full screen","Fullscreen")],selection:$s.settingsMode)
   note(s.settingsMode == "Area" ? "Drag to select an area. Escape cancels without changing the clipboard." : s.settingsMode == "Window" ? "Click a window to capture it. Escape cancels." : "Captures the main display after the selected delay.")
   row("Then") { Picker("Then",selection:modeBinding(\.destination)) { Text("Show thumbnail").tag("Thumbnail");Text("Open editor").tag("Editor");Text("Keep working").tag("Quiet") }.labelsHidden().frame(width:190) }
   row("Delay") { Picker("Delay",selection:modeBinding(\.delay)) { Text("None").tag(0);Text("3 seconds").tag(3);Text("5 seconds").tag(5);Text("10 seconds").tag(10) }.labelsHidden().frame(width:190) }
   toggleRow("Copy the original to the clipboard",modeBinding(\.copyAutomatically))
   toggleRow("Include the pointer",modeBinding(\.includeCursor))
   if s.settingsMode == "Window" { toggleRow("Include the window shadow",modeBinding(\.windowShadow)) }
   note("Copy again in the editor to include annotations. Captures stay in the session list until you quit.")
  }
 }
 var thumbnailCard: some View {
  card("Floating thumbnail") {
   note("Applies to every capture mode.")
   row("Position") { Picker("Position",selection:$s.workflow.corner) { ForEach(["Bottom right","Bottom left","Top right","Top left"],id:\.self) { Text($0) } }.labelsHidden().frame(width:190) }
   row("Dismiss after") { Picker("Dismiss after",selection:$s.workflow.duration) { Text("4 seconds").tag(4);Text("8 seconds").tag(8);Text("15 seconds").tag(15);Text("Until dismissed").tag(0) }.labelsHidden().frame(width:190) }
   row("Size") { Segmented(options:[("Small",220),("Medium",280),("Large",360)],selection:$s.workflow.thumbnailWidth).frame(width:190) }
   toggleRow("Play a sound after capture",$s.workflow.sound)
   Button("Reset capture preferences") { s.workflow = CaptureWorkflow() }
  }
 }
 var shortcutCard: some View {
  card("Capture shortcuts") {
   note("These work in every app, even when Snapline is in the background.")
   ForEach(["Area","Window","Fullscreen"],id: \.self) { action in
    row(action == "Fullscreen" ? "Full screen" : action) {
     Button { s.recording=action;s.shortcutMessage="Press a combination for \(action). Escape cancels." } label: {
      Text(s.recording == action ? "Press keys…" : s.shortcuts[action]?.label ?? "Set shortcut").font(.system(size:12,weight:.semibold)).monospacedDigit()
       .frame(width:130,height:28).background(s.recording == action ? violet.opacity(0.08) : surface).clipShape(RoundedRectangle(cornerRadius:7))
       .overlay(RoundedRectangle(cornerRadius:7).stroke(s.recording == action ? violet : rule,lineWidth:s.recording == action ? 2 : 1)).contentShape(Rectangle())
     }.buttonStyle(.plain)
    }
   }
   Text(s.shortcutMessage).font(.system(size:11)).foregroundStyle(muted).frame(height:30,alignment:.topLeading)
   Button("Restore default shortcuts"){if s.updateShortcuts(CaptureShortcut.defaults) {s.recording=nil;s.shortcutMessage="Default shortcuts restored."}}
  }
 }
 var everydayCard: some View {
  card("Everyday shortcuts") {
   LazyVGrid(columns:[GridItem(.flexible(),alignment:.leading),GridItem(.flexible(),alignment:.leading),GridItem(.flexible(),alignment:.leading)],alignment:.leading,spacing:10) {
    ForEach([("⌘O","Open image"),("⌘V","Paste image"),("⌘S","Save PNG"),("⌘Z","Undo"),("⇧⌘Z","Redo"),("⌘,","Settings")],id:\.0) { key,label in HStack(spacing:8) { Keycap(text:key); Text(label).font(.system(size:12)) } }
   }
   note("Each capture keeps its own annotations and undo steps. Rename captures in All captures, and right-click one to delete it.")
  }
 }
 func modeBinding<T>(_ key: WritableKeyPath<CapturePreferences,T>) -> Binding<T> { Binding(get:{(s.workflow.modes[s.settingsMode] ?? CapturePreferences())[keyPath:key]},set:{value in var prefs=s.workflow.modes[s.settingsMode] ?? CapturePreferences();prefs[keyPath:key]=value;s.workflow.modes[s.settingsMode]=prefs}) }
}

struct CapturePreview: View {
 var image: NSImage
 var copied: Bool
 @State private var copiedAgain = false
 var edit: () -> Void
 var copy: () -> Bool
 var save: () -> Void
 var dismiss: () -> Void
 var body: some View {
  VStack(spacing:8) {
   HStack(spacing:6) {
    Image(systemName:copied || copiedAgain ? "checkmark.circle.fill" : "photo").foregroundStyle(copied || copiedAgain ? mint : Color.white)
    Text(copied || copiedAgain ? "Copied to clipboard" : "Capture ready").lineLimit(1)
    Spacer()
    Button(action:dismiss){ Image(systemName:"xmark").font(.system(size:10,weight:.bold)).frame(width:20,height:20).contentShape(Rectangle()) }.buttonStyle(.plain).help("Dismiss thumbnail").accessibilityLabel("Dismiss thumbnail")
   }.font(.system(size:11,weight:.medium)).foregroundStyle(Color.white)
   Button(action:edit) { Image(nsImage:image).resizable().aspectRatio(contentMode:.fit).frame(maxWidth:.infinity).frame(height:125).background(Color.black.opacity(0.3)).clipShape(RoundedRectangle(cornerRadius:8)).contentShape(Rectangle()) }.buttonStyle(.plain).help("Open capture to annotate and draw")
   HStack(spacing:6) { Button("Edit",action:edit).buttonStyle(SignalButtonStyle());Button("Copy"){copiedAgain = copy()};Button("Save…",action:save);Spacer(minLength:0) }
  }.padding(12).buttonStyle(QuietButtonStyle(dark:true)).background(stage).clipShape(RoundedRectangle(cornerRadius:16)).overlay(RoundedRectangle(cornerRadius:16).stroke(accentTint,lineWidth:1.5))
 }
}
extension ContentView {
 func selfTest() {
 var failures = 0
 func check(_ condition: @autoclosure () -> Bool, line: Int = #line) {
  if !condition() { failures += 1; print("FAIL: internal check at line \(line)") }
 }
 let image = NSImage(size: NSSize(width:100,height:100))
 s.add(image,name:"First"); let first = s.selected!
 s.commit([Mark(tool:"rectangle",start:.zero,end:CGPoint(x:1,y:1))])
 s.undo(); check(s.marks.isEmpty && s.redoMarks.count == 1)
 s.add(image,name:"Second"); check(s.redoMarks.isEmpty)
 s.select(first); check(s.redoMarks.count == 1); s.redo(); check(s.marks.count == 1)
 s.select(s.shots[0].id); check(s.marks.isEmpty)
 s.select(first); check(s.marks.count == 1)
 s.remove(first); check(s.shots.count == 1 && s.image != nil)
 s.remove(s.selected!); check(s.image == nil && s.marks.isEmpty && s.redoMarks.isEmpty)
 check(Set(s.shortcuts.values.map { "\($0.code)-\($0.modifiers)" }).count == 3)
 s.add(image,name:"Editing checks")
 let rect = Mark(tool:"rectangle",start:CGPoint(x:0.1,y:0.1),end:CGPoint(x:0.7,y:0.7),tint:.systemRed,width:8)
 s.commit([rect]); s.selectedMark = rect.id; s.lineWidth = 12; s.restyle(); check(s.marks[0].width == 12)
 s.undo(); check(s.marks[0].width == 8); s.redo(); check(s.marks[0].width == 12)
 s.selectedMark = rect.id; s.deleteMark(); check(s.marks.isEmpty); s.undo(); check(s.marks.count == 1)
 let base = NSImage(size:NSSize(width:100,height:100)); base.lockFocus();NSColor.white.setFill();NSRect(x:0,y:0,width:100,height:100).fill();base.unlockFocus()
 let redacted = s.render(base,marks:[Mark(tool:"drop.halffull",start:CGPoint(x:0.2,y:0.2),end:CGPoint(x:0.8,y:0.8))])
 let bitmap = NSBitmapImageRep(data:redacted.tiffRepresentation!)!
 let center = bitmap.colorAt(x:bitmap.pixelsWide/2,y:bitmap.pixelsHigh/2)!.usingColorSpace(.deviceRGB)!
 check(center.redComponent < 0.01 && center.greenComponent < 0.01 && center.blueComponent < 0.01)
 check(CapturePreferences().destination == "Thumbnail" && CapturePreferences().copyAutomatically)
 var counter = Mark(tool:"number.circle",start:CGPoint(x:0.2,y:0.5),end:CGPoint(x:0.2,y:0.5),text:"1",tint:.systemRed)
 s.add(image,name:"Live style"); let line = Mark(tool:"line.diagonal",start:.zero,end:CGPoint(x:1,y:1),width:4)
 s.commit([line]); s.selectedMark = line.id
 s.applyStyle { $0.width = 6 }; s.applyStyle { $0.width = 9 }
 check(s.marks[0].width == 9 && s.undoStates.count == 2); s.undo(); check(s.marks[0].width == 4)
 var second = counter; second = Mark(tool:"number.circle",start:CGPoint(x:0.6,y:0.5),end:CGPoint(x:0.6,y:0.5),text:"2",note:"Second")
 s.commit([counter,second]); s.selectedMark = counter.id; s.deleteMark()
 // Deleting number 1 leaves one counter, renumbered to 1; undo brings both back.
 check(s.marks.count == 1 && s.marks[0].text == "1" && s.marks[0].note == "Second")
 check(s.numberedNote(at:CGPoint(x:60,y:50)) == second.id && s.numberedNote(at:CGPoint(x:130,y:30)) == second.id && s.numberedNote(at:CGPoint(x:10,y:10)) == nil)
 s.undo(); check(s.marks.count == 2 && s.marks[1].text == "2")
 let plain = s.render(base,marks:[counter])
 counter.note = "Note"
 let noted = s.render(base,marks:[counter])
 // A numbered note widens the export with a notes column; the image itself keeps its size and place.
 check(plain.size == base.size && noted.size.width >= base.size.width+220 && noted.size.height == base.size.height)
 let column = NSBitmapImageRep(data:noted.tiffRepresentation!)!
 let far = column.colorAt(x:column.pixelsWide-3,y:column.pixelsHigh-3)!.usingColorSpace(.deviceRGB)!
 check(far.redComponent > 0.99 && far.greenComponent > 0.99 && far.blueComponent > 0.99)
 guard failures == 0 else { fflush(stdout); exit(1) }
 print("PASS: style undo, deletion undo, flattened redaction, counter notes, default capture flow")
 print("PASS: per-capture annotations, undo/redo, selection, deletion, default shortcut uniqueness")
 NSApp.terminate(nil)
 }
 func screenshotIfNeeded(){let args=CommandLine.arguments;guard let idx=args.firstIndex(of:"--screenshot"),args.count>idx+1 else{return};DispatchQueue.main.asyncAfter(deadline:.now()+2.5){guard let first=NSApp.windows.first,let view=(first.attachedSheet ?? first).contentView,let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds) else{NSApp.terminate(nil);return};view.cacheDisplay(in:view.bounds,to:rep);if let data=rep.representation(using:.png,properties:[:]){try? data.write(to:URL(fileURLWithPath:args[idx+1]))};if first.attachedSheet != nil { exit(0) };NSApp.terminate(nil)}}
}
@MainActor final class Delegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
 private var workspace: NSWindow?
 private var statusItem: NSStatusItem?
 private var headless: Bool { CommandLine.arguments.contains("--screenshot") || CommandLine.arguments.contains("--self-test") }
 func applicationWillFinishLaunching(_ notification: Notification) {
  // Snapline lives in the menu bar: no Dock icon and no entry in the app switcher.
  NSApp.setActivationPolicy(.accessory)
 }
 func applicationDidFinishLaunching(_ notification: Notification) {
  // Own the workspace explicitly so startup never depends on SwiftUI's
  // asynchronous scene creation or a previously restored window position.
  let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 790),
                        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                        backing: .buffered, defer: false)
  window.title = "Snapline"
  window.titleVisibility = .hidden
  window.titlebarAppearsTransparent = true
  window.isReleasedWhenClosed = false
  window.minSize = NSSize(width: 1080, height: 720)
  workspace = window
  window.contentView = NSHostingView(rootView: ContentView())
  window.center()
  installMainMenu()
  if headless { window.orderFront(nil) } else { installStatusItem(); showWorkspace() }
 }
 // Without a Dock icon there is no visible menu bar, but its key equivalents still work while a Snapline window is focused.
 private func installMainMenu() {
  let main = NSMenu()
  let app = NSMenuItem(); app.submenu = NSMenu()
  app.submenu?.addItem(withTitle:"Quit Snapline",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
  let file = NSMenuItem(); file.submenu = NSMenu(title:"File")
  file.submenu?.addItem(withTitle:"Close Window",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
  main.addItem(app); main.addItem(file)
  NSApp.mainMenu = main
 }
 private func installStatusItem() {
  let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
  let icon = NSImage(systemSymbolName:"viewfinder",accessibilityDescription:"Snapline")
  icon?.isTemplate = true
  item.button?.image = icon
  item.button?.toolTip = "Snapline"
  let menu = NSMenu(); menu.delegate = self
  item.menu = menu
  statusItem = item
 }
 // Rebuilt each time it opens, so the capture shortcuts shown are always the current ones.
 func menuNeedsUpdate(_ menu: NSMenu) {
  menu.removeAllItems()
  let studio = Studio.shared
  for (mode, title) in [("Area","Capture Area"),("Window","Capture Window"),("Fullscreen","Capture Screen")] {
   let item = NSMenuItem(title:title,action:#selector(captureFromMenu(_:)),keyEquivalent:"")
   item.target = self; item.representedObject = mode
   if let shortcut = studio.shortcuts[mode] { item.keyEquivalent = shortcut.key; item.keyEquivalentModifierMask = shortcut.flags }
   menu.addItem(item)
  }
  menu.addItem(.separator())
  let open = NSMenuItem(title:"Open Snapline",action:#selector(openWorkspace),keyEquivalent:""); open.target = self; menu.addItem(open)
  let image = NSMenuItem(title:"Open Image…",action:#selector(openImage),keyEquivalent:""); image.target = self; menu.addItem(image)
  let settings = NSMenuItem(title:"Settings…",action:#selector(openSettings),keyEquivalent:""); settings.target = self; menu.addItem(settings)
  menu.addItem(.separator())
  menu.addItem(withTitle:"Quit Snapline",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
 }
 @objc private func captureFromMenu(_ sender: NSMenuItem) { if let mode = sender.representedObject as? String { Studio.shared.capture(mode) } }
 @objc private func openWorkspace() { showWorkspace() }
 @objc private func openImage() { showWorkspace(); Studio.shared.open() }
 @objc private func openSettings() { showWorkspace(); Studio.shared.settings = true }
 private func showWorkspace() {
  guard let window = workspace else { return }
  NSApp.unhide(nil)
  if window.isMiniaturized { window.deminiaturize(nil) }
  if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(window.frame) }) { window.center() }
  window.makeKeyAndOrderFront(nil)
  NSApp.activate(ignoringOtherApps: true)
 }
 func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
  showWorkspace()
  return true
 }
 // Closing the window leaves Snapline running in the menu bar.
 func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
@main enum SnaplineApp {
 static func main() {
  let app = NSApplication.shared
  let delegate = Delegate()
  app.delegate = delegate
  withExtendedLifetime(delegate) { app.run() }
 }
}
