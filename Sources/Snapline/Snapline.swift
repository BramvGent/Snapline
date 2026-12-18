import SwiftUI
import AppKit
import Combine
import ScreenCaptureKit
import Vision
import CoreImage.CIFilterBuiltins
import Carbon

struct Mark: Identifiable, Equatable { let id: UUID; var tool: String; var start: CGPoint; var end: CGPoint; var text: String = "Note"; var points: [CGPoint] = []; var tint: NSColor = .systemPurple; var width: CGFloat = 4; var note: String = ""; var counterDiameter: CGFloat?
 var calloutCenter: CGPoint?
 var calloutZoom: CGFloat?
 var feedback: String?
 var proposal: Proposal?
 var badgeDiameter: CGFloat { counterDiameter ?? 32 }
 var editsInline: Bool { tool == "textformat" || tool == "number.circle" }
 init(id: UUID = UUID(), tool: String, start: CGPoint, end: CGPoint, text: String = "Note", points: [CGPoint] = [], tint: NSColor = .systemPurple, width: CGFloat = 4, note: String = "", counterDiameter: CGFloat? = nil) {
 self.id = id; self.tool = tool; self.start = start; self.end = end; self.text = text; self.points = points; self.tint = tint; self.width = width; self.note = note; self.counterDiameter = counterDiameter
} }
struct Shot: Identifiable {
 let id: UUID
 var original: NSImage?
 var directory: URL?
 var size: CGSize
 var name: String
 var date = Date()
 var marks: [Mark] = []
 var redo: [[Mark]] = []
 var undo: [[Mark]] = []
 var savedURL: URL?
 var favorite = false
 var activeApp: String?
 var reviews: [UUID:ReviewState] = [:]
 var revisionReviews: [UUID:[UUID:ReviewState]] = [:]

 init(id: UUID = UUID(), image: NSImage?, directory: URL? = nil, size: CGSize? = nil, name: String, date: Date = Date(), marks: [Mark] = [], savedURL: URL? = nil) {
  self.id = id; original = image; self.directory = directory; self.size = size ?? image?.size ?? .zero
  self.name = name; self.date = date; self.marks = marks; self.savedURL = savedURL
 }

 // Hold only the most recently opened original and a bounded set of previews.
 private static let originals: NSCache<NSURL,NSImage> = { let cache = NSCache<NSURL,NSImage>(); cache.countLimit = 1; return cache }()
 private static let previews: NSCache<NSURL,NSImage> = { let cache = NSCache<NSURL,NSImage>(); cache.countLimit = 80; return cache }()
 private func load(_ file: String, cache: NSCache<NSURL,NSImage>) -> NSImage? {
  guard let url = directory?.appendingPathComponent(file) else { return original }
  if let image = cache.object(forKey:url as NSURL) { return image }
  guard let image = NSImage(contentsOf:url) else { return nil }
  if file == "original.png" { image.size = size }
  cache.setObject(image,forKey:url as NSURL)
  return image
 }
 var image: NSImage? { load("original.png",cache:Self.originals) }
 var thumbnail: NSImage { load("thumbnail.png",cache:Self.previews) ?? NSImage(size:NSSize(width:40,height:28)) }
 // Read an original for export without evicting the open capture's image.
 var detachedImage: NSImage? {
  guard let url = directory?.appendingPathComponent("original.png") else { return original }
  if let image = Self.originals.object(forKey:url as NSURL) { return image }
  let image = NSImage(contentsOf:url); image?.size = size; return image
 }
 // Once an in-memory original is written to history, keep serving the same object, so render caches keyed on it stay valid.
 static func adopt(_ image: NSImage, directory: URL) { originals.setObject(image,forKey:directory.appendingPathComponent("original.png") as NSURL) }

 static func clearImageCaches() { originals.removeAllObjects(); previews.removeAllObjects() }
}
struct CapturePreferences: Codable {
 var destination = "Thumbnail"
 var copyAutomatically = true
 var delay = 0
 var includeCursor = false
 var windowShadow = true
}
struct CaptureWorkflow: Codable {
 // Area and Window open quick markup by default; a full-screen capture is too large to mark up in place, so it keeps the thumbnail.
 var modes = ["Area": CapturePreferences(destination: "Markup"), "Window": CapturePreferences(destination: "Markup"), "Fullscreen": CapturePreferences()]
 var corner = "Bottom right"
 var duration = 4
 var thumbnailWidth = 220
 var sound = false
 // Missing (nil) in preferences saved before quick markup existed, so they can be moved over once.
 var quickMarkup: Bool? = true
}
struct CaptureShortcut: Codable, Equatable {
 var key: String
 var code: UInt16
 var modifiers: UInt
 var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }
 var label: String { (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "") + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "") + key.uppercased() }
 static let defaults: [String: CaptureShortcut] = [
  "Area": .init(key:"2",code:19,modifiers:NSEvent.ModifierFlags([.command,.shift]).rawValue),
  "Window": .init(key:"3",code:20,modifiers:NSEvent.ModifierFlags([.command,.shift,.option]).rawValue),
  "Fullscreen": .init(key:"4",code:21,modifiers:NSEvent.ModifierFlags([.command,.shift,.option]).rawValue)
 ]
 static let required = ["Area","Window","Fullscreen"]
 static let actions = required + ["PrivateArea","PasteStack","PickCaptures"]
 static func title(_ action: String) -> String {
  switch action {
  case "PrivateArea": return "Capture Private Area"
  case "PasteStack": return "Paste Capture Stack"
  case "PickCaptures": return "Choose Recent Captures"
  default: return "Capture \(action == "Fullscreen" ? "Screen" : action)"
  }
 }
 static func restored(_ saved: [String:CaptureShortcut], legacy _: Bool) -> [String:CaptureShortcut] {
  guard Set(saved.keys).isSuperset(of:required) else { return defaults }
  return saved.filter { actions.contains($0.key) }
 }
 private static let recordableCharacters = CharacterSet.alphanumerics.union(.punctuationCharacters).union(.symbols)

 static func recorded(from event: NSEvent, flags: NSEvent.ModifierFlags) -> CaptureShortcut? {
  guard !flags.intersection([.command, .control, .option]).isEmpty else { return nil }
  // Prefer the base key so the label shows Shift only as a modifier.
  let characters = [event.characters(byApplyingModifiers: []), event.charactersIgnoringModifiers]
  guard let key = characters.compactMap({ $0?.lowercased() }).first(where: { key in
   key.count == 1 && key.unicodeScalars.allSatisfy(recordableCharacters.contains)
  }) else { return nil }
  return CaptureShortcut(key: key, code: event.keyCode, modifiers: flags.rawValue)
 }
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
  for (index, action) in CaptureShortcut.actions.enumerated() {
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
 let isPrivate: Bool
 var privateDraft: Studio? { didSet { historySearch.refresh(self) } }
 lazy var historyStore: HistoryStore? = {
  guard !isPrivate else { return nil }
  guard !CommandLine.arguments.dropFirst().contains(where: { $0.hasPrefix("--") }),
        let support = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first else { return nil }
  return HistoryStore(root:support.appendingPathComponent("Snapline/History",isDirectory:true))
 }()
 @Published var historyRetention = HistoryRetention(rawValue:UserDefaults.standard.string(forKey:"historyRetention") ?? "") ?? .week
 var historyPending: [UUID:Shot] = [:]
 var historyDebounce: DispatchWorkItem?
 var historyRevision = 0
 var historyExpiry: Timer?
 @Published var shots: [Shot] = [] { didSet { listing = nil } }
 let elements = ElementPicker()
 @Published var selected: UUID? {
  didSet {
   if selected != oldValue { editorZoom = nil; feedbackTarget = nil; linkDraft = nil }
   if selected != oldValue && tool == ElementPicker.tool {
    elements.reset(); tool = "cursorarrow"
   }
  }
 }
 @Published var marks: [Mark] = [] {
  didSet {
   guard let i = shots.firstIndex(where:{ $0.id == selected }), shots[i].marks != marks else { return }
   if !shots[i].reviews.isEmpty {
    // Layer order may change without changing an individual request.
    let before = shots[i].marks
    shots[i].reviews = shots[i].reviews.filter { id,_ in
     guard let previous = before.first(where:{ $0.id == id }) else { return false }
     return marks.contains(previous)
    }
   }
   if !shots[i].revisionReviews.isEmpty {
    let unchanged = Set(shots[i].marks.filter { marks.contains($0) }.map(\.id))
    shots[i].revisionReviews = shots[i].revisionReviews.compactMapValues { decisions in
     let kept = decisions.filter { unchanged.contains($0.key) }
     return kept.isEmpty ? nil : kept
    }
   }
   shots[i].marks = marks
   historyChanged(shots[i])
  }
 }
 @Published var redoMarks: [[Mark]] = [] { didSet { if let i = shots.firstIndex(where: {$0.id == selected}) { shots[i].redo = redoMarks } } }
 static func initialTool(_ saved: String?) -> String {
  tools.first(where: { $0.icon == saved })?.icon ?? "number.circle"
 }
 @Published var defaultTool = Studio.initialTool(nil)
 @Published var tool = Studio.initialTool(nil)
 func setDefaultTool(_ value: String, preferences: UserDefaults = .standard) {
  defaultTool = Self.initialTool(value)
  preferences.set(defaultTool, forKey:"defaultMarkupTool")
  if selected == nil { chooseTool(defaultTool) }
 }
 @Published var section = "Workspace" { didSet { if section != "History" { listing = nil; clearCaptureSelection() } else if focusMode { toggleFocusMode() }; historySearch.refresh(self) } }
 @Published var status = "Ready"
 // True while the Settings window is open; setting it opens or closes the window (Settings.swift).
 @Published var settings = false { didSet { if !settings { recording = nil }; SettingsWindow.shared.sync(open: settings) } }
 // Settings is the window being typed in: capture shortcuts and the editor's keys stay out of the way.
 var settingsFocused: Bool { settings && SettingsWindow.shared.isKey }
 @Published var padding: Double = 36
 @Published var radius: Double = 12
 @Published var shadow = true
 @Published var background = 0
 @Published var delay = 0
 @Published var workflow = CaptureWorkflow() { didSet { if let data = try? JSONEncoder().encode(workflow) { UserDefaults.standard.set(data, forKey: "captureWorkflow") } } }
 @Published var settingsMode = "Area"
 @Published var inspector = true
 @Published var focusMode = false
 var sidebarWasCollapsed = false
 @Published var editorZoom: CGFloat?
 weak var editorWindow: NSWindow?
 var preview: NSPanel?
 var previewDismissal: DispatchWorkItem?
 // One preview path for the sidebar, grid and floating thumbnail, never a full-size load: a capture stored in history uses its
 // 512-pixel thumbnail file (bounded cache in Shot); one still in memory gets a 512-pixel copy of its original, dropped once stored.
 private var thumbnails: [UUID: NSImage] = [:]
 func invalidateCropPreview(_ id: UUID) {
  thumbnails[id] = nil; autoCopiedShot = nil
  GalleryPreviewStore.shared.remove(id)
 }
 func thumbnail(_ shot: Shot) -> NSImage {
  guard let original = shot.original else { thumbnails[shot.id] = nil; return shot.thumbnail }
  if let image = thumbnails[shot.id] { return image }
  let size = original.size
  let scale = min(1,512/max(1,size.width,size.height))
  guard let source = original.cgImage(forProposedRect:nil,context:nil,hints:nil),
        let context = CGContext(data:nil,width:max(1,Int(size.width*scale)),height:max(1,Int(size.height*scale)),bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return original }
  context.interpolationQuality = .high
  context.draw(source,in:CGRect(x:0,y:0,width:context.width,height:context.height))
  guard let pixels = context.makeImage() else { return original }
  let image = NSImage(cgImage:pixels,size:size)
  thumbnails[shot.id] = image
  return image
 }
 func dismissPreview() { previewDismissal?.cancel(); previewDismissal = nil; preview?.orderOut(nil); preview = nil }
 func showEditor(_ id: UUID) {
  dismissPreview(); select(id)
  NSApp.unhide(nil); editorWindow?.deminiaturize(nil); editorWindow?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
 }
 @Published private(set) var autoCopiedShot: UUID?
 func showPreview(_ shot: Shot, screen: NSScreen?, copied: Bool = false) {
  if copied { autoCopiedShot = shot.id }
  dismissPreview()
  let width = CGFloat(workflow.thumbnailWidth)
  let panel = NSPanel(contentRect: NSRect(x:0,y:0,width:width,height:210), styleMask:[.borderless,.nonactivatingPanel], backing:.buffered, defer:false)
  panel.isReleasedWhenClosed = false; panel.level = .floating; panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]; panel.backgroundColor = .clear; panel.isOpaque = false; panel.hasShadow = true
  let drag = CaptureDragSurface(click:{ [weak self] _ in self?.showEditor(shot.id) }, export:{ [weak self] in self?.makeDragExport(shot.id) }, started:{ [weak self] in
   self?.previewDismissal?.cancel(); self?.previewDismissal = nil
  }, ended:{ [weak self, weak panel] success in
   guard let self, let panel, self.preview === panel else { return }
   if success { self.dismissPreview() } else { self.schedulePreviewDismissal() }
  })
  panel.contentView = NSHostingView(rootView: CapturePreview(image:thumbnail(shot), studio:self, captureID:shot.id, drag:drag, edit:{ [weak self] in self?.showEditor(shot.id) }, copy:{ [weak self] done in self?.select(shot.id); self?.copy(completion:done) }, save:{ [weak self] in self?.showEditor(shot.id); self?.save() }, dismiss:{ [weak self] in self?.dismissPreview() }))
  let frame = (screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x:0,y:0,width:1200,height:800)
  panel.setFrameOrigin(NSPoint(x:workflow.corner.contains("right") ? frame.maxX-width-20 : frame.minX+20, y:workflow.corner.contains("Top") ? frame.maxY-230 : frame.minY+20))
  preview = panel; panel.orderFrontRegardless(); schedulePreviewDismissal()
 }
 func schedulePreviewDismissal() {
  if workflow.duration > 0 { let work = DispatchWorkItem { [weak self] in self?.dismissPreview() }; previewDismissal = work; DispatchQueue.main.asyncAfter(deadline:.now()+Double(workflow.duration),execute:work) }
 }
 // Quick markup: right after a capture the screen pauses behind a dimmed, blurred backdrop with the capture and the tool dock in front.
 static let markupTitle = "Snapline Quick Markup"
 var markup: NSPanel?
 var markupArea: AreaCrop?
 var cropUndo: [(depth:Int,rect:CGRect)] = []
 var cropRedo: [(depth:Int,rect:CGRect)] = []
 var canUndo: Bool { !undoStates.isEmpty || !cropUndo.isEmpty }
 var canRedo: Bool { !redoMarks.isEmpty || !cropRedo.isEmpty }
 var markupAutoCopy = false
 var markupRestore: (() -> Void)?
 func showMarkup(_ id: UUID, screen: NSScreen?, autoCopy: Bool, area: AreaCrop? = nil, restore: (() -> Void)?) {
  dismissPreview(); dismissMarkup()
  if selected != id || section != "Workspace" || selectedMark != nil { select(id) }
  markupArea = area
  markupAutoCopy = autoCopy; markupRestore = restore
  let frame = (screen ?? NSScreen.main)?.frame ?? NSRect(x:0,y:0,width:1440,height:900)
  let panel = MarkupPanel(contentRect:frame, styleMask:[.borderless], backing:.buffered, defer:false)
  panel.title = Studio.markupTitle
  panel.animationBehavior = .none
  panel.isReleasedWhenClosed = false; panel.level = .statusBar; panel.collectionBehavior = [.moveToActiveSpace,.fullScreenAuxiliary]
  panel.backgroundColor = .clear; panel.isOpaque = false; panel.hasShadow = false
  panel.contentView = NSHostingView(rootView: QuickMarkupView(s:self))
  panel.setFrame(frame, display:false)
  markup = panel
  if !NSApp.isActive { NSApp.activate(ignoringOtherApps:true) }
  panel.makeKeyAndOrderFront(nil)
  status = "Mark up your capture. Return copies, Escape finishes."
 }
 func dismissMarkup() {
  finishNote(); markup?.orderOut(nil); markup = nil
  if markupArea != nil {
   cropUndo.removeAll(); cropRedo.removeAll()
   markupArea = nil
   if let shot = shots.first(where:{ $0.id == selected }) { historyChanged(shot) }
  }
 }
 // Quick Markup publishes only the finished version.
 func finishMarkup(copy force: Bool = false) {
  guard markup != nil else { return }
  finishNote()
  if isPrivate { finishPrivate(review:force); return }
  if force || markupAutoCopy {
   copy(successMessage:"Capture copied") { [weak self] success in
    guard let self, !success, self.status != "Preparing PNG…", self.markup == nil, !self.capturing,
          self.privateDraft == nil, !self.stack.delivering else { return }
    if self.status.contains("Clipboard") || self.status == "Could not encode PNG" {
     self.stack.notify(self.status,studio:self)
    }
   }
  }
  dismissMarkup()
  let restore = markupRestore; markupRestore = nil; restore?()
 }
 func editFromMarkup() { guard !isPrivate else { return }; guard let id = selected else { return }; markupRestore = nil; dismissMarkup(); showEditor(id) }
 func saveFromMarkup() { guard !isPrivate else { return }; markupRestore = nil; dismissMarkup(); if let id = selected { showEditor(id) }; save() }
 // One selection change when switching notes, with no intermediate deselection.
 @Published private var selection: (mark: UUID?, editing: UUID?) = (nil,nil) {
  didSet { if selection.mark != oldValue.mark { lastStyleEdit = nil } }
 }
 var selectedMark: UUID? {
  get { selection.mark }
  set { if selection.mark != newValue { selection.mark = newValue } }
 }
 var activeMark: Mark? { marks.first { $0.id == selectedMark } }
 func chooseTool(_ tool: String) {
  finishNote()
  if tool != self.tool && tool != "cursorarrow" { selectedMark = nil }
  if self.tool == ElementPicker.tool { elements.reset() }
  self.tool = tool
  if tool == ElementPicker.tool, let image, let pixels = resources(image).pixels {
   elements.start(pixels)
  }
 }
 // The number note or text being typed. Kept here rather than in the canvas, so copying, saving, pinning or switching captures
 // commits what is in the open box instead of leaving it out of the image.
 var editingNote: UUID? {
  get { selection.editing }
  set { if selection.editing != newValue { selection.editing = newValue } }
 }
 let noteHover = NoteHover()
 var hoveredNumber: UUID? {
  get { noteHover.id }
  set { if noteHover.id != newValue { noteHover.id = newValue } }
 }
 let focusNumber = PassthroughSubject<UUID,Never>()
 // Only the notes column observes keystrokes.
 final class NumberDraft: ObservableObject {
  @Published var text = ""
 }
 let numberDraft = NumberDraft()
 @Published var textDraft = ""
 func beginNote(_ mark: Mark) {
  guard mark.editsInline, mark.id != editingNote else { return }
  // The notes column can also be clicked while Find Element has a locked region.
  if tool == ElementPicker.tool { chooseTool("cursorarrow") }
  else if let id = editingNote, let i = marks.firstIndex(where:{ $0.id == id }), marks[i].tool == "number.circle" {
   saveNumber(at:i)
  } else { finishNote() }
  if mark.tool == "textformat" { textDraft = mark.text }
  else if numberDraft.text != mark.note { numberDraft.text = mark.note }
  selection = (mark.id,mark.id)
  if mark.tool == "number.circle" { focusNumber.send(mark.id) }
 }
 // Inline text still previews directly on the image.
 var noteBeingEdited: Mark? {
  guard let editingNote, var m = marks.first(where:{$0.id == editingNote}), m.tool == "textformat" else { return nil }
  m.text = textDraft.trimmingCharacters(in:.whitespaces)
  return m
 }
 private func saveNumber(at index: Int) {
  guard numberDraft.text != marks[index].note else { return }
  let typed = numberDraft.text.trimmingCharacters(in:.whitespaces)
  guard typed != marks[index].note else { return }
  var next = marks
  next[index].note = typed
  commit(next)
 }
 func finishNote(save: Bool = true) {
  guard let id = editingNote else { return }
  editingNote = nil
  guard let i = marks.firstIndex(where:{$0.id == id}) else { return }
  if marks[i].tool == "textformat" {
   let typed = textDraft.trimmingCharacters(in:.whitespaces)
   // Text that ends up empty is removed, so cancelled or cleared text leaves nothing invisible behind.
   let final = save ? typed : marks[i].text
   if final.isEmpty { selectedMark = id; deleteMark() }
   else if final != marks[i].text { var next = marks; next[i].text = final; commit(next) }
  } else if save { saveNumber(at:i) }
 }
 func deleteEditingNote() { guard let id = editingNote else { return }; editingNote = nil; selectedMark = id; deleteMark() }
 // Color and width changes apply to the selected mark at once, from the inspector and from quick markup alike.
 @Published var lineWidth: Double = 4 { didSet { if lineWidth != oldValue { applyStyle { $0.width = lineWidth } } } }
 var undoStates: [[Mark]] = [] { didSet { if let i = shots.firstIndex(where: {$0.id == selected}) { shots[i].undo = undoStates } } }
 func commit(_ next: [Mark]) { cropRedo.removeAll(); undoStates.append(marks); marks = next; redoMarks = []; lastStyleEdit = nil }
 var lastStyleEdit: (id: UUID, at: Date)?
 // Applies a color or width change to the selected mark right away. Dragging a slider or the color wheel is one undo step, not dozens.
 func applyStyle(_ change: (inout Mark) -> Void) {
  guard let id = selectedMark, let i = marks.firstIndex(where:{$0.id == id}) else { return }
  var next = marks; change(&next[i])
  // Spotlights share one dimmed layer, so changing the width of one sets how dark it is for all of them.
  if next[i].tool == "flashlight.on.fill" { for j in next.indices where next[j].tool == "flashlight.on.fill" { next[j].width = next[i].width } }
  guard next != marks else { return }
  if let last = lastStyleEdit, last.id == id, Date().timeIntervalSince(last.at) < 1.2, !undoStates.isEmpty { marks = next } else { commit(next) }
  lastStyleEdit = (id, Date())
 }
 func deleteMark() {
  guard let id = activeMark?.id else { return }
  if editingNote == id { editingNote = nil }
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
   for row in cachedLayout(im.size,marks:marks).rows { if p.y >= top-8 && p.y <= top+row.height+8 { return row.mark.id }; top += row.height+16 }
   return nil
  }
  return badge(at:p,tolerance:4)?.id
 }
 func badge(at point: CGPoint, tolerance: CGFloat) -> Mark? {
  guard let image else { return nil }
  return marks.reversed().first { $0.tool == "number.circle" && MarkGeometry(mark:$0,image:image.size).contains(point,tolerance:tolerance) }
 }
 @Published var text = "Add your note"
 @Published var color: Color = markRed { didSet { if color != oldValue { applyStyle { $0.tint = NSColor(color) } } } }
 var styleColor: Color {
  get { activeMark.map { Color(nsColor:$0.tint) } ?? color }
  set {
   if color == newValue { applyStyle { $0.tint = NSColor(newValue) } }
   else { color = newValue }
  }
 }
 var styleWidth: Double {
  get { activeMark.map { Double($0.width) } ?? lineWidth }
  set {
   if lineWidth == newValue { applyStyle { $0.width = newValue } }
   else { lineWidth = newValue }
  }
 }
 @Published var shortcuts = CaptureShortcut.defaults
 @Published var recording: String? { didSet { if recording != nil { globalShortcuts.clear() } else { _ = globalShortcuts.register(shortcuts) } } }
 @Published var shortcutMessage = "Click a shortcut, then press a new combination. Escape cancels."
 let historySearch = HistorySearch()
 @Published var searchProgress: String?
 @Published var search = "" { didSet { listing = nil; pruneCaptureSelection(); historySearch.refresh(self) } }
 @Published var galleryFilter = GalleryFilter.all { didSet { listing = nil; pruneCaptureSelection() } }
 @Published var appFilter: String? { didSet { listing = nil; pruneCaptureSelection() } }
 @Published var reviewPair: ReviewPair?
 @Published var feedbackTarget: FeedbackTarget?
 @Published var linkDraft: LinkDraft?
 @Published var linkReference: String?
 func toggleFavorite(_ id: UUID) {
  guard let i = shots.firstIndex(where:{ $0.id == id }) else { return }
  shots[i].favorite.toggle()
  historyChanged(shots[i],imageChanged:false); pruneCaptureSelection()
 }
 @Published private(set) var captureSelection: Set<UUID> = []
 private var captureSelectionAnchor: UUID?
 private var listing: GalleryListing?
 var galleryListing: GalleryListing {
  if let listing, listing.searchRevision == historySearch.revision { return listing }
  let result = GalleryListing(captures:visibleCaptures,all:shots,searchRevision:historySearch.revision)
  if section == "History" { listing = result }
  return result
 }
 var visibleCaptures: [Shot] {
  if let listing, listing.searchRevision == historySearch.revision { return listing.captures }
  let query = search.trimmingCharacters(in:.whitespacesAndNewlines)
  if query.isEmpty && appFilter == nil && galleryFilter == .all { return shots }
  return shots.filter { shot in
   guard galleryFilter.accepts(shot), appFilter == nil || appFilter == shot.activeApp else { return false }
   return query.isEmpty || shot.name.localizedCaseInsensitiveContains(query) ||
    shot.activeApp?.localizedCaseInsensitiveContains(query) == true ||
    shot.marks.contains { $0.tool == "number.circle" && $0.note.localizedCaseInsensitiveContains(query) } ||
    historySearch.matches(shot.id,query:query)
  }
 }
 func clearCaptureSelection() {
  if !captureSelection.isEmpty { captureSelection.removeAll() }
  captureSelectionAnchor = nil
 }
 func selectAllCaptures() {
  let ids = visibleCaptures.map(\.id)
  captureSelection = Set(ids)
  captureSelectionAnchor = ids.first
 }
 private func pruneCaptureSelection() {
  guard !captureSelection.isEmpty || captureSelectionAnchor != nil else { return }
  let visibleIDs = Set(visibleCaptures.map(\.id))
  let remaining = captureSelection.intersection(visibleIDs)
  if remaining != captureSelection { captureSelection = remaining }
  if let anchor = captureSelectionAnchor, !visibleIDs.contains(anchor) { captureSelectionAnchor = nil }
 }
 func toggleCaptureSelection(_ id: UUID) {
  if captureSelection.remove(id) == nil { captureSelection.insert(id) }
  captureSelectionAnchor = id
 }
 func clickCapture(_ id: UUID, modifiers: NSEvent.ModifierFlags) {
  if modifiers.contains(.shift) {
   let ids = visibleCaptures.map(\.id)
   guard let end = ids.firstIndex(of:id) else { return }
   let start = captureSelectionAnchor.flatMap { ids.firstIndex(of:$0) } ?? end
   captureSelectionAnchor = ids[start]
   let range = ids[min(start,end)...max(start,end)]
   captureSelection = modifiers.contains(.command) ? captureSelection.union(range) : Set(range)
  } else if modifiers.contains(.command) {
   toggleCaptureSelection(id)
  } else {
   select(id)
  }
 }
 let stack = CaptureStack()
 let globalShortcuts = GlobalShortcuts()
 var keyMonitor: Any?
 init(isPrivate: Bool = false) {
  self.isPrivate = isPrivate
  if isPrivate { tool = "drop.halffull"; return }
  if CommandLine.arguments.contains("--self-test") || CommandLine.arguments.contains("--render-check") { return }
  linkReference = UserDefaults.standard.string(forKey:"linkProject").flatMap(LinkProject.projectID)
  defaultTool = Self.initialTool(UserDefaults.standard.string(forKey:"defaultMarkupTool"))
  tool = defaultTool
  if let data = UserDefaults.standard.data(forKey:"captureWorkflow"), var saved = try? JSONDecoder().decode(CaptureWorkflow.self,from:data) {
   // Area and Window still set to the old default thumbnail switch to quick markup once; an explicit Editor or Keep working choice stays.
   if saved.quickMarkup == nil { for mode in ["Area","Window"] where saved.modes[mode]?.destination == "Thumbnail" { saved.modes[mode]?.destination = "Markup" }; saved.quickMarkup = true }
   workflow = saved
  }
  let preferences = UserDefaults.standard
  if let data = preferences.data(forKey:"captureShortcuts"), let saved = try? JSONDecoder().decode([String:CaptureShortcut].self,from:data) {
   shortcuts = CaptureShortcut.restored(saved,legacy:preferences.integer(forKey:"shortcutVersion") < 2)
  }
 }
 func persistShortcuts() {
  if let data = try? JSONEncoder().encode(shortcuts) {
   UserDefaults.standard.set(data,forKey:"captureShortcuts")
   UserDefaults.standard.set(2,forKey:"shortcutVersion")
  }
 }
 func updateShortcuts(_ proposed: [String: CaptureShortcut]) -> Bool {
  let failed = globalShortcuts.register(proposed)
  guard failed.isEmpty else {
   _ = globalShortcuts.register(shortcuts)
   shortcutMessage = "Shortcut unavailable for \(failed.map(CaptureShortcut.title).joined(separator: ", ")). Choose a combination not used by another app."
   return false
  }
  shortcuts = proposed; persistShortcuts(); return true
 }
 func perform(_ action: String) {
  guard privateDraft == nil, !isPrivate, reviewPair == nil, feedbackTarget == nil, linkDraft == nil else { return }
  switch action {
  case "PasteStack": pasteStack()
  case "PickCaptures": openStack(recent:true)
  case "PrivateArea": capture("Area", privately:true)
  default: capture(action)
  }
 }
 func showSettings(_ tab: SettingsTab? = nil) { if let tab { SettingsWindow.shared.select(tab) }; settings = true }
 // One capture mode's preferences, for the mode picked in Settings and in the inspector.
 func modeBinding<T>(_ key: WritableKeyPath<CapturePreferences,T>) -> Binding<T> { Binding(get:{ (self.workflow.modes[self.settingsMode] ?? CapturePreferences())[keyPath:key] },set:{ value in var prefs = self.workflow.modes[self.settingsMode] ?? CapturePreferences(); prefs[keyPath:key] = value; self.workflow.modes[self.settingsMode] = prefs }) }
 func installKeyboard() {
  guard keyMonitor == nil else { return }
  globalShortcuts.fire = { [weak self] action in
   Task { @MainActor [weak self] in
    guard let self, self.recording == nil, !(NSApp.isActive && self.settingsFocused) else { return }
    self.perform(action)
   }
  }
  let failed = globalShortcuts.register(shortcuts)
  if !failed.isEmpty { shortcutMessage = "Global shortcuts unavailable for \(failed.map(CaptureShortcut.title).joined(separator: ", ")). Choose new combinations in Settings."; status = shortcutMessage }
  keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
   guard let owner = self else { return event }
   return (owner.privateDraft ?? owner).handleKey(event)
  }
 }
 func handleKey(_ event: NSEvent) -> NSEvent? {
   let flags = event.modifierFlags.intersection([.command,.shift,.option,.control])
   if NSApp.modalWindow != nil || reviewPair != nil || feedbackTarget != nil || linkDraft != nil { return event }
   if let action = self.recording {
    if event.keyCode == 53 { self.recording = nil; return nil }
    // Only the three capture shortcuts are required.
    if event.keyCode == 51, flags.isEmpty, !CaptureShortcut.required.contains(action) {
     var proposed = self.shortcuts; proposed[action] = nil
     if self.updateShortcuts(proposed) { self.recording = nil; self.shortcutMessage = "Shortcut removed." }; return nil
    }
    guard let candidate = CaptureShortcut.recorded(from: event, flags: flags) else {
     self.shortcutMessage = "Use a letter, number, or symbol with Command, Control, or Option."
     return nil
    }
    if self.shortcuts.contains(where: { $0.key != action && $0.value.code == candidate.code && $0.value.modifiers == candidate.modifiers }) { self.shortcutMessage = "That combination is already assigned to another shortcut."; return nil }
    let key = candidate.key
    if flags == .command && ["o","v","c","s","z","q","w",",","d","0","1","-","="].contains(key) || flags == [.command,.shift] && key == "z" { self.shortcutMessage = "That combination is reserved for a standard app action."; return nil }
    var proposed = self.shortcuts; proposed[action] = candidate
    if self.updateShortcuts(proposed) { self.recording = nil; self.shortcutMessage = "Shortcut saved. Works in every app." }; return nil
   }
   if self.settingsFocused || self.stack.panel != nil { return event }
   if flags == .shift, (event.keyCode == 36 || event.keyCode == 76), self.markup != nil,
      NSApp.keyWindow === self.markup, !(self.markup?.firstResponder is NSTextView) {
    if !isPrivate { self.addMarkupToStack() }; return nil
   }
   if self.section == "History", let window = NSApp.keyWindow, window === self.editorWindow, !(window.firstResponder is NSTextView) {
    if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "a" { self.selectAllCaptures(); return nil }
    if flags.isEmpty, event.keyCode == 53, !self.captureSelection.isEmpty { self.clearCaptureSelection(); return nil }
   }
   if let window = NSApp.keyWindow, window === self.editorWindow || window === self.markup,
      !(window.firstResponder is NSTextView), self.section == "Workspace" {
    if self.selectedMark != nil, flags == .command, event.charactersIgnoringModifiers?.lowercased() == "d" {
     if !event.isARepeat { duplicateMark() }
     return nil
    }
    if self.selectedMark != nil, [123,124,125,126].contains(event.keyCode), flags.isEmpty || flags == .shift {
     nudge(event.keyCode,step:flags == .shift ? 10 : 1); return nil
    }
    if window === editorWindow, focusMode, event.keyCode == 53, selectedMark == nil, tool != ElementPicker.tool { toggleFocusMode(); return nil }
   }
   if self.tool == ElementPicker.tool, self.section == "Workspace", flags.isEmpty || (flags == .shift && event.keyCode == 48),
      let window = NSApp.keyWindow, window === self.editorWindow || window === self.markup,
      !(window.firstResponder is NSTextView), self.elementKey(event) { return nil }
   if flags.isEmpty, self.section == "Workspace", self.image != nil, let window = NSApp.keyWindow, window === self.editorWindow || window === self.markup, !(window.firstResponder is NSTextView) {
    if event.keyCode == 51 || event.keyCode == 117 { if self.selectedMark != nil { self.deleteMark(); return nil } }
    else if event.keyCode == 53 { if self.selectedMark != nil { self.selectedMark = nil; return nil } }
    else if let key = event.charactersIgnoringModifiers?.lowercased(), let tool = tools.first(where:{$0.key == key}) { self.chooseTool(tool.icon); return nil }
    // In quick markup, Escape (with nothing selected) finishes and Return copies and finishes.
    if window === self.markup {
     if event.keyCode == 53 { self.finishMarkup(); return nil }
     if event.keyCode == 36 || event.keyCode == 76 { self.finishMarkup(copy:true); return nil }
    }
   }
   if isPrivate { return event }
   if let action = self.shortcuts.first(where: { $0.value.code == event.keyCode && $0.value.modifiers == flags.rawValue })?.key { if !event.isARepeat { self.perform(action) }; return nil }
   return event
 }
 func nameBinding(_ id: UUID) -> Binding<String> {
  Binding(get:{ self.shots.first(where:{$0.id == id})?.name ?? "" },set:{ name in
   if let i = self.shots.firstIndex(where:{$0.id == id}) {
    self.shots[i].name = name
    self.historyChanged(self.shots[i],imageChanged:false)
    self.pruneCaptureSelection()
   }
  })
 }
 func select(_ id: UUID) { finishNote(); guard let shot = shots.first(where: {$0.id == id}) else { return }; selected = id; marks = shot.marks; redoMarks = shot.redo; undoStates = shot.undo; selectedMark = nil; section = "Workspace" }
 func remove(_ id: UUID) {
  removeCaptures([id])
  status = "Capture removed from history"
 }

 // Expiry can drop many captures together. Refilter only once, and never
 // submit an unrelated note just because the minute timer fired.
 func removeCaptures(_ ids: Set<UUID>) {
  guard !ids.isEmpty else { return }
  let removingOpenCapture = selected.map(ids.contains) ?? false
  if removingOpenCapture { finishNote() }
  for id in ids {
   thumbnails[id] = nil
   GalleryPreviewStore.shared.remove(id)
   if autoCopiedShot == id { autoCopiedShot = nil }
   stack.remove(id)
  }
  shots.removeAll { ids.contains($0.id) }
  if let appFilter, !shots.contains(where:{ $0.activeApp == appFilter }) { self.appFilter = nil }
  pruneCaptureSelection()
  deleteFromHistory(ids)
  if removingOpenCapture {
   selected = nil; selectedMark = nil; marks = []; undoStates = []; redoMarks = []
   if section != "History", let next = shots.first { select(next.id) }
  }
 }
 // While you type in a field (search, a capture name, a note), Command-V pastes text there instead of adding an image.
 func paste() { if let field = NSApp.keyWindow?.firstResponder as? NSTextView { field.paste(nil); return }; guard let im = NSImage(pasteboard: .general) else { status = "No image on the clipboard"; return }; add(im, name: "Clipboard image") }
 func undo() {
  finishNote()
  if let area = markupArea, let step = cropUndo.last, step.depth == undoStates.count {
   cropUndo.removeLast()
   cropRedo.append((step.depth,area.rect))
   resizeMarkupArea(step.rect,recording:false)
   return
  }
  if let previous = undoStates.popLast() { redoMarks.append(marks); marks = previous; selectedMark = nil; lastStyleEdit = nil } }
 func redo() {
  finishNote()
  if let area = markupArea, let step = cropRedo.last, step.depth == undoStates.count {
   cropRedo.removeLast()
   cropUndo.append((step.depth,area.rect))
   resizeMarkupArea(step.rect,recording:false)
   return
  }
  if let next = redoMarks.popLast() { undoStates.append(marks); marks = next; selectedMark = nil } }
 var savedURL: URL? { shots.first(where: {$0.id == selected})?.savedURL }
 func revealSavedImage() { if let url = savedURL { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
 var image: NSImage? { shots.first(where: {$0.id == selected})?.image }
 @Published var capturing = false { didSet { historySearch.refresh(self) } }
 var pins: [NSWindow] = []
 func load(_ url: URL) { guard let image = NSImage(contentsOf: url) else { status = "This file could not be opened"; return }; add(image, name: url.deletingPathExtension().lastPathComponent) }
 func add(_ image: NSImage, name: String, activeApp: String? = nil) {
  finishNote()
  var shot = Shot(image:image,name:name)
  shot.activeApp = activeApp
  shots.insert(shot,at:0)
  selected = shot.id
  marks = []; redoMarks = []; undoStates = []; selectedMark = nil
  section = "Workspace"
  chooseTool(isPrivate ? "drop.halffull" : defaultTool)
  historyChanged(shot)
  status = "Capture ready."
 }
 func open() { let p = NSOpenPanel(); p.allowedContentTypes = [.png,.jpeg,.heic,.tiff]; if p.runModal() == .OK, let url = p.url { load(url) } }
 // Without Screen Recording permission, macOS still lets screencapture "succeed" but returns only the wallpaper.
 // macOS applies a new grant only after a relaunch, so this check stays false until Snapline is reopened.
 func screenRecordingAllowed() -> Bool {
  if CGPreflightScreenCaptureAccess() { return true }
  _ = CGRequestScreenCaptureAccess()
  let alert = NSAlert()
  alert.messageText = "Snapline needs Screen Recording permission"
  alert.informativeText = "Turn on Snapline in System Settings > Privacy & Security > Screen Recording. If it is already on, quit and reopen Snapline: macOS only applies the permission after a restart."
  alert.addButton(withTitle:"Quit & Reopen"); alert.addButton(withTitle:"Open System Settings"); alert.addButton(withTitle:"Cancel")
  NSApp.activate(ignoringOtherApps:true)
  switch alert.runModal() {
  case .alertFirstButtonReturn: relaunch()
  case .alertSecondButtonReturn: NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
  default: break
  }
  status = "Screen Recording permission needed before capturing"
  return false
 }
 func relaunch() {
  let p = Process(); p.executableURL = URL(fileURLWithPath:"/bin/sh")
  p.arguments = ["-c","sleep 1; /usr/bin/open \"$0\"",Bundle.main.bundlePath]
  try? p.run(); NSApp.terminate(nil)
 }
 func capture(_ mode: String, privately: Bool = false) {
  guard !isPrivate, privateDraft == nil, !stack.delivering, reviewPair == nil, feedbackTarget == nil, linkDraft == nil else { return }
  guard markup == nil else { return }
  guard !capturing, screenRecordingAllowed() else { return }; capturing = true
  stack.close(); stack.dismissNotice()
  let preferences = workflow.modes[mode] ?? CapturePreferences()
  settingsMode = mode
  let wasActive = NSApp.isActive
  let previousApp = NSWorkspace.shared.frontmostApplication
  let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation,$0.frame,false) })
  dismissPreview(); dismissMarkup(); markupRestore = nil
  status = preferences.delay > 0 ? "Capturing \(mode.lowercased()) in \(preferences.delay) seconds…" : "Preparing \(mode.lowercased()) capture…"
  let windows = NSApp.windows.filter { $0.isVisible }; windows.forEach {$0.orderOut(nil)}
  // What happens to the picture is the same however it was taken. An area capture reports the display it was made on.
  let deliver: (NSImage?, NSScreen?, String?, AreaCrop?) -> Void = { captured, display, failure, area in
   let screen = display ?? screen
   self.capturing = false
   if let image = captured {
    if privately {
     let draft = Studio(isPrivate:true)
     self.privateDraft = draft
     self.clipboardRequest = UUID()
     draft.add(image,name:"Private capture")
     draft.showMarkup(draft.shots[0].id,screen:screen,autoCopy:false,area:area) { [weak self] in
      self?.privateDraft = nil
      if wasActive { windows.forEach { $0.orderFront(nil) }; self?.editorWindow?.makeKeyAndOrderFront(nil) }
      else { NSApp.deactivate(); previousApp?.activate(options:[]) }
     }
     return
    }
    let appName = previousApp == .current ? nil : previousApp?.localizedName
    self.add(image, name: "\(mode) capture",activeApp:appName)
    if preferences.copyAutomatically && preferences.destination != "Markup" {
     let id = self.selected
     self.copy { success in if success { self.autoCopiedShot = id } }
    }
    if self.workflow.sound { DispatchQueue.main.async { NSSound(named:"Pop")?.play() } }
    if preferences.destination == "Editor", let id = self.selected { self.showEditor(id) }
    else if preferences.destination == "Markup", let id = self.selected {
     // When finished, hand focus back to wherever you were: the Snapline windows you had open, or the app you were in.
     self.showMarkup(id,screen:screen,autoCopy:preferences.copyAutomatically,area:area,restore:{ [weak self] in
      if wasActive { windows.forEach { $0.orderFront(nil) }; self?.editorWindow?.makeKeyAndOrderFront(nil) } else { NSApp.deactivate(); previousApp?.activate(options:[]) }
     })
    }
    else {
     if wasActive { NSApp.deactivate() } else { previousApp?.activate(options:[]) }
     if !preferences.copyAutomatically { self.status = "Capture added to history" }
     if preferences.destination == "Thumbnail", let shot = self.shots.first { self.showPreview(shot,screen:screen) }
    }
   } else {
    windows.forEach { $0.orderFront(nil) }
    // Area selection activates Snapline, so a cancelled capture hands the keyboard back to the app you were in.
    if wasActive { self.editorWindow?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps:true) } else { previousApp?.activate(options:[]) }
    self.status = failure ?? "No image captured. Press Escape to cancel area or window selection."
   }
  }
  // The system screenshot tool: window picking, the full screen, and area selection where Snapline's own is not available.
  let system = {
   if privately {
    deliver(nil,nil,"Private capture requires the in-memory area picker.",nil)
    self.stack.notify("Private capture unavailable. The in-memory picker requires macOS 14 or later and screen access.",studio:self)
    return
   }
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
     deliver(failure == nil ? NSImage(contentsOf: temp) : nil, nil, failure, nil)
    }
   }
  }
  DispatchQueue.main.asyncAfter(deadline: .now() + Double(preferences.delay) + 0.4) {
   // Area freezes the screen and uses Snapline's own crosshair and loupe (AreaSelection.swift).
   guard mode == "Area", #available(macOS 14.0, *) else { system(); return }
   AreaSelection.begin(includeCursor: preferences.includeCursor, quickMarkup: privately || preferences.destination == "Markup", privately:privately) { outcome in
    switch outcome {
    case .captured(let image, let display, let area): deliver(image, display, nil, area)
    case .cancelled: deliver(nil, nil, "Capture cancelled", nil)
    case .unavailable: system()
    }
   }
  }
 }

 // The image as copied, saved or pinned: any text still being typed is committed first.
 func flattened() -> NSImage? { finishNote(); return output() }
 func output(extra: Mark? = nil) -> NSImage? {
 guard let im = image else { return nil }
 return render(im, marks: extra.map { marks.replacingMark(with:$0) } ?? marks, cache:resources(im))
 }
 func renderCapture(_ shot: Shot) -> NSImage? {
  let open = shot.id == selected
  guard let source = open ? shot.image : shot.detachedImage else { return nil }
  return render(source,marks:shot.marks,cache:open ? resources(source) : nil)
 }
 // Numbered notes are listed in a white column to the right of the image, so they never cover the capture.
 nonisolated static let noteStyle: [NSAttributedString.Key: Any] = [.font:NSFont.systemFont(ofSize:17),.foregroundColor:NSColor(calibratedWhite:0.08,alpha:1)]
 struct NoteLayout { var canvas: NSSize; var panel: CGFloat; var rows: [(mark: Mark, height: CGFloat)] }
 func noteLayout(_ size: NSSize, marks: [Mark]) -> NoteLayout {
  Self.makeNoteLayout(size,marks:marks)
 }
 nonisolated static func makeNoteLayout(_ size: NSSize, marks: [Mark]) -> NoteLayout {
  let noted = marks.filter { $0.tool == "number.circle" && !$0.note.isEmpty }.sorted { (Int($0.text) ?? 0) < (Int($1.text) ?? 0) }
  guard !noted.isEmpty else { return NoteLayout(canvas:size,panel:0,rows:[]) }
  // As wide as the longest note needs, within limits; longer notes wrap.
  let widest = noted.map { ceil(($0.note as NSString).size(withAttributes:Studio.noteStyle).width) }.max() ?? 0
  let panel = min(380,max(220,widest+86))
  let rows = noted.map { m in (mark:m,height:max(28,ceil((m.note as NSString).boundingRect(with:NSSize(width:panel-84,height:.greatestFiniteMagnitude),options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:Studio.noteStyle).height))) }
  let needed = rows.reduce(CGFloat(48)) { $0 + $1.height } + CGFloat(rows.count-1)*16
  return NoteLayout(canvas:NSSize(width:size.width+panel,height:max(size.height,needed)),panel:panel,rows:rows)
 }
 private var layoutCache: (size: NSSize, notes: [Mark], layout: NoteLayout)?
 func cachedLayout(_ size: NSSize, marks: [Mark]) -> NoteLayout {
  let notes = marks.filter { $0.tool == "number.circle" && !$0.note.isEmpty }
  if let cache = layoutCache, cache.size == size, cache.notes.count == notes.count,
     cache.notes == notes {
   return cache.layout
  }
  let layout = noteLayout(size,marks:notes)
  layoutCache = (size,notes,layout)
  return layout
 }
 func canvasSize() -> NSSize { image.map { cachedLayout($0.size,marks:marks).canvas } ?? .zero }
 struct EffectKey: Hashable {
  let tool: String
  let region: CGRect
  let strength: Float
  func hash(into hasher: inout Hasher) {
   hasher.combine(tool); hasher.combine(region.minX); hasher.combine(region.minY)
   hasher.combine(region.width); hasher.combine(region.height); hasher.combine(strength)
  }
 }
 final class RenderCache {
  let image: NSImage
  let pixels: CGImage?
  let density: CGFloat
  let effects = NSCache<EffectKeyBox, CGImage>()
  var scratch: NSBitmapImageRep?
  init(_ image: NSImage) {
   self.image = image
   pixels = image.cgImage(forProposedRect:nil,context:nil,hints:nil)
   density = pixels.map { CGFloat($0.width)/max(1,image.size.width) } ?? 1
   effects.totalCostLimit = 96 * 1024 * 1024
  }
 }
 final class EffectKeyBox: NSObject {
  let key: EffectKey
  init(_ key: EffectKey) { self.key = key }
  override var hash: Int { key.hashValue }
  override func isEqual(_ object: Any?) -> Bool { (object as? EffectKeyBox)?.key == key }
 }
 private var renderCache: RenderCache?
 func resources(_ image: NSImage) -> RenderCache {
  if let renderCache, renderCache.image === image { return renderCache }
  let cache = RenderCache(image); renderCache = cache; return cache
 }
 // Clear History drops every capture at once; nothing drawn for them may outlive it.
 func resetRenderCaches() {
  thumbnails = [:]; renderCache = nil; layoutCache = nil; autoCopiedShot = nil
  if !isPrivate { GalleryPreviewStore.shared.clear() }
 }
 func render(_ im: NSImage, marks: [Mark], cache: RenderCache? = nil) -> NSImage {
  let bitmap = paint(im,marks:marks,cache:cache)
  let result = NSImage(size:bitmap.size); result.addRepresentation(bitmap); return result
 }
 func paint(_ im: NSImage, marks: [Mark], cache: RenderCache?, tiles: [CGRect] = []) -> NSBitmapImageRep {
  let layout = cache == nil ? noteLayout(im.size,marks:marks) : cachedLayout(im.size,marks:marks)
  return Self.paintBitmap(im,marks:marks,layout:layout,cache:cache,tiles:tiles)
 }
 // Background previews use private image and bitmap objects. Only editor calls
 // pass a render cache, which never leaves the main actor.
 nonisolated static func paintBitmap(_ im: NSImage, marks: [Mark], layout: NoteLayout,
                                     cache: RenderCache? = nil, tiles: [CGRect] = []) -> NSBitmapImageRep {
 let size = im.size
 let canvas = layout.canvas
 let lift = canvas.height-size.height
 let pixels = cache?.pixels ?? im.cgImage(forProposedRect:nil,context:nil,hints:nil)
 let density = cache?.density ?? pixels.map { CGFloat($0.width)/max(1,size.width) } ?? 1
 let width = Int((canvas.width*density).rounded()), height = Int((canvas.height*density).rounded())
 let bitmap: NSBitmapImageRep
 if !tiles.isEmpty, let scratch = cache?.scratch, scratch.size == canvas {
  bitmap = scratch
 } else {
  bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:width,pixelsHigh:height,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
  bitmap.size = canvas
  if !tiles.isEmpty { cache?.scratch = bitmap }
 }
 NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:bitmap)
 if !tiles.isEmpty, let cg = NSGraphicsContext.current?.cgContext {
  // Keep the full bitmap coordinate system, including for antialiased curves across tile edges.
  let scale = CGAffineTransform(scaleX:canvas.width/CGFloat(width),y:canvas.height/CGFloat(height))
  let regions = tiles.map { $0.insetBy(dx:-64,dy:-64).applying(scale) }
  cg.clip(to:regions)
  for region in regions { cg.clear(region) }
 }
 if layout.panel > 0 { NSColor.white.setFill(); NSRect(origin:.zero,size:canvas).fill() }
 im.draw(in:NSRect(x:0,y:lift,width:size.width,height:size.height))
 NSGraphicsContext.current?.cgContext.saveGState(); NSBezierPath(rect:NSRect(x:0,y:lift,width:size.width,height:size.height)).addClip()
 let place = { (p: CGPoint) in CGPoint(x:p.x*size.width,y:lift+(1-p.y)*size.height) }
 let area = { (m: Mark) -> NSRect in let a = place(m.start), b = place(m.end); return NSRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(a.x-b.x),height:abs(a.y-b.y)) }
 // Spotlight dims the capture itself, before any mark, so arrows, text and numbers stay at full strength wherever they are.
 // All spotlit areas cut holes in one shared dimmed layer, so two of them never darken each other. The newest one sets how dark it is.
 let spots = marks.filter { $0.tool == "flashlight.on.fill" }.map(area)
 let shade = marks.last(where:{ $0.tool == "flashlight.on.fill" }).map { Studio.shade($0.width) } ?? 0
 dim(NSRect(x:0,y:lift,width:size.width,height:size.height),except:spots,alpha:shade)
 for m in marks {
 let a = place(m.start), r = area(m)
 m.tint.setFill()
 if let stroke = MarkGeometry(mark:m,image:size).stroke, let cg = NSGraphicsContext.current?.cgContext {
  cg.saveGState()
  cg.translateBy(x:0,y:canvas.height); cg.scaleBy(x:1,y:-1)
  m.tint.setStroke()
  cg.setLineWidth(m.width); cg.setLineCap(.round); cg.setLineJoin(.round)
  cg.addPath(stroke); cg.strokePath(); cg.restoreGState()
  continue
 }
 switch m.tool {
 case "rectangle.fill": r.fill()
 case "highlighter": m.tint.withAlphaComponent(0.28).setFill(); r.fill()
 case "textformat": (m.text as NSString).draw(at:CGPoint(x:a.x,y:a.y-28),withAttributes:[.font:Studio.textFont(m),.foregroundColor:m.tint])
 case "drop.halffull": NSColor.black.setFill(); r.fill()
 // Blur and Pixelate redraw from the undimmed capture, so the part of them outside a spotlight is dimmed again.
 case "aqi.medium", "squareshape.split.3x3": obscure(m,in:r,lift:lift,density:density,source:pixels,cache:cache); dim(r,except:spots,alpha:shade)
 default: break
 }
 }
 // Sample only the base with privacy effects applied. A later mask must also
 // update an earlier close-up. Solid masks always win over overlapping effects.
 let magnifiers = marks.filter { $0.tool == "plus.magnifyingglass" }
 let masks = marks.filter { $0.tool == "drop.halffull" }
 if !magnifiers.isEmpty {
  let privacy = marks.filter { ["aqi.medium","squareshape.split.3x3","drop.halffull","rectangle.fill"].contains($0.tool) }
  let source: NSImage
  if privacy.isEmpty { source = im }
  else {
   source = NSImage(size:size)
   source.addRepresentation(paintBitmap(im,marks:privacy,layout:makeNoteLayout(size,marks:privacy)))
  }
  let bounds = CGRect(x:0,y:lift,width:size.width,height:size.height)
  let positions = Magnifier.layout(marks,in:bounds)
  for mark in magnifiers {
   Magnifier.draw(source:source,region:area(mark),bounds:bounds,avoiding:[],tint:mark.tint,position:positions[mark.id])
  }
 }
 // Keep the badge visible on both the original detail and its enlargement.
 for mark in marks where mark.tool == "number.circle" {
  badge(mark,center:place(mark.start),diameter:mark.badgeDiameter)
 }
 NSColor.black.setFill()
 for mask in masks { area(mask).fill() }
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
 NSGraphicsContext.restoreGraphicsState()
 return bitmap
 }
 // Darkens part of the capture except the spotlit areas. The holes are cleared inside a transparency layer, so overlapping areas make one clean hole.
 nonisolated private static func dim(_ bounds: NSRect, except holes: [NSRect], alpha: CGFloat) {
  guard alpha > 0, let cg = NSGraphicsContext.current?.cgContext else { return }
  cg.saveGState(); cg.clip(to:bounds); cg.beginTransparencyLayer(auxiliaryInfo:nil)
  cg.setFillColor(NSColor.black.withAlphaComponent(alpha).cgColor); cg.fill(bounds)
  cg.setBlendMode(.clear); holes.forEach { cg.fill($0) }
  cg.endTransparencyLayer(); cg.restoreGState()
 }
 // Line width (2 to 18) sets the opacity of the black over the rest of the capture, from 0.3 to 0.85. The default of 4 gives about 0.5.
 nonisolated static func shade(_ width: CGFloat) -> CGFloat { 0.3+0.55*sqrt(min(1,max(0,(width-2)/16))) }
 // Blur and Pixelate work on the capture's own pixels inside the area, clamped at its edges so nothing from outside bleeds in.
 // Line width sets the strength. The result is flattened into the copied or saved image like any other mark.
 nonisolated static let effects = CIContext()
 nonisolated private static func obscure(_ m: Mark, in r: NSRect, lift: CGFloat, density: CGFloat, source: CGImage?, cache: RenderCache?) {
  guard let source, r.width >= 1, r.height >= 1 else { return }
  let input = CIImage(cgImage:source)
  let region = CGRect(x:r.minX*density,y:(r.minY-lift)*density,width:r.width*density,height:r.height*density).integral.intersection(input.extent)
  guard !region.isEmpty else { return }
  let strength = Float(max(6,m.width*3)*density)
  let key = EffectKeyBox(EffectKey(tool:m.tool,region:region,strength:strength))
  let destination = CGRect(x:region.minX/density,y:lift+region.minY/density,width:region.width/density,height:region.height/density)
  if let result = cache?.effects.object(forKey:key) { NSGraphicsContext.current?.cgContext.draw(result,in:destination); return }
  let clamped = input.cropped(to:region).clampedToExtent()
  let output: CIImage?
  // Pixellate alone samples one pixel per block, which leaves thin text as scattered dots; blurring first gives each block its average color.
  if m.tool == "squareshape.split.3x3" { let soften = CIFilter.gaussianBlur(); soften.inputImage = clamped; soften.radius = strength/2; let f = CIFilter.pixellate(); f.inputImage = soften.outputImage?.cropped(to:region).clampedToExtent(); f.scale = strength; f.center = region.origin; output = f.outputImage }
  else { let f = CIFilter.gaussianBlur(); f.inputImage = clamped; f.radius = strength; output = f.outputImage }
  guard let output, let result = Studio.effects.createCGImage(output.cropped(to:region),from:region,format:.RGBA8,colorSpace:source.colorSpace ?? CGColorSpace(name:CGColorSpace.sRGB)) else { return }
  cache?.effects.setObject(result,forKey:key,cost:result.bytesPerRow*result.height)
  NSGraphicsContext.current?.cgContext.draw(result,in:destination)
 }
 nonisolated private static func badge(_ m: Mark, center: CGPoint, diameter: CGFloat) {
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
 nonisolated static func textFont(_ m: Mark) -> NSFont { NSFont.boldSystemFont(ofSize:max(14,m.width*5)) }
 // PNG keeps text and UI edges sharp and is what chat apps like Discord and Slack expect. The bitmap's point size is kept,
 // so Retina captures carry 144 dpi and paste at their on-screen size in apps that read it.
 // Synchronous encoding for callers that need the bytes at once (history files on its own queue, drag export).
 nonisolated static func pngData(_ im: NSImage) -> Data? {
  let rep = (im.representations.first as? NSBitmapImageRep) ?? im.tiffRepresentation.flatMap { NSBitmapImageRep(data:$0) }
  return rep?.representation(using:.png,properties:[:])
 }
 // Each export owns a freshly drawn bitmap. Only the encoder accesses it after submission.
 private struct ExportBitmap: @unchecked Sendable { let value: NSBitmapImageRep }
 var clipboardRequest = UUID()
 private let exportQueue = DispatchQueue(label:"Snapline PNG",qos:.userInitiated)
 func encode<T>(_ image: NSImage, deliver: @escaping (Data) throws -> T, completion: @escaping (Result<T, Error>) -> Void) {
  guard let bitmap = image.representations.first as? NSBitmapImageRep else {
   completion(.failure(CocoaError(.fileWriteUnknown))); return
  }
  let input = ExportBitmap(value:bitmap)
  exportQueue.async {
   let result = Result {
    guard let data = input.value.representation(using:.png,properties:[:]) else { throw CocoaError(.fileWriteUnknown) }
    return try deliver(data)
   }
   DispatchQueue.main.async { completion(result) }
  }
 }
 private func recordExport(_ id: UUID, to url: URL) {
  guard let i = shots.firstIndex(where: { $0.id == id }) else { return }
  shots[i].savedURL = url
  historyChanged(shots[i],imageChanged:false)
 }
 @Published private(set) var savingCaptures = false
 var canSaveCurrentView: Bool {
  section == "History" ? !captureSelection.isEmpty && !savingCaptures : image != nil
 }
 func saveCurrentView() {
  if section == "History" { saveSelectedCaptures() } else { save() }
 }
 func save() {
  guard !isPrivate else { return }
  guard let im = flattened(), let id = selected else { return }
  let p = NSSavePanel(); p.allowedContentTypes = [.png]
  p.nameFieldStringValue = "Snapline-\(Int(Date().timeIntervalSince1970)).png"
  guard p.runModal() == .OK, let url = p.url else { return }
  status = "Saving PNG…"
  encode(im,deliver:{ try $0.write(to:url,options:.atomic) }) { result in
   switch result {
   case .success:
    self.recordExport(id,to:url)
    self.status = "Saved to \(url.path)"
   case .failure(let error): self.status = error.localizedDescription
   }
  }
 }
 private func saveSelectedCaptures() {
  guard canSaveCurrentView else { return }
  finishNote()
  let captures = visibleCaptures.filter { captureSelection.contains($0.id) }
  guard !captures.isEmpty else { return }
  let panel = NSOpenPanel()
  panel.canChooseFiles = false
  panel.canChooseDirectories = true
  panel.canCreateDirectories = true
  panel.prompt = "Save"
  panel.message = "Choose a folder for the selected captures."
  guard panel.runModal() == .OK, let directory = panel.url else { return }
  savingCaptures = true
  status = captures.count == 1 ? "Saving 1 PNG…" : "Saving \(captures.count) PNGs…"
  exportCaptures(captures,to:directory) { saved, firstError in
   self.savingCaptures = false
   if let firstError {
    self.status = "Saved \(saved) of \(captures.count) captures. \(firstError)"
   } else {
    self.status = saved == 1 ? "Saved 1 capture to \(directory.path)" : "Saved \(saved) captures to \(directory.path)"
   }
  }
 }
 func exportCaptures(_ captures: [Shot], to directory: URL, completion: @escaping (Int, String?) -> Void) {
  var pending = captures.makeIterator()
  var saved = 0
  var firstError: String?
  // Keep at most one flattened capture in memory while this batch is encoding.
  func next() {
   while let shot = pending.next() {
    guard let image = renderCapture(shot) else {
     if firstError == nil { firstError = "\(shot.name): Original image unavailable." }
     continue
    }
    let filename = DragExport.filename(shot.name)
    encode(image,deliver:{ try Studio.writeNewPNG($0,filename:filename,to:directory) }) { result in
     switch result {
     case .success(let url):
      saved += 1
      self.recordExport(shot.id,to:url)
     case .failure(let error):
      if firstError == nil { firstError = "\(shot.name): \(error.localizedDescription)" }
     }
     next()
    }
    return
   }
   completion(saved,firstError)
  }
  next()
 }
 nonisolated private static func writeNewPNG(_ data: Data, filename: String, to directory: URL) throws -> URL {
  let files = FileManager.default
  // Stage the complete PNG in the chosen folder so each move can safely try the next available name.
  let temporary = directory.appendingPathComponent(".snapline-\(UUID().uuidString)")
  try data.write(to:temporary,options:.atomic)
  defer { try? files.removeItem(at:temporary) }
  let stem = String(filename.dropLast(4))
  var number = 1
  while true {
   let name = number == 1 ? filename : "\(stem) \(number).png"
   let destination = directory.appendingPathComponent(name)
   do {
    try files.moveItem(at:temporary,to:destination)
    return destination
   } catch let error as CocoaError where error.code == .fileWriteFileExists {
    number += 1
   }
  }
 }
 // Each clipboard action supersedes older work, including OCR.
 private func shareImage(region: CGRect?) -> NSImage? {
  if let region { return flattenedRegion(region) }
  return flattened()
 }
 func copy(to pasteboard: NSPasteboard = .general, region: CGRect? = nil, successMessage: String = "Copied to clipboard as PNG", completion: @escaping (Bool) -> Void = { _ in }) {
  let request = UUID(); clipboardRequest = request
  let stamp = pasteboard.changeCount
  guard !isPrivate, let im = shareImage(region:region) else { completion(false); return }
  if region != nil { markupAutoCopy = false }
  status = "Preparing PNG…"
  encode(im,deliver:{ $0 }) { result in
   guard self.clipboardRequest == request else { completion(false); return }
   guard case .success(let png) = result else { self.status = "Could not encode PNG"; completion(false); return }
   guard pasteboard.changeCount == stamp else { self.status = "Clipboard changed. Copy cancelled."; completion(false); return }
   pasteboard.clearContents()
   let success = pasteboard.setData(png,forType:.png)
   self.status = success ? successMessage : "Clipboard unavailable. Your capture is still in history."
   completion(success)
  }
 }
 func pin() { guard !isPrivate, let im=flattened() else{return};let w=NSWindow(contentRect:NSRect(x:100,y:100,width:480,height:320),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false);w.title="Pinned capture";w.level = .floating; let view=NSImageView();view.image=im;view.imageScaling = .scaleProportionallyUpOrDown;w.contentView=view;w.isReleasedWhenClosed=false;w.makeKeyAndOrderFront(nil);pins.append(w);status="Pinned above other windows" }
 func ocr(region: CGRect? = nil, completion: @escaping (Bool) -> Void = { _ in }) {
  guard !isPrivate, let im = shareImage(region:region),
        let cg = im.cgImage(forProposedRect:nil,context:nil,hints:nil) else { completion(false); return }
  if region != nil { markupAutoCopy = false }
  let token = UUID(), stamp = NSPasteboard.general.changeCount
  clipboardRequest = token
  status = "Recognizing text…"
  DispatchQueue.global(qos:.userInitiated).async {
   let result = Result {
    let request = VNRecognizeTextRequest()
    try VNImageRequestHandler(cgImage:cg).perform([request])
    return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator:"\n")
   }
   DispatchQueue.main.async {
    guard self.clipboardRequest == token else { completion(false); return }
    switch result {
    case .success(let text):
     guard !text.isEmpty else { self.status = "No text found"; completion(false); return }
     guard NSPasteboard.general.changeCount == stamp else { self.status = "Clipboard changed. Copy cancelled."; completion(false); return }
     NSPasteboard.general.clearContents()
     let copied = NSPasteboard.general.setString(text,forType:.string)
     self.status = copied ? "Recognized text copied" : "Clipboard unavailable"
     completion(copied)
    case .failure(let error): self.status = error.localizedDescription; completion(false)
    }
   }
  }
 }

}
// Interface tokens. See DESIGN.md for the reasoning behind them.
// Chrome is drawn with the system's semantic colors, materials and controls, so it follows light and dark mode and the accent color set in System Settings.
let hairline = Color(nsColor:.separatorColor)
let windowBackground = Color(nsColor:.windowBackgroundColor)
let fieldBackground = Color(nsColor:.textBackgroundColor)
// The stage sits a step below the window background in both appearances, so the capture reads as the raised thing.
let stageColor = Color(nsColor:NSColor(name:nil) { $0.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua ? NSColor(white:0.115,alpha:1) : NSColor(white:0.9,alpha:1) })
// Annotation colors are fixed values rather than dynamic system colors, so an exported image does not depend on the appearance it was made in.
let markRed = Color(red:1,green:0.231,blue:0.188)
let swatches: [(String, Color)] = [
 ("Red", markRed), ("Orange", Color(red:1,green:0.584,blue:0)), ("Yellow", Color(red:1,green:0.8,blue:0)),
 ("Green", Color(red:0.204,green:0.78,blue:0.349)), ("Blue", Color(red:0,green:0.478,blue:1)),
 ("Purple", Color(red:0.686,green:0.322,blue:0.871)), ("Pink", Color(red:1,green:0.176,blue:0.333)),
 ("Black", Color(red:0.11,green:0.11,blue:0.118)), ("White", Color.white)
]
let tools: [(icon: String, title: String, key: String, hint: String)] = [
 ("cursorarrow","Select","v","Click a mark to edit it. Press E to select part of the screenshot"),
 ("viewfinder","Find Element","e","Click an element or drag a box. Tab cycles targets. M magnifies a locked selection"),
 ("arrow.up.right","Arrow","a","Drag from the tail to the point"),
 ("rectangle","Rectangle","r","Drag to outline an area"),
 ("circle","Ellipse","o","Drag to circle an area"),
 ("line.diagonal","Line","l","Drag to draw a straight line"),
 ("rectangle.fill","Filled Rectangle","f","Drag to cover an area with color"),
 ("highlighter","Highlight","h","Drag over what you want to stand out"),
 ("flashlight.on.fill","Spotlight","s","Drag around what matters. Add more regions to keep them bright"),
 ("number.circle","Note","n","Click to add a numbered note. Click a number or its note to edit it"),
 ("pencil","Draw","d","Drag to draw freehand"),
 ("textformat","Text","t","Click to add text. With Select, click the selected text again to edit it"),
 ("aqi.medium","Blur","b","Drag to blur an area. Use Redact for sensitive details"),
 ("squareshape.split.3x3","Pixelate","p","Drag to pixelate an area. Use Redact for sensitive details"),
 ("drop.halffull","Redact","x","Drag to cover details in copies and exports. History keeps the original")
]
// A tool's identifier is also its symbol, except Draw: a pencil reads as the highlighter at this size, so it shows the freehand squiggle Preview uses for Sketch.
func toolSymbol(_ tool: String) -> String { tool == "pencil" ? "scribble" : tool }

// Shortcuts are written the way menus show them: plain glyphs in a quiet color.
struct Shortcut: View {
 var text: String
 var body: some View { Text(text).monospacedDigit().foregroundStyle(.tertiary).lineLimit(1).fixedSize() }
}
// The small print under a group of settings.
func footnote(_ text:String)->some View { Text(text).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth:.infinity,alignment:.leading) }
// The standard empty state: a large symbol, a title, a line of explanation, then whatever actions make sense.
struct Placeholder<Actions: View>: View {
 var symbol: String
 var title: String
 var message: String
 @ViewBuilder var actions: Actions
 var body: some View {
  VStack(spacing:0) {
   Image(systemName:symbol).font(.system(size:48,weight:.light)).foregroundStyle(.tertiary).padding(.bottom,12).accessibilityHidden(true)
   Text(title).font(.title2.weight(.semibold))
   Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.top,4)
   actions
  }.padding(40).frame(maxWidth:.infinity,maxHeight:.infinity)
 }
}
// The annotation colors, shared by the inspector and by quick markup.
struct SwatchGrid: View {
 @ObservedObject var s: Studio
 var custom = true
 var body: some View {
  LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:4),count:5),spacing:6) {
   ForEach(swatches.indices,id:\.self) { i in
    let color = swatches[i].1
    let on = s.activeMark.map { NSColor(color).usingColorSpace(.extendedSRGB) == $0.tint.usingColorSpace(.extendedSRGB) } ?? (s.color == color)
    Button { s.styleColor = color } label: {
     Circle().fill(swatches[i].1).frame(width:20,height:20).overlay(Circle().strokeBorder(Color.primary.opacity(0.3),lineWidth:0.5))
      .padding(4).overlay(Circle().strokeBorder(Color.primary.opacity(on ? 0.8 : 0),lineWidth:2)).contentShape(Circle())
    }.buttonStyle(.plain).help(swatches[i].0).accessibilityLabel(swatches[i].0).accessibilityAddTraits(on ? .isSelected : [])
   }
   if custom { ColorPicker("Custom Color",selection:$s.styleColor,supportsOpacity:false).labelsHidden().help("Custom Color") }
  }
 }
}

// Each family keeps a direct button for the main tool. The menu exposes variants
// without taking away their individual keys or changing stored tool identifiers.
private struct ToolFamily: Identifiable {
 let title: String
 let primary: String
 let variants: [String]
 var id: String { primary }
 var members: [String] { [primary] + variants }

 init(_ title: String, _ primary: String, _ variants: String...) {
  self.title = title; self.primary = primary; self.variants = variants
 }

 static let dock = [
  ToolFamily("Selection","cursorarrow","viewfinder"),
  ToolFamily("Arrows and Lines","arrow.up.right","line.diagonal"),
  ToolFamily("Shapes","rectangle","circle","rectangle.fill"),
  ToolFamily("Drawing","pencil","highlighter"),
  ToolFamily("Text","textformat"),
  ToolFamily("Note","number.circle"),
  ToolFamily("Effects","flashlight.on.fill","aqi.medium","squareshape.split.3x3"),
  ToolFamily("Redact","drop.halffull")
 ]

 // Only offer conversions that retain the original geometry and intent.
 static func alternatives(for tool: String) -> [String] {
  switch tool {
  case "arrow.up.right","line.diagonal": return ["arrow.up.right","line.diagonal"]
  case "rectangle","circle","rectangle.fill": return ["rectangle","circle","rectangle.fill"]
  case "aqi.medium","squareshape.split.3x3": return ["aqi.medium","squareshape.split.3x3"]
  default: return []
  }
 }
}

// The same stored width has different meanings in the renderer. Show the
// rendered value instead of asking the user to adjust line width for a blur.
private struct MarkStyleControls: View {
 @ObservedObject var s: Studio
 var quick = false
 private var tool: String { s.activeMark?.tool ?? s.tool }
 static func usesColor(_ tool: String) -> Bool {
  !["cursorarrow","viewfinder","drop.halffull","flashlight.on.fill","aqi.medium","squareshape.split.3x3"].contains(tool)
 }
 private var adjustment: (title: String, value: String)? {
  let width = s.styleWidth
  switch tool {
  case "textformat": return ("Text Size","\(Int(max(14,width*5))) pt")
  case "number.circle":
   guard let mark = s.activeMark else { return nil }
   return ("Marker Size","\(Int(mark.badgeDiameter.rounded())) pt")
  case "flashlight.on.fill": return ("Background Dimming","\(Int((Studio.shade(width)*100).rounded()))%")
  case "aqi.medium": return ("Blur Radius","\(Int(width*3)) pt")
  case "squareshape.split.3x3": return ("Block Size","\(Int(width*3)) pt")
  case "arrow.up.right","line.diagonal","pencil","rectangle","circle": return ("Line Width","\(Int(width)) pt")
  default: return nil
  }
 }
 private var guidance: String? {
  switch tool {
  case "drop.halffull": return s.isPrivate ? "Review every mask before copying. The private original is discarded when you finish." : "Copies and exports have a solid black mask. The editable original stays in history."
  case "aqi.medium","squareshape.split.3x3": return "Details may still be readable. Use Redact for private information."
  case "flashlight.on.fill": return "Dimming applies to every spotlight in this capture."
  case "cursorarrow": return "Select a mark to edit it, or find a button or label in the screenshot."
  case "viewfinder": return "Click a target or drag a box, then choose an action. Tab cycles nested targets."
  default: return nil
  }
 }
 var body: some View {
  if tool == "plus.magnifyingglass", let mark = s.activeMark {
   Picker("Magnification",selection:Binding(get:{ mark.calloutZoom ?? 0 },set:{ value in
    s.applyStyle { $0.calloutZoom = value == 0 ? nil : value }
   })) {
    Text("Automatic").tag(CGFloat.zero)
    ForEach([1.5,2,3,4] as [CGFloat],id:\.self) { value in
     Text(value.formatted() + "×").tag(value)
    }
   }
   Text("Drag the close-up to reposition it. Zoom decreases if space is limited.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
   Button("Reset Position") { s.applyStyle { $0.calloutCenter = nil } }.disabled(mark.calloutCenter == nil)
  }
  let alternatives = ToolFamily.alternatives(for:tool)
  if let mark = s.activeMark, !alternatives.isEmpty {
   Picker("Style",selection:Binding(get:{ mark.tool },set:{ variant in
    guard variant != mark.tool, s.activeMark == mark else { return }
    var changed = mark
    changed.tool = variant
    s.chooseTool("cursorarrow")
    s.commit(s.marks.replacingMark(with:changed))
   })) {
    ForEach(alternatives,id:\.self) { icon in
     Text(tools.first { $0.icon == icon }?.title ?? icon).tag(icon)
    }
   }.labelsHidden().accessibilityLabel("Mark style")
  }
  if Self.usesColor(tool) {
   if !quick { Text("Color").font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
   SwatchGrid(s:s,custom:!quick)
  }
  if let adjustment {
   VStack(spacing:4) {
    HStack {
     Text(adjustment.title).fontWeight(.semibold)
     Spacer()
     Text(adjustment.value).monospacedDigit()
    }.font(.caption).foregroundStyle(.secondary)
    if tool == "number.circle", let mark = s.activeMark {
     Slider(value:Binding(get:{ mark.badgeDiameter },set:{ value in
      guard s.activeMark?.id == mark.id else { return }
      s.applyStyle { $0.counterDiameter = value.rounded() }
     }),in:8...max(96,mark.badgeDiameter))
      .controlSize(.small).accessibilityLabel(adjustment.title).accessibilityValue(adjustment.value)
    } else {
     Slider(value:Binding(get:{ s.styleWidth },set:{ s.styleWidth = $0.rounded() }),in:2...18)
      .controlSize(.small).accessibilityLabel(adjustment.title).accessibilityValue(adjustment.value)
    }
   }
  }
  if let guidance {
   Text(guidance).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
  }
  if !quick && tool == "cursorarrow" {
   Button { s.chooseTool(ElementPicker.tool) } label: {
    Label("Find Element",systemImage:"viewfinder").frame(maxWidth:.infinity)
   }.help("Find Element (E)")
  }
 }
}

struct MarkActions: View {
 @ObservedObject var s: Studio
 var dismiss: () -> Void = {}
 var body: some View {
  if let mark = s.activeMark {
   if !s.isPrivate, mark.supportsFeedback {
    Button {
     dismiss()
     s.editFeedback(mark)
    } label: { Label(mark.feedback == nil ? "Suggest Change" : "Edit Instruction",systemImage:"text.bubble").frame(maxWidth:.infinity) }
   }
   if let size = s.image?.size, let text = AgentFeedback.instruction(for:mark,size:size) {
    Text(verbatim:text).font(.callout).fixedSize(horizontal:false,vertical:true).lineLimit(4)
   }
   if mark.editsInline {
    Button {
     dismiss()
     s.beginNote(mark)
    } label: {
     Label(mark.tool == "textformat" ? "Edit Text" : "Edit Note",systemImage:"square.and.pencil").frame(maxWidth:.infinity)
    }
   }
   Button(role:.destructive) {
    s.deleteMark()
    dismiss()
   } label: {
    Label("Delete Mark",systemImage:"trash").frame(maxWidth:.infinity)
   }.help("Delete the selected mark (⌫)")
  }
 }
}

// MARK: Sidebar: capture history, with All Captures above it.
struct SidebarView: View {
 let s: Studio
 @ObservedObject var updates: SidebarUpdates
 @State private var renaming: UUID?
 @FocusState private var nameFocused: Bool
 var body: some View {
  if !updates.collapsed { sidebarList }
 }
 private var sidebarList: some View {
  List(selection:Binding<String?>(get:{ s.section == "History" ? "all" : s.selected?.uuidString },set:{ pick in
   if pick == "all" { s.finishNote(); s.section = "History" } else if let id = pick.flatMap({ UUID(uuidString:$0) }) { s.select(id) }
  })) {
   Label("All Captures",systemImage:"square.grid.2x2").badge(s.shots.count).tag("all")
   Section("History") {
    if s.shots.isEmpty { Text("No captures yet").foregroundStyle(.secondary) }
    ForEach(s.shots) { row($0).tag($0.id.uuidString) }
   }
  }
  .listStyle(.sidebar)
  .onChange(of:nameFocused) { if !$0 { renaming = nil } }
  .safeAreaInset(edge:.bottom,spacing:0) {
   HStack {
    Button { s.settings = true } label: { Label("Settings",systemImage:"gearshape") }.buttonStyle(.borderless).help("Settings (⌘,)")
    Spacer()
   }.padding(.horizontal,14).padding(.vertical,10)
  }
 }
 func row(_ shot: Shot) -> some View {
  let content = HStack(spacing:8) {
   GalleryThumbnail(shot:shot,nearby:{
    guard let index = s.shots.firstIndex(where:{ $0.id == shot.id }) else { return [] }
    return s.shots.neighbors(of:index)
   }).frame(width:40,height:28).background(Color.primary.opacity(0.06))
    .clipShape(RoundedRectangle(cornerRadius:4,style:.continuous)).overlay(RoundedRectangle(cornerRadius:4,style:.continuous).strokeBorder(Color.primary.opacity(0.14),lineWidth:0.5))
   VStack(alignment:.leading,spacing:1) {
    if renaming == shot.id { TextField("Name",text:s.nameBinding(shot.id)).textFieldStyle(.plain).focused($nameFocused).onSubmit { renaming = nil }.onExitCommand { renaming = nil } }
    else { Text(shot.name.isEmpty ? "Untitled" : shot.name).lineLimit(1) }
    Text(shot.date,style:.time).font(.caption).foregroundStyle(.secondary)
   }
   Spacer(minLength:0)
  }.padding(.vertical,2).contentShape(Rectangle())
  return Group {
   if renaming == shot.id { content }
   else { content.onDrag { s.makeDragExport(shot.id)?.itemProvider() ?? NSItemProvider() } }
  }.contextMenu {
   Button(shot.favorite ? "Remove from Favorites" : "Add to Favorites") { s.toggleFavorite(shot.id) }
   Button("Rename") { renaming = shot.id; DispatchQueue.main.async { nameFocused = true } }
   Button("Delete",role:.destructive) { s.remove(shot.id) }
  }
 }
}

struct ContentView: View {
 @ObservedObject var s=Studio.shared
 var body: some View {
  Group { if s.section == "History" { history } else { workspace } }
  .frame(minWidth:600,minHeight:420)
  .onAppear { s.installKeyboard(); if CommandLine.arguments.contains("--demo") {
   let demo = NSImage(size:NSSize(width:1000,height:620));demo.lockFocus();NSColor(calibratedRed:0.95,green:0.96,blue:0.99,alpha:1).setFill();NSRect(x:0,y:0,width:1000,height:620).fill()
   ("A clearer way to share an idea." as NSString).draw(at:NSPoint(x:90,y:430),withAttributes:[.font:NSFont.systemFont(ofSize:38,weight:.bold),.foregroundColor:NSColor.darkGray])
   ("Capture. Mark it up. Make your point." as NSString).draw(at:NSPoint(x:90,y:370),withAttributes:[.font:NSFont.systemFont(ofSize:22),.foregroundColor:NSColor.gray])
   NSColor.white.setFill();NSBezierPath(roundedRect:NSRect(x:90,y:90,width:820,height:220),xRadius:18,yRadius:18).fill();demo.unlockFocus();s.add(demo,name:"Example capture")
   let red = NSColor(markRed), blue = NSColor(swatches[4].1)
   s.commit([Mark(tool:"rectangle",start:CGPoint(x:0.07,y:0.23),end:CGPoint(x:0.84,y:0.39),tint:blue,width:4),Mark(tool:"arrow.up.right",start:CGPoint(x:0.5,y:0.72),end:CGPoint(x:0.35,y:0.43),tint:red,width:5),Mark(tool:"number.circle",start:CGPoint(x:0.14,y:0.62),end:CGPoint(x:0.14,y:0.62),text:"1",tint:red,note:"Note goes here"),Mark(tool:"number.circle",start:CGPoint(x:0.14,y:0.74),end:CGPoint(x:0.14,y:0.74),text:"2",tint:red),Mark(tool:"pencil",start:CGPoint(x:0.62,y:0.6),end:CGPoint(x:0.62,y:0.6),points:[CGPoint(x:0.62,y:0.6),CGPoint(x:0.7,y:0.56),CGPoint(x:0.78,y:0.6),CGPoint(x:0.8,y:0.7),CGPoint(x:0.74,y:0.78),CGPoint(x:0.64,y:0.78),CGPoint(x:0.59,y:0.7),CGPoint(x:0.63,y:0.61)],tint:red,width:4)])
   if CommandLine.arguments.contains("--elements") { elementDemo(s,magnified:CommandLine.arguments.contains("--magnify")) }
   if CommandLine.arguments.contains("--markup"), let id = s.selected {
    var area: AreaCrop?
    if CommandLine.arguments.contains("--area"), let pixels = demo.cgImage(forProposedRect:nil,context:nil,hints:nil) {
     let bounds = CGRect(origin:.zero,size:demo.size)
     area = AreaCrop(source:pixels,bounds:bounds,edges:[],rect:bounds)
    }
    s.showMarkup(id,screen:nil,autoCopy:false,area:area,restore:nil)
   }
   if CommandLine.arguments.contains("--thumbnail"), let shot = s.shots.first { s.showPreview(shot,screen:nil,copied:true) }
   if CommandLine.arguments.contains("--selection") { AreaSelection.demo(demo,hover:CommandLine.arguments.contains("--hover")) }
   if CommandLine.arguments.contains("--stack") {
    if let id = s.selected { s.stack.add(id) }
    s.add(demo,name:"Second capture")
    if let id = s.selected { s.stack.add(id) }
    s.add(demo,name:"Third capture")
    s.openStack(recent:true)
   }
   if CommandLine.arguments.contains("--finder") { MenuBarFinder.shared.open() }
   if CommandLine.arguments.contains("--bar") { MenuBarShelf.shared.open(all:CommandLine.arguments.contains("--all")) }
  }; if CommandLine.arguments.contains("--history") { s.section = "History" }; if CommandLine.arguments.contains("--settings") { s.showSettings(CommandLine.arguments.firstIndex(of:"--tab").flatMap { CommandLine.arguments.dropFirst($0+1).first }.flatMap(SettingsTab.init)) }; screenshotIfNeeded()  }
  .background(Group {
   Button(""){s.open()}.keyboardShortcut("o")
   Button(""){s.paste()}.keyboardShortcut("v")
   Button(""){s.saveCurrentView()}.keyboardShortcut("s").disabled(!s.canSaveCurrentView)
   Button(""){s.undo()}.keyboardShortcut("z").disabled(!s.canUndo)
   Button(""){s.redo()}.keyboardShortcut("z",modifiers:[.command,.shift]).disabled(!s.canRedo)
   Button(""){s.settings = true}.keyboardShortcut(",")
  }.hidden())
 }

 // MARK: Workspace: the capture on its stage, the tool bar floating over it, the inspector beside it.
 var workspace: some View {
  HStack(spacing:0) {
   VStack(spacing:0) { stageView.frame(maxWidth:.infinity,maxHeight:.infinity); Divider(); statusBar }
   if s.inspector && s.image != nil && !s.focusMode { Divider(); inspector.frame(width:250).background(windowBackground) }
  }
 }
 var stageView: some View {
  ZStack {
   stageColor
   if s.image != nil { NotesStage(s:s) { EditorViewport(s:s) }.padding(.horizontal,24).padding(.top,42).padding(.bottom,84) } else { emptyStage }
  }
  .overlay(alignment:.bottom) { if s.image != nil { ToolDock(s:s).padding(.bottom,18) } }
  .feedbackEditor(s)
  .linkSharing(s)
  .clipped()
  .onDrop(of:[.fileURL],isTargeted:nil){providers in guard let p=providers.first else{return false};_ = p.loadObject(ofClass:URL.self){url,_ in if let url {Task{@MainActor in s.load(url)}}};return true}
 }
 var emptyStage: some View {
  Placeholder(symbol:"camera.viewfinder",title:"Take your first screenshot",message:"Capture part of your screen, paste an image,\nor drop a file here.") {
   HStack(spacing:10) {
    Button("Capture Area") { s.capture("Area") }.buttonStyle(.borderedProminent).disabled(s.capturing)
    Button("Private Area…") { s.perform("PrivateArea") }.help("Review before copying. The original stays out of history.")
    Button("Open Image…") { s.open() }
   }.controlSize(.large).padding(.top,18)
   HStack(spacing:20) {
    ForEach([("Area","Area"),("Window","Window"),("Screen","Fullscreen")],id:\.1) { title, mode in HStack(spacing:6) { Text(title).foregroundStyle(.secondary); Shortcut(text:s.shortcuts[mode]?.label ?? "") } }
   }.font(.callout).padding(.top,22)
  }
 }
 var statusBar: some View {
  HStack(spacing:12) {
   Text(s.status).lineLimit(1).layoutPriority(1)
   Spacer(minLength:12)
   if s.image != nil, let t = tools.first(where:{$0.icon == s.tool}) { Text("\(t.title) (\(t.key.uppercased())): \(t.hint.prefix(1).lowercased() + t.hint.dropFirst())").lineLimit(1).truncationMode(.tail) }
  }.font(.system(size:11)).foregroundStyle(.secondary).padding(.horizontal,12).frame(height:24).background(windowBackground)
 }

 // MARK: Inspector
 func group<V: View>(_ title:String,@ViewBuilder _ content:()->V)->some View {
  VStack(alignment:.leading,spacing:8) { Text(title).font(.system(size:11,weight:.semibold)).foregroundStyle(.secondary); content() }
 }
 var inspector: some View {
  ScrollView {
   VStack(alignment:.leading,spacing:14) {
    MarkStyleControls(s:s)
    if s.activeMark != nil {
     Divider()
     group("Selection") {
      MarkActions(s:s)
      if s.tool != "cursorarrow" {
       Button("Move or Resize") { s.chooseTool("cursorarrow") }.help("Select (V)")
      }
     }
    }
    Divider()
    group("Image") {
     if s.canShareLink {
      Button { s.reviewLink() } label: { Label("Upload to Link…",systemImage:"link").frame(maxWidth:.infinity) }
     }
     Button { s.ocr() } label: { Label("Copy Text",systemImage:"text.viewfinder").frame(maxWidth:.infinity) }.help("Recognize the text in this capture and copy it")
     Button { s.previewFeedback() } label: { Label("Preview Agent Feedback",systemImage:"text.bubble").frame(maxWidth:.infinity) }
     Button { s.pin() } label: { Label("Pin Above Windows",systemImage:"pin").frame(maxWidth:.infinity) }.help("Keep this capture floating above other windows")
    }.disabled(s.image == nil)
    if let url = s.savedURL {
     Divider()
     group("Saved") {
      Text(url.path).font(.system(size:11)).textSelection(.enabled).lineLimit(3).help(url.path)
      Button { s.revealSavedImage() } label: { Text("Show in Finder").frame(maxWidth:.infinity) }
      Text("Save again to include later edits.").font(.system(size:11)).foregroundStyle(.secondary)
     }
    }
   }.padding(14)
  }
 }

 // MARK: All Captures
 var history: some View {
  let listing = s.galleryListing
  let shown = listing.captures
  return Group {
   if s.shots.isEmpty {
    Placeholder(symbol:"photo.on.rectangle.angled",title:"No Captures",message:"Take a capture or open an image, and it shows up here.") {
     Button("Capture Area") { s.capture("Area") }.buttonStyle(.borderedProminent).controlSize(.large).disabled(s.capturing).padding(.top,18)
    }
   } else if shown.isEmpty {
    if let progress = s.searchProgress {
     ProgressView(progress)
    } else {
     Placeholder(symbol:"magnifyingglass",title:s.search.isEmpty ? "No Matching Captures" : "No Results for “\(s.search)”",message:"Try another filter, capture name, note or phrase from the image.") { EmptyView() }
    }
   } else {
    ScrollView {
     LazyVStack(alignment:.leading,spacing:16) {
      ForEach(listing.days,id:\.self) { day in
       Text(Calendar.current.isDateInToday(day) ? "Today" : Calendar.current.isDateInYesterday(day) ? "Yesterday" : day.formatted(date:.long,time:.omitted)).font(.headline)
       LazyVGrid(columns:[GridItem(.adaptive(minimum:200),spacing:20)],spacing:24) {
        ForEach(listing.groups[day] ?? []) { historyCard($0,listing:listing) }
       }.padding(.bottom,12)
      }
     }.padding(24)
     Button { s.showSettings(.general) } label: {
      HStack(spacing:4) {
       Text("Keep Captures").foregroundStyle(.secondary)
       Text(s.historyRetention.rawValue)
       Image(systemName:"chevron.right").font(.caption2)
      }
     }.buttonStyle(.link).font(.caption).help("Change capture history settings").padding(.bottom,20)
    }
   }
  }
  .frame(maxWidth:.infinity,maxHeight:.infinity).background(fieldBackground)
  .safeAreaInset(edge:.top,spacing:0) {
   if !s.shots.isEmpty { GalleryFilters(s:s,listing:listing) }
  }
  .sheet(item:$s.reviewPair) { pair in RevisionReview(s:s,pair:pair) }
  .safeAreaInset(edge:.bottom,spacing:0) {
   VStack(spacing:0) {
    Divider()
    HStack(spacing:12) {
     Text(s.searchProgress ?? s.status).lineLimit(1).truncationMode(.tail).help(s.searchProgress ?? s.status)
      .font(.system(size:11)).foregroundStyle(.secondary)
     Spacer(minLength:8)
     if !shown.isEmpty {
      if !s.captureSelection.isEmpty {
       Text("\(s.captureSelection.count) selected").monospacedDigit().foregroundStyle(.secondary)
       if s.captureSelection.count == 2 {
        Button("Compare") { s.reviewPair = ReviewPair(s.shots.filter { s.captureSelection.contains($0.id) }) }
       }
       Button("Add to Stack") { s.addSelectionToStack() }
       Button("Clear Selection") { s.clearCaptureSelection() }
      }
      if s.captureSelection.count < shown.count {
       Button("Select All") { s.selectAllCaptures() }.help("Select all visible captures (⌘A)")
      }
      Button("Save Selected…") { s.saveCurrentView() }
       .disabled(!s.canSaveCurrentView).help("Save selected captures as PNGs (⌘S)")
     }
    }.controlSize(.small).padding(.horizontal,12).padding(.vertical,8).background(windowBackground)
   }
  }
 }
 func historyCard(_ shot: Shot, listing: GalleryListing) -> some View {
  let on = s.captureSelection.contains(shot.id)
  return VStack(alignment:.leading,spacing:8) {
   ZStack(alignment:.topTrailing) {
    Button { s.select(shot.id) } label: {
     GalleryThumbnail(shot:shot,nearby:{ listing.nearby(shot.id) }).shadow(color:.black.opacity(0.18),radius:3,y:1).padding(12).frame(height:150).frame(maxWidth:.infinity)
      .background(Color.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:10,style:.continuous))
      .overlay(RoundedRectangle(cornerRadius:10,style:.continuous).strokeBorder(on ? Color.accentColor : Color.clear,lineWidth:3)).contentShape(Rectangle())
    }.buttonStyle(.plain)
     .overlay { CaptureDragSurface(click:{ s.clickCapture(shot.id,modifiers:$0) },export:{ s.makeDragExport(shot.id) }) }
     .accessibilityLabel("Open \(shot.name.isEmpty ? "Untitled" : shot.name) in the editor")
     .help("Click to open, Command-click to select, or Shift-click to select a range")
    Toggle("Select \(shot.name.isEmpty ? "Untitled" : shot.name)",isOn:Binding(
     get:{ s.captureSelection.contains(shot.id) },
     set:{ if $0 != s.captureSelection.contains(shot.id) { s.toggleCaptureSelection(shot.id) } }
    )).toggleStyle(.checkbox).labelsHidden()
     .help(on ? "Deselect capture" : "Select capture")
     .padding(4).background(.regularMaterial,in:RoundedRectangle(cornerRadius:5)).padding(8)
   }
   VStack(alignment:.leading,spacing:2) {
    HStack(spacing:4) {
     TextField("Name",text:s.nameBinding(shot.id)).textFieldStyle(.plain).font(.system(size:13,weight:.medium)).help("Click to rename")
     FavoriteButton(s:s,shot:shot)
    }
    if !s.search.isEmpty, let excerpt = s.historySearch.snippet(shot.id,query:s.search) {
     Text(verbatim:excerpt).font(.caption).lineLimit(2).help(excerpt)
    }
    (Text(verbatim:shot.activeApp.map { $0 + "  ·  " } ?? "") + Text(shot.date,style:.time) + Text(verbatim:"  ·  \(Int(shot.size.width)) × \(Int(shot.size.height))")).font(.system(size:11)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
   }.padding(.horizontal,4)
  }.contextMenu {
   Button(shot.favorite ? "Remove from Favorites" : "Add to Favorites") { s.toggleFavorite(shot.id) }
   Button("Delete",role:.destructive){ s.remove(shot.id) }
  }
 }

}

// Keep unchanged raster tiles across mouse events. Dirty tiles use the export drawing code at source resolution.
@MainActor final class CanvasRaster {
 struct Tile: Identifiable {
  let id: Int
  let rect: CGRect
  let image: NSImage
 }
 private var source: NSImage?
 private var marks: [Mark] = []
 private var live: Mark?
 private var size = NSSize.zero
 private var committed: [Tile] = []
 private var frame: [Tile] = []

 // A fresh crop already has everything the user should see. Use it as one
 // image, without allocating an export bitmap or copying Retina pixels.
 func display(_ studio: Studio, image: NSImage, live: Mark?) -> (tiles: [Tile], extent: CGSize) {
  guard !studio.marks.isEmpty || live != nil else {
   if source != nil {
    source = nil; marks = []; self.live = nil; committed = []; frame = []; size = .zero
   }
   return ([Tile(id:0,rect:CGRect(origin:.zero,size:image.size),image:image)],image.size)
  }
  let (canvas,tiles) = update(studio,image:image,marks:studio.canvasMarks,live:live?.withoutNote)
  let density = studio.resources(image).density
  return (tiles,CGSize(width:(canvas.width*density).rounded(),height:(canvas.height*density).rounded()))
 }

 func update(_ studio: Studio, image: NSImage, marks: [Mark], live: Mark?) -> (NSSize, [Tile]) {
  let changed = source !== image || self.marks != marks
  if !changed && self.live == live { return (size,frame) }
  let cache = studio.resources(image)
  let effective = live.map { draft in marks.replacingMark(with:draft) } ?? marks
  let base = studio.cachedLayout(image.size,marks:marks).canvas
  let canvas = live == nil ? base : studio.cachedLayout(image.size,marks:effective).canvas
  if changed {
   source = image; self.marks = marks; committed = []
  }
  let width = Int((canvas.width*cache.density).rounded()), height = Int((canvas.height*cache.density).rounded())
  var rects: [CGRect] = []
  for y in stride(from:0,to:height,by:768) {
   for x in stride(from:0,to:width,by:768) {
    rects.append(CGRect(x:x,y:y,width:min(768,width-x),height:min(768,height-y)))
   }
  }
  if committed.isEmpty && canvas == base {
   let bitmap = studio.paint(image,marks:marks,cache:cache)
   committed = rects.enumerated().map { crop(bitmap,id:$0.offset,rect:$0.element) }
  }
  if live == nil { frame = committed }
  else if let live {
   let original = marks.first { $0.id == live.id }
   let scale = CGAffineTransform(scaleX:CGFloat(width)/canvas.width,y:CGFloat(height)/canvas.height)
   let capture = CGRect(x:0,y:canvas.height-image.size.height,width:image.size.width,height:image.size.height)
   var dirty = [live, original].compactMap { $0 }.map { bounds($0,image:capture).applying(scale) }
   if (original?.note ?? "") != live.note {
    dirty.append(CGRect(x:capture.width,y:0,width:canvas.width-capture.width,height:canvas.height).applying(scale))
   }
   let oldSpots = marks.filter { $0.tool == "flashlight.on.fill" }
   let newSpots = effective.filter { $0.tool == "flashlight.on.fill" }
   let shadeChanged = oldSpots.last.map { Studio.shade($0.width) } != newSpots.last.map { Studio.shade($0.width) }
   let previous = frame
   let prior = self.live
   let canReuseSpotlight = !changed && canvas == size && live.tool == "flashlight.on.fill" &&
    prior?.tool == live.tool && prior?.width == live.width &&
    (prior?.id == live.id || (original == nil && !marks.contains { $0.id == prior?.id }))
   func spotlightArea(_ mark: Mark) -> CGRect {
    return CGRect(x:min(mark.start.x,mark.end.x)*capture.width,y:capture.minY+(1-max(mark.start.y,mark.end.y))*capture.height,
                 width:abs(mark.start.x-mark.end.x)*capture.width,height:abs(mark.start.y-mark.end.y)*capture.height)
     .applying(scale)
   }
   let reused: [Tile?] = rects.enumerated().map { id, rect in
    if live.tool != "number.circle", effective.contains(where:{ $0.tool == "plus.magnifyingglass" }) { return nil }
    if canReuseSpotlight, let prior, spotlightArea(prior).intersection(rect.insetBy(dx:-1,dy:-1)) == spotlightArea(live).intersection(rect.insetBy(dx:-1,dy:-1)) { return previous[id] }
    if canvas == base && !shadeChanged && !dirty.contains(where:{ $0.intersects(rect) }) { return committed[id] }
    return nil
   }
   let redraw = rects.indices.filter { reused[$0] == nil }
   if redraw.isEmpty { frame = reused.compactMap { $0 } }
   else {
    let bitmap = studio.paint(image,marks:effective,cache:cache,tiles:redraw.map { rects[$0] })
    frame = rects.enumerated().map { reused[$0.offset] ?? crop(bitmap,id:$0.offset,rect:$0.element) }
   }
  }
  size = canvas; self.live = live
  return (canvas,frame)
 }
 private func crop(_ bitmap: NSBitmapImageRep, id: Int, rect: CGRect) -> Tile {
  let crop = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:Int(rect.width),pixelsHigh:Int(rect.height),bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
  crop.size = NSSize(width:rect.width*bitmap.size.width/CGFloat(bitmap.pixelsWide),height:rect.height*bitmap.size.height/CGFloat(bitmap.pixelsHigh))
  let x = Int(rect.minX)*4, y = bitmap.pixelsHigh-Int(rect.maxY)
  for row in 0..<crop.pixelsHigh {
   memcpy(crop.bitmapData!+row*crop.bytesPerRow,bitmap.bitmapData!+(y+row)*bitmap.bytesPerRow+x,crop.pixelsWide*4)
  }
  let image = NSImage(size:crop.size); image.addRepresentation(crop)
  return Tile(id:id,rect:rect,image:image)
 }
 private func bounds(_ mark: Mark, image: CGRect) -> CGRect {
  let rect = MarkGeometry(mark:mark,image:image.size).bounds.insetBy(dx:-4,dy:-4)
  return CGRect(x:rect.minX,y:image.maxY-rect.maxY,width:rect.width,height:rect.height)
 }
}
private struct DeleteInlineMark: View {
 let s: Studio
 let title: String
 var body: some View {
  Button { s.deleteEditingNote() } label: {
   Image(systemName:"trash").font(.system(size:12,weight:.medium)).foregroundStyle(Color.red).frame(width:30,height:30)
    .background(fieldBackground,in:RoundedRectangle(cornerRadius:8,style:.continuous))
    .overlay(RoundedRectangle(cornerRadius:8,style:.continuous).strokeBorder(hairline,lineWidth:0.5)).contentShape(Rectangle())
  }.buttonStyle(.plain).help(title).accessibilityLabel(title)
 }
}

// A change of note focus only changes the overlays. Leave the image views alone.
private struct CanvasTiles: View, Equatable {
 let tiles: [CanvasRaster.Tile]
 let size: CGSize
 let pixelWidth: CGFloat
 let pixelHeight: CGFloat
 static func == (lhs: Self, rhs: Self) -> Bool {
  lhs.size == rhs.size && lhs.pixelWidth == rhs.pixelWidth && lhs.pixelHeight == rhs.pixelHeight &&
   lhs.tiles.count == rhs.tiles.count && zip(lhs.tiles,rhs.tiles).allSatisfy { $0.image === $1.image && $0.rect == $1.rect }
 }
 var body: some View {
  ZStack(alignment:.topLeading) {
   ForEach(tiles) { tile in
    let x = size.width/pixelWidth, y = size.height/pixelHeight
    Image(nsImage:tile.image).resizable().frame(width:tile.rect.width*x,height:tile.rect.height*y)
     .offset(x:tile.rect.minX*x,y:(pixelHeight-tile.rect.maxY)*y)
   }
  }.frame(width:size.width,height:size.height,alignment:.topLeading).compositingGroup()
 }
}

// The capture with its marks, and everything that draws, selects, moves and types on it. Used by the workspace stage and by quick markup.
struct MarkupCanvas: View {
 @ObservedObject var s: Studio
 private enum Interaction {
  case callout(Mark,CGPoint)
  case draw, edit(Mark, MarkGeometry.Handle?, editOnClick: Bool = false), background
 }
 @State private var interaction: Interaction?
 @State private var raster = CanvasRaster()
 @State private var guides = MarkAlignment.Guides()
 @State private var draft: Mark?
 @FocusState private var noteFocused: Bool

 private func handlePoints(_ geometry: MarkGeometry, scale: CGSize) -> [(MarkGeometry.Handle, CGPoint)] {
  geometry.handles.map { handle, point in
   let inset: CGFloat = 5
   let offset: CGSize
   switch handle {
   case let .corner(left,top): offset = CGSize(width:left ? -3 : 3,height:top ? -3 : 3)
   case .size: offset = CGSize(width:4,height:geometry.mark.tool == "textformat" ? -4 : 4)
   default: offset = .zero
   }
   return (handle,CGPoint(x:max(inset,min(geometry.image.width*scale.width-inset,point.x*scale.width+offset.width)),
                          y:max(inset,min(geometry.image.height*scale.height-inset,point.y*scale.height+offset.height))))
  }
 }

 private func selection(_ mark: Mark, image: CGSize, scale: CGSize) -> some View {
  let geometry = MarkGeometry(mark:mark,image:image)
  let rect = geometry.bounds.applying(CGAffineTransform(scaleX:scale.width,y:scale.height)).insetBy(dx:-3,dy:-3)
  return ZStack(alignment:.topLeading) {
   Path { $0.addRect(rect) }.stroke(.black.opacity(0.65),lineWidth:3)
   Path { $0.addRect(rect) }.stroke(Color.accentColor,lineWidth:1.5)
   if s.tool == "cursorarrow" {
    ForEach(handlePoints(geometry,scale:scale),id:\.0) { _, point in
     RoundedRectangle(cornerRadius:2).fill(.white).frame(width:9,height:9)
      .overlay(RoundedRectangle(cornerRadius:2).strokeBorder(Color.accentColor,lineWidth:1.5))
      .shadow(color:.black.opacity(0.6),radius:1).position(point)
    }
   }
  }.allowsHitTesting(false).accessibilityHidden(true)
 }

 private func begin(at viewPoint: CGPoint, image: CGSize, scale: CGSize) -> Interaction {
  if s.tool == ElementPicker.tool { return .background }
  let point = CGPoint(x:viewPoint.x/scale.width,y:viewPoint.y/scale.height)
  // Focus the row on mouse-down, without first selecting a resizable object.
  if s.tool == "cursorarrow" || s.tool == "number.circle",
     let badge = s.badge(at:point,tolerance:5/min(scale.width,scale.height)) {
   s.beginNote(badge)
   return .edit(badge,nil)
  }
  s.finishNote()
  if s.tool == "cursorarrow", let mark = s.activeMark {
   let geometry = MarkGeometry(mark:mark,image:image)
   let handles = handlePoints(geometry,scale:scale)
   let nearest = handles.min { hypot($0.1.x-viewPoint.x,$0.1.y-viewPoint.y) < hypot($1.1.x-viewPoint.x,$1.1.y-viewPoint.y) }
   if let (handle, center) = nearest, hypot(center.x-viewPoint.x,center.y-viewPoint.y) <= 7 { return .edit(mark,handle) }
  }
  guard CGRect(origin:.zero,size:image).contains(point) else {
   if s.tool == "cursorarrow" { s.selectedMark = nil }
   return .background
  }
  if s.tool == "cursorarrow" {
   let mark = s.marks.mark(at:point,in:image,tolerance:5/min(scale.width,scale.height))
   if mark?.tool != "number.circle", mark?.tool != "drop.halffull",
      s.marks.contains(where:{ $0.tool == "plus.magnifyingglass" }) {
    let boxes = Magnifier.layout(s.marks,in:CGRect(origin:.zero,size:image))
    let p = CGPoint(x:point.x,y:image.height-point.y)
    for lens in s.marks.reversed() {
     if let box = boxes[lens.id], box.contains(p) {
      s.selectedMark = lens.id
      return .callout(lens,CGPoint(x:box.midX,y:image.height-box.midY))
     }
    }
   }
   let alreadySelected = mark?.id == s.selectedMark
   s.selectedMark = mark?.id
   if let mark { return .edit(mark,nil,editOnClick:alreadySelected || mark.tool == "number.circle") }
   return .background
  }
  let anchor = unitPoint(viewPoint,image:image,scale:scale)
  let text = s.tool == "number.circle" ? String(s.marks.filter { $0.tool == "number.circle" }.count+1) : ""
  draft = Mark(tool:s.tool,start:anchor,end:anchor,text:text,points:s.tool == "pencil" ? [anchor] : [],tint:NSColor(s.color),width:s.lineWidth)
  return .draw
 }

 private func unitPoint(_ point: CGPoint, image: CGSize, scale: CGSize) -> CGPoint {
  CGPoint(x:min(1,max(0,point.x/(image.width*scale.width))),y:min(1,max(0,point.y/(image.height*scale.height))))
 }

 private func update(_ gesture: DragGesture.Value, interaction: Interaction, image: CGSize, scale: CGSize) {
  func align(_ mark: Mark, _ operation: MarkAlignment.Operation) {
   let bypass = s.isPrivate || NSEvent.modifierFlags.contains(.command) ||
    hypot(gesture.translation.width,gesture.translation.height) < 3
   let result = MarkAlignment.snap(mark,operation:operation,among:s.marks,image:image,scale:scale,bypass:bypass)
   if guides != result.guides { guides = result.guides }
   draft = result.mark
  }
  switch interaction {
  case let .callout(mark,center):
   var moved = mark
   moved.calloutCenter = CGPoint(x:(center.x+gesture.translation.width/scale.width)/image.width,
                                 y:(center.y+gesture.translation.height/scale.height)/image.height)
   draft = moved
  case let .edit(mark,handle,_):
   guard hypot(gesture.translation.width,gesture.translation.height) >= 3 else { draft = nil; return }
   let geometry = MarkGeometry(mark:mark,image:image)
   if let handle {
    let resized = geometry.resized(handle,by:CGSize(width:gesture.translation.width/scale.width,height:gesture.translation.height/scale.height))
    align(resized,.endpoint(handle))
   } else {
    let a = unitPoint(gesture.startLocation,image:image,scale:scale)
    let b = unitPoint(gesture.location,image:image,scale:scale)
    align(geometry.moved(by:CGSize(width:(b.x-a.x)*image.width,height:(b.y-a.y)*image.height)),.move)
   }
  case .draw:
   guard var mark = draft else { return }
   let point = unitPoint(gesture.location,image:image,scale:scale)
   mark.end = point
   if mark.tool == "number.circle" { mark.start = point }
   if mark.tool == "pencil", mark.points.last != point { mark.points.append(point) }
   if mark.editsInline { draft = mark }
   else { align(mark,.endpoint(.end)) }
  case .background: break
  }
 }

 private func end(_ gesture: DragGesture.Value, image: CGSize, scale: CGSize) {
  defer { draft = nil; interaction = nil; guides = MarkAlignment.Guides() }
  guard let interaction else { return }
  if s.editingNote == nil { NSApp.keyWindow?.makeFirstResponder(nil) }
  update(gesture,interaction:interaction,image:image,scale:scale)
  switch interaction {
  case let .callout(original,_):
   if let draft, s.activeMark == original, hypot(gesture.translation.width,gesture.translation.height) >= 3 {
    s.commit(s.marks.replacingMark(with:draft))
   }
  case let .edit(original,_,editOnClick):
   if hypot(gesture.translation.width,gesture.translation.height) >= 3 {
    if let draft, draft != original, s.activeMark == original { s.commit(s.marks.replacingMark(with:draft)) }
   } else if editOnClick { s.beginNote(original) }
  case .draw:
   guard let draft else { return }
   // A click with Spotlight would dim the whole capture without lighting an area.
   if draft.tool == "flashlight.on.fill", abs(draft.end.x-draft.start.x)*image.width*scale.width < 4 || abs(draft.end.y-draft.start.y)*image.height*scale.height < 4 { return }
   s.commit(s.marks + [draft]); s.selectedMark = draft.id
   s.beginNote(draft)
  case .background: break
  }
 }
 var body: some View {
  if let image=s.image {
    let live = draft ?? s.noteBeingEdited
    let frame = raster.display(s,image:image,live:live)
    GeometryReader { g in
    let iw = g.size.width, ih = g.size.height
    CanvasTiles(tiles:frame.tiles,size:g.size,pixelWidth:frame.extent.width,pixelHeight:frame.extent.height).equatable()
    .overlay(alignment:.topLeading) {
     if s.editingNote == nil, let mark = s.activeMark, draft == nil || draft?.id == mark.id {
      selection(draft ?? mark,image:image.size,scale:CGSize(width:iw/image.size.width,height:ih/image.size.height))
     }
    }
    .overlay(alignment:.topLeading) {
     if draft != nil, guides != MarkAlignment.Guides() {
      AlignmentGuides(guides:guides,image:image.size,scale:CGSize(width:iw/image.size.width,height:ih/image.size.height))
     }
    }
    .onContinuousHover { phase in
     guard s.tool != ElementPicker.tool else { return }
     if case .active(let point) = phase, iw > 0, ih > 0, interaction == nil {
      let id = s.badge(at:CGPoint(x:point.x*image.size.width/iw,y:point.y*image.size.height/ih),tolerance:5*image.size.width/iw)?.id
      if s.hoveredNumber != id { s.hoveredNumber = id }
     } else if s.hoveredNumber != nil { s.hoveredNumber = nil }
    }
    .overlay(alignment:.topLeading) {
     if draft == nil {
      NumberHighlight(hover:s.noteHover,editing:s.editingNote,marks:s.marks,
                      size:CGSize(width:iw,height:ih),scale:iw/image.size.width)
     }
    }
    .overlay(alignment:.topLeading) { if let mark = s.activeMark, mark.id == s.editingNote, mark.tool == "textformat" {
     let scale = iw/image.size.width
     // A text field with the system's focus ring look, and the way to remove the mark right beside it.
     HStack(spacing:6) {
      TextField("Text",text:$s.textDraft).textFieldStyle(.plain).font(.system(size:13)).focused($noteFocused)
       .onSubmit { s.finishNote() }.onExitCommand { s.finishNote(save:false) }
       .padding(.horizontal,9).frame(width:230,height:30).background(fieldBackground,in:RoundedRectangle(cornerRadius:8,style:.continuous))
       .overlay(RoundedRectangle(cornerRadius:8,style:.continuous).strokeBorder(Color.accentColor.opacity(0.7),lineWidth:2.5))
      DeleteInlineMark(s:s,title:"Delete this text")
     }.shadow(color:.black.opacity(0.2),radius:8,y:3)
      .offset(x:min(mark.start.x*iw,max(0,g.size.width-266)),y:mark.start.y*ih+30*scale+6)
    } }
    .contentShape(Rectangle())
    .gesture(DragGesture(minimumDistance:0).onChanged { gesture in
     let scale = CGSize(width:iw/image.size.width,height:ih/image.size.height)
     let action = interaction ?? begin(at:gesture.startLocation,image:image.size,scale:scale)
     interaction = action
     update(gesture,interaction:action,image:image.size,scale:scale)
    }.onEnded { gesture in
     end(gesture,image:image.size,scale:CGSize(width:iw/image.size.width,height:ih/image.size.height))
    })
    .overlay(alignment:.topLeading) {
     if s.tool == ElementPicker.tool {
      ElementOverlay(studio:s,picker:s.elements,hover:s.noteHover,size:CGSize(width:iw,height:ih))
     }
    }
   }.aspectRatio(image.size.width / max(1,image.size.height), contentMode: .fit).overlay(Rectangle().strokeBorder(Color.black.opacity(0.14),lineWidth:0.5)).shadow(color:.black.opacity(0.24),radius:14,y:5)
   .onChange(of:s.editingNote) { id in
    if let id, s.activeMark?.tool == "textformat" { DispatchQueue.main.async { if s.editingNote == id { noteFocused = true } } }
    else { noteFocused = false }
   }
   .onChange(of:ObjectIdentifier(image)) { _ in
    if s.tool == ElementPicker.tool, let pixels = s.resources(image).pixels { s.elements.start(pixels) }
   }
   .onChange(of:s.selected) { _ in interaction = nil; draft = nil; guides = MarkAlignment.Guides() }
   .onChange(of:s.tool) { _ in interaction = nil; draft = nil; guides = MarkAlignment.Guides() }
  }
 }
}
// One button of the floating tool bar: a symbol that lights up under the pointer and fills with the accent color while it is the current tool.
struct DockButton: View {
 var icon: String
 var title: String
 var on = false
 var action: () -> Void
 @State private var hovering = false
 @Environment(\.isEnabled) private var enabled
 var body: some View {
  Button(action:action) {
   Image(systemName:icon).font(.system(size:14,weight:.medium)).frame(width:32,height:30)
    .foregroundStyle(on ? Color.white : Color.primary)
    .background(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.primary.opacity(hovering && enabled ? 0.09 : 0)),in:RoundedRectangle(cornerRadius:7,style:.continuous))
    .opacity(enabled ? 1 : 0.3).contentShape(Rectangle())
  }.buttonStyle(.plain).onHover { hovering = $0 }.help(title).accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : [])
 }
}
struct DockDivider: View { var body: some View { Rectangle().fill(hairline).frame(width:1,height:18).padding(.horizontal,6) } }
private struct ToolFamilyButton: View {
 @ObservedObject var s: Studio
 let family: ToolFamily

 var body: some View {
  let members = family.members
  let isActive = members.contains(s.tool)
  let current = isActive ? s.tool : family.primary
  HStack(spacing:0) {
   if let tool = tools.first(where:{ $0.icon == current }) {
    DockButton(icon:toolSymbol(current),title:"\(tool.title) (\(tool.key.uppercased()))",on:isActive) {
     s.chooseTool(current)
    }
   }
   if !family.variants.isEmpty {
    Menu {
     ForEach(members,id:\.self) { icon in
      if let tool = tools.first(where:{ $0.icon == icon }) {
       Button { s.chooseTool(icon) } label: {
        Label("\(tool.title) (\(tool.key.uppercased()))",systemImage:toolSymbol(icon))
       }
      }
     }
    } label: {
     Image(systemName:"chevron.down").font(.system(size:9,weight:.semibold))
      .frame(width:16,height:30).contentShape(Rectangle())
    }
    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    .accessibilityLabel(family.title)
    .help(members.compactMap { icon in tools.first { $0.icon == icon }?.title }.joined(separator:", "))
   }
  }
 }
}

// Tools, then undo and redo, in one floating bar on the system material. Quick markup adds its own controls after them.
struct ToolDock<Trailing: View>: View {
 @ObservedObject var s: Studio
 @ViewBuilder var trailing: Trailing
 var body: some View {
  HStack(spacing:2) {
   ForEach(ToolFamily.dock) { family in ToolFamilyButton(s:s,family:family) }
   DockDivider()
   DockButton(icon:"arrow.uturn.backward",title:"Undo (⌘Z)") { s.undo() }.disabled(!s.canUndo)
   DockButton(icon:"arrow.uturn.forward",title:"Redo (⇧⌘Z)") { s.redo() }.disabled(!s.canRedo)
   trailing
  }.padding(5).background(.regularMaterial,in:RoundedRectangle(cornerRadius:13,style:.continuous))
   .overlay(RoundedRectangle(cornerRadius:13,style:.continuous).strokeBorder(hairline,lineWidth:0.5)).shadow(color:.black.opacity(0.18),radius:14,y:5)
 }
}
extension ToolDock where Trailing == EmptyView { init(s: Studio) { self.init(s:s) { EmptyView() } } }
// A borderless panel normally refuses keyboard focus; quick markup needs it for tool keys and typing.
final class MarkupPanel: NSPanel {
 override var canBecomeKey: Bool { true }
 override var canBecomeMain: Bool { true }
}
// Blurs whatever is on screen behind the panel, so the desktop reads as paused. Also the backing of the floating thumbnail.
struct BlurBackdrop: NSViewRepresentable {
 var radius: CGFloat = 0
 func makeNSView(context: Context) -> NSVisualEffectView {
  let view = NSVisualEffectView(); view.material = .hudWindow; view.blendingMode = .behindWindow; view.state = .active; view.appearance = NSAppearance(named:.darkAqua)
  // The blur is composited by the window server, so it is rounded on its own layer rather than by a SwiftUI clip.
  if radius > 0 { view.wantsLayer = true; view.layer?.cornerRadius = radius; view.layer?.cornerCurve = .continuous; view.layer?.masksToBounds = true }
  return view
 }
 func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
// Shown right after an area or window capture: the capture in front of a dimmed screen, with the tool bar and the ways out beneath it.
// Always dark, like the system's own screenshot controls, because it sits on a dimmed desktop.
struct QuickMarkupView: View {
 @ObservedObject var s: Studio
 @State private var styleOpen = false
 var body: some View {
  let natural = s.image?.size ?? .zero
  VStack(spacing:16) {
   header
   // Never larger than the capture itself, so a small selection stays crisp instead of being blown up.
   NotesStage(s:s) {
    if let area = s.markupArea {
     AreaMarkupCanvas(s:s,area:area,canvas:natural)
    } else {
     MarkupCanvas(s:s).frame(maxWidth:natural.width,maxHeight:natural.height)
    }
   }.frame(maxWidth:.infinity,maxHeight:.infinity)
   ToolDock(s:s) { trailing }
  }
  .padding(.horizontal,48).padding(.top,44).padding(.bottom,36)
  .frame(maxWidth:.infinity,maxHeight:.infinity)
  .feedbackEditor(s,quick:true)
  .linkSharing(s,quick:true)
  .background(ZStack { BlurBackdrop(); Color.black.opacity(0.38) }.ignoresSafeArea())
  .preferredColorScheme(.dark)
  .background(Group {
   Button(""){s.undo()}.keyboardShortcut("z").disabled(!s.canUndo)
   Button(""){s.redo()}.keyboardShortcut("z",modifiers:[.command,.shift]).disabled(!s.canRedo)
   Button(""){s.finishMarkup(copy:true)}.keyboardShortcut("c")
   Button(""){s.saveFromMarkup()}.keyboardShortcut("s").disabled(s.isPrivate)
  }.hidden())
 }
 var header: some View {
  HStack(spacing:8) {
   if s.isPrivate {
    Label("Private • No history",systemImage:"lock.fill").fontWeight(.semibold).fixedSize().layoutPriority(2)
    Divider().frame(height:13)
   }
   Image(systemName:s.markupArea == nil ? "pencil.tip" : "crop").foregroundStyle(.secondary)
   if let shot = s.shots.first(where:{$0.id == s.selected}) { Text(verbatim:"\(Int(shot.size.width)) × \(Int(shot.size.height))").monospacedDigit().foregroundStyle(.secondary) }
   if s.markupArea != nil { Text("Drag edges to resize") }
   Divider().frame(height:13).padding(.horizontal,3)
   if let t = tools.first(where:{$0.icon == s.tool}) {
    Text(s.isPrivate && s.tool == "drop.halffull" ? "Drag to cover sensitive details before review" : t.hint)
     .foregroundStyle(.secondary).lineLimit(1)
   }
  }
  .font(.system(size:12)).padding(.horizontal,14).frame(height:28).background(.regularMaterial,in:Capsule()).overlay(Capsule().strokeBorder(hairline,lineWidth:0.5))
 }
 @ViewBuilder var trailing: some View {
  let tool = s.activeMark?.tool ?? s.tool
  let styleTitle = s.activeMark == nil ? "Tool Style" : "Edit Selected Mark"
  DockDivider()
  Button { styleOpen.toggle() } label: {
   Group {
    if MarkStyleControls.usesColor(tool) {
     Circle().fill(s.styleColor).frame(width:16,height:16).overlay(Circle().strokeBorder(Color.primary.opacity(0.3),lineWidth:0.5))
    } else {
     Image(systemName:"slider.horizontal.3")
    }
   }.frame(width:32,height:30).contentShape(Rectangle())
  }.buttonStyle(.plain).help(styleTitle).accessibilityLabel(styleTitle)
   .disabled(s.activeMark == nil && ["cursorarrow","viewfinder","drop.halffull"].contains(tool))
   .popover(isPresented:$styleOpen,arrowEdge:.top) { stylePanel }
  DockDivider()
  if s.isPrivate {
   Button("Discard",role:.destructive) { s.finishMarkup() }
    .help("Discard this private capture (Escape)").controlSize(.large)
   Button("Review…") { s.finishMarkup(copy:true) }
    .buttonStyle(.borderedProminent).controlSize(.large).help("Review before copying (Return)")
  } else {
   Button { s.addMarkupToStack() } label: {
    Label("Stack",systemImage:"square.stack.3d.up")
   }.buttonStyle(.borderless).help("Add to Capture Stack (⇧Return)").padding(.horizontal,5)
   Menu {
    if let mark = s.activeMark, mark.supportsFeedback {
     Button(mark.feedback == nil ? "Suggest Change…" : "Edit Instruction…") { s.editFeedback(mark) }
    }
    Button("Preview Agent Feedback…") { s.previewFeedback() }
    Divider()
    if s.canShareLink {
     Button { s.reviewLink() } label: { Label("Upload to Link…",systemImage:"link") }
    }
    Button { s.saveFromMarkup() } label: { Label("Save…",systemImage:"square.and.arrow.down") }
    Button { s.editFromMarkup() } label: { Label("Open in Editor",systemImage:"macwindow") }
    Divider()
    Button {
     s.markupAutoCopy = false
     s.finishMarkup()
    } label: { Label("Keep in History Without Copying",systemImage:"clock") }
   } label: {
    Image(systemName:"ellipsis.circle").font(.system(size:16)).frame(width:32,height:30)
   }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    .accessibilityLabel("More Capture Actions").help("Save, open in editor or keep in history")
   Button("Copy") { s.finishMarkup(copy:true) }.buttonStyle(.borderedProminent).controlSize(.large)
    .help("Copy with annotations and close (Return)").padding(.leading,4).padding(.trailing,3)
  }
 }
 var stylePanel: some View {
  VStack(alignment:.leading,spacing:10) {
   MarkStyleControls(s:s,quick:true)
   if s.activeMark != nil {
    Divider()
    MarkActions(s:s) { styleOpen = false }
   }
  }.padding(14).frame(width:220).preferredColorScheme(.dark)
 }
}
// The floating thumbnail: a small dark panel on the HUD material, in the corner chosen in Settings.
struct CapturePreview: View {
 var image: NSImage
 @ObservedObject var studio: Studio
 var captureID: UUID
 private var copied: Bool { studio.autoCopiedShot == captureID }
 var drag: CaptureDragSurface
 @State private var copiedAgain = false
 var edit: () -> Void
 var copy: (@escaping (Bool) -> Void) -> Void
 var save: () -> Void
 var dismiss: () -> Void
 var body: some View {
  VStack(spacing:8) {
   HStack(spacing:6) {
    Image(systemName:copied || copiedAgain ? "checkmark.circle.fill" : "photo").foregroundStyle(copied || copiedAgain ? Color.green : Color.secondary)
    Text(copied || copiedAgain ? "Copied to Clipboard" : "Capture Ready").lineLimit(1)
    Spacer()
    Button(action:dismiss){ Image(systemName:"xmark.circle.fill").font(.system(size:14)).foregroundStyle(.secondary).frame(width:20,height:20).contentShape(Rectangle()) }.buttonStyle(.plain).help("Dismiss").accessibilityLabel("Dismiss thumbnail")
   }.font(.system(size:11,weight:.medium))
   Button(action:edit) { Image(nsImage:image).resizable().aspectRatio(contentMode:.fit).frame(maxWidth:.infinity).frame(height:125).background(Color.black.opacity(0.3)).clipShape(RoundedRectangle(cornerRadius:6,style:.continuous)).contentShape(Rectangle()) }.buttonStyle(.plain).overlay { drag }.help("Open capture to annotate and draw")
   HStack(spacing:6) { Button("Edit",action:edit);Button("Copy"){copy { copiedAgain = $0 }};Button("Save…",action:save);Spacer(minLength:0) }.controlSize(.small)
  }.padding(10).frame(maxWidth:.infinity,maxHeight:.infinity).background(BlurBackdrop(radius:14)).clipShape(RoundedRectangle(cornerRadius:14,style:.continuous))
   .overlay(RoundedRectangle(cornerRadius:14,style:.continuous).strokeBorder(Color.white.opacity(0.16),lineWidth:1)).preferredColorScheme(.dark)
 }
}
@MainActor private func renderSample(width: Int, height: Int) -> (NSImage, [Mark]) {
 let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:width,pixelsHigh:height,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
 bitmap.size = NSSize(width:width/2,height:height/2)
 NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:bitmap)
 NSColor.systemBlue.setFill(); NSRect(origin:.zero,size:bitmap.size).fill()
 NSColor.systemOrange.setFill()
 for x in stride(from:0,to:width/2,by:34) { NSRect(x:x,y:0,width:13,height:height/2).fill() }
 NSGraphicsContext.restoreGraphicsState()
 let image = NSImage(size:bitmap.size); image.addRepresentation(bitmap)
 let tools = ["flashlight.on.fill","aqi.medium","squareshape.split.3x3","aqi.medium","flashlight.on.fill","number.circle"]
 let marks = tools.enumerated().map { index, tool in
  let x = 0.06+Double(index)*0.10
  return Mark(tool:tool,start:CGPoint(x:x,y:0.11),end:tool == "number.circle" ? CGPoint(x:x,y:0.11) : CGPoint(x:x+0.29,y:0.61),text:"1",width:CGFloat(index+4),note:tool == "number.circle" ? "A numbered note" : "")
 }
 return (image,marks)
}

@MainActor private func renderBenchmark() {
 let studio = Studio()
 let (image, marks) = renderSample(width:5120,height:2880)
 let raster = CanvasRaster()
 let start = ProcessInfo.processInfo.systemUptime
 let firstFrame = raster.display(studio,image:image,live:nil)
 let direct = ProcessInfo.processInfo.systemUptime-start
 let before = ProcessInfo.processInfo.systemUptime
 autoreleasepool { _ = CanvasRaster().update(studio,image:image,marks:[],live:nil) }
 let tiled = ProcessInfo.processInfo.systemUptime-before
 print(String(format:"Unmarked preview preparation: %.3f ms direct, %.3f ms tiled (%d image)",direct*1000,tiled*1000,firstFrame.tiles.count))
 if CommandLine.arguments.contains("--preview-only") { return }
 _ = studio.render(image,marks:marks)
 _ = raster.update(studio,image:image,marks:marks,live:nil)
 let draft = Mark(tool:"rectangle",start:CGPoint(x:0.15,y:0.7),end:CGPoint(x:0.2,y:0.8))
 func measure(_ run: (Mark?) -> Void, drafts: (Int) -> Mark?) -> Double {
  let start = ProcessInfo.processInfo.systemUptime
  for i in 0..<12 { autoreleasepool { run(drafts(i)) } }
  return (ProcessInfo.processInfo.systemUptime-start)*1000/12
 }
 func timing(_ label: String, drafts: (Int) -> Mark?) {
  let full = measure({ live in _ = studio.render(image,marks:live.map { draft in marks.replacingMark(with:draft) } ?? marks) },drafts:drafts)
  let cached = measure({ _ = raster.update(studio,image:image,marks:marks,live:$0) },drafts:drafts)
  print(String(format:"%@: %.3f ms full, %.3f ms cached",label,full,cached))
 }
 timing("Unrelated update") { _ in nil }
 timing("New rectangle") { i in var m = draft; m.end.x += Double(i)*0.004; return m }
 timing("Move number") { i in var m = marks[5]; m.start.x += Double(i)*0.004; return m }
 timing("New spotlight") { i in var m = draft; m.tool = "flashlight.on.fill"; m.end.x += Double(i)*0.004; return m }
}

@MainActor func selfTest(_ s: Studio) {
 var failures = 0
 func check(_ condition: @autoclosure () -> Bool, line: Int = #line) {
  if !condition() { failures += 1; print("FAIL: internal check at line \(line)") }
 }
 failures += historySelfTest()
 check(Set(ToolFamily.dock.flatMap(\.members)) == Set(tools.map(\.icon)))
 check(historySearchSelfTest())
 check(galleryPreviewTest())
 check(galleryListingTest())
 check(MarkAlignment.selfTest())
 check(agentFeedbackTest())
 check(feedbackEditorTest())
 check(proposalSelfTest())
 check(ElementDetection.selfTest())
 check(Magnifier.selfTest())
 var lens = Mark(tool:"plus.magnifyingglass",start:CGPoint(x:0.1,y:0.1),end:CGPoint(x:0.2,y:0.2))
 lens.calloutZoom = 3; lens.calloutCenter = CGPoint(x:0.7,y:0.6)
 let positioned = Magnifier.layout([lens],in:CGRect(x:0,y:50,width:400,height:300))[lens.id]
 check(positioned == CGRect(x:220,y:125,width:120,height:90))
 check((try? JSONDecoder().decode(HistoryMark.self,from:JSONEncoder().encode(HistoryMark(lens))))?.mark?.calloutCenter == lens.calloutCenter)
 check(elementWorkflowTest(s))
 let image = NSImage(size: NSSize(width:100,height:100))
 s.add(image,name:"First"); let first = s.selected!
 s.commit([Mark(tool:"rectangle",start:.zero,end:CGPoint(x:1,y:1))])
 s.undo(); check(s.marks.isEmpty && s.redoMarks.count == 1)
 s.add(image,name:"Second"); check(s.redoMarks.isEmpty)
 let secondID = s.selected!
 s.section = "History"
 s.clickCapture(first,modifiers:.command)
 s.clickCapture(secondID,modifiers:.shift)
 check(s.captureSelection == [first,secondID] && s.selected == secondID && s.canSaveCurrentView)
 s.search = "second"
 check(s.captureSelection == [secondID])
 s.search = ""
 s.selectAllCaptures()
 check(s.captureSelection == [first,secondID])
 s.clickCapture(first,modifiers:[])
 check(s.section == "Workspace" && s.captureSelection.isEmpty && s.redoMarks.count == 1)
 s.redo(); check(s.marks.count == 1)
 s.select(s.shots[0].id); check(s.marks.isEmpty)
 s.select(first); check(s.marks.count == 1)
 s.remove(first); check(s.shots.count == 1 && s.image != nil)
 s.remove(s.selected!); check(s.image == nil && s.marks.isEmpty && s.redoMarks.isEmpty)
 check(Set(s.shortcuts.values.map { "\($0.code)-\($0.modifiers)" }).count == s.shortcuts.count && Set(CaptureShortcut.required).isSubset(of: s.shortcuts.keys))
 s.add(image,name:"Editing checks")
 let rect = Mark(tool:"rectangle",start:CGPoint(x:0.1,y:0.1),end:CGPoint(x:0.7,y:0.7),tint:.systemRed,width:8)
 s.commit([rect]); s.selectedMark = rect.id; s.lineWidth = 12; check(s.marks[0].width == 12)
 s.undo(); check(s.marks[0].width == 8); s.redo(); check(s.marks[0].width == 12)
 s.selectedMark = rect.id; s.deleteMark(); check(s.marks.isEmpty); s.undo(); check(s.marks.count == 1)
 let editSize = CGSize(width:800,height:400)
 let editBox = Mark(tool:"rectangle",start:CGPoint(x:0.25,y:0.25),end:CGPoint(x:0.75,y:0.75),width:8)
 let editText = Mark(tool:"textformat",start:CGPoint(x:0.5,y:0.5),end:CGPoint(x:0.5,y:0.5),text:"")
 s.commit([editBox]); s.selectedMark = editBox.id
 s.chooseTool("textformat"); check(s.selectedMark == nil)
 s.commit(s.marks + [editText]); s.beginNote(editText); s.textDraft = "Keep this text"
 s.chooseTool("cursorarrow")
 check(s.editingNote == nil && s.marks[1].text == "Keep this text")
 check(s.marks.mark(at:CGPoint(x:410,y:220),in:editSize,tolerance:4)?.id == editText.id)
 let hit = s.marks.mark(at:CGPoint(x:200,y:200),in:editSize,tolerance:4)
 check(hit?.id == editBox.id)
 s.selectedMark = hit?.id
 let resized = MarkGeometry(mark:editBox,image:editSize).resized(.corner(left:false,top:false),by:CGSize(width:100,height:50))
 check(resized.start == editBox.start && resized.end == CGPoint(x:0.875,y:0.875))
 check(s.styleWidth == 8)
 s.commit(s.marks.replacingMark(with:resized))
 let moved = MarkGeometry(mark:resized,image:editSize).moved(by:CGSize(width:-100,height:0))
 check(moved.start == CGPoint(x:0.125,y:0.25) && moved.id == editBox.id)
 s.commit(s.marks.replacingMark(with:moved))
 check(s.marks.map(\.id) == [editBox.id,editText.id])
 s.deleteMark(); check(s.marks.map(\.id) == [editText.id])
 s.undo(); check(s.marks[0] == moved)
 s.undo(); check(s.marks[0] == resized)
 s.undo(); check(s.marks[0] == editBox)
 s.redo(); check(s.marks[0] == resized)
 let largerText = MarkGeometry(mark:s.marks[1],image:editSize).resized(.size,by:CGSize(width:80,height:0))
 check(largerText.width > editText.width && largerText.text == "Keep this text")
 let arrow = Mark(tool:"arrow.up.right",start:editBox.start,end:editBox.end)
 let arrowGeometry = MarkGeometry(mark:arrow,image:editSize)
 check(arrowGeometry.contains(CGPoint(x:400,y:200),tolerance:4) && !arrowGeometry.contains(CGPoint(x:220,y:280),tolerance:4))
 let shorter = arrowGeometry.resized(.end,by:CGSize(width:-100,height:-50))
 check(shorter.start == arrow.start && shorter.end == CGPoint(x:0.625,y:0.625))
 let points = [editBox.start,CGPoint(x:0.75,y:0.5),CGPoint(x:0.5,y:0.75)]
 let pencil = Mark(tool:"pencil",start:points[0],end:points[2],points:points)
 let biggerPencil = MarkGeometry(mark:pencil,image:editSize).resized(.corner(left:false,top:false),by:CGSize(width:100,height:50))
 check(biggerPencil.points == [points[0],CGPoint(x:0.875,y:0.5625),CGPoint(x:0.5625,y:0.875)])
 let badge = Mark(tool:"number.circle",start:editBox.start,end:editBox.start)
 let biggerBadge = MarkGeometry(mark:badge,image:editSize).resized(.size,by:CGSize(width:8,height:8))
 check(biggerBadge.start == badge.start && biggerBadge.badgeDiameter == 48)
 let legacyBadge = try? JSONDecoder().decode(HistoryMark.self,from:JSONEncoder().encode(HistoryMark(badge)))
 let savedBadge = try? JSONDecoder().decode(HistoryMark.self,from:JSONEncoder().encode(HistoryMark(biggerBadge)))
 check(legacyBadge?.mark?.badgeDiameter == 32 && savedBadge?.mark?.badgeDiameter == 48)
 let base = NSImage(size:NSSize(width:100,height:100)); base.lockFocus();NSColor.white.setFill();NSRect(x:0,y:0,width:100,height:100).fill();base.unlockFocus()
 let redacted = s.render(base,marks:[Mark(tool:"drop.halffull",start:CGPoint(x:0.2,y:0.2),end:CGPoint(x:0.8,y:0.8))])
 let bitmap = NSBitmapImageRep(data:redacted.tiffRepresentation!)!
 let center = bitmap.colorAt(x:bitmap.pixelsWide/2,y:bitmap.pixelsHigh/2)!.usingColorSpace(.deviceRGB)!
 check(center.redComponent < 0.01 && center.greenComponent < 0.01 && center.blueComponent < 0.01)
 // Pixelate and Blur change the pixels inside their area and leave the rest alone.
 let stripes = NSImage(size:NSSize(width:100,height:100)); stripes.lockFocus(); NSColor.white.setFill(); NSRect(x:0,y:0,width:100,height:100).fill(); NSColor.black.setFill(); for x in stride(from:0,to:100,by:4) { NSRect(x:x,y:0,width:2,height:100).fill() }; stripes.unlockFocus()
 for tool in ["aqi.medium","squareshape.split.3x3"] {
  let out = NSBitmapImageRep(data:s.render(stripes,marks:[Mark(tool:tool,start:CGPoint(x:0.2,y:0.2),end:CGPoint(x:0.8,y:0.8),width:4)]).tiffRepresentation!)!
  let inside = (40..<48).map { out.colorAt(x:$0*out.pixelsWide/100,y:out.pixelsHigh/2)!.usingColorSpace(.deviceRGB)!.redComponent }
  let outside = (2..<10).map { out.colorAt(x:$0*out.pixelsWide/100,y:out.pixelsHigh/10)!.usingColorSpace(.deviceRGB)!.redComponent }
  check(inside.max()! - inside.min()! < 0.5 && outside.max()! - outside.min()! > 0.9)
 }
 // Spotlight keeps its areas bright and dims the rest. Overlapping areas stay bright where they meet, a blur outside is dimmed with the capture,
 // and a mark outside stays at full strength.
 func brightness(_ im: NSImage, _ x: Int, _ y: Int) -> CGFloat { let rep = NSBitmapImageRep(data:im.tiffRepresentation!)!; return rep.colorAt(x:x*rep.pixelsWide/100,y:y*rep.pixelsHigh/100)!.usingColorSpace(.deviceRGB)!.redComponent }
 let lit = s.render(base,marks:[Mark(tool:"flashlight.on.fill",start:CGPoint(x:0.2,y:0.2),end:CGPoint(x:0.6,y:0.6)),Mark(tool:"flashlight.on.fill",start:CGPoint(x:0.4,y:0.4),end:CGPoint(x:0.8,y:0.8)),Mark(tool:"aqi.medium",start:CGPoint(x:0.85,y:0),end:CGPoint(x:1,y:0.15)),Mark(tool:"rectangle.fill",start:CGPoint(x:0,y:0.85),end:CGPoint(x:0.15,y:1),tint:.white)])
 let dimmed = brightness(lit,70,30)
 check(brightness(lit,30,30) > 0.99 && brightness(lit,50,50) > 0.99 && brightness(lit,70,70) > 0.99 && dimmed < 0.7 && abs(brightness(lit,92,8)-dimmed) < 0.02 && brightness(lit,8,92) > 0.99)
 check(abs(Studio.shade(2)-0.3) < 0.001 && abs(Studio.shade(4)-0.5) < 0.03 && abs(Studio.shade(18)-0.85) < 0.001)
 check(CapturePreferences().destination == "Thumbnail" && CapturePreferences().copyAutomatically)
 check(CaptureWorkflow().modes["Area"]?.destination == "Markup" && CaptureWorkflow().modes["Window"]?.destination == "Markup" && CaptureWorkflow().modes["Fullscreen"]?.destination == "Thumbnail")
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
 // Text still being typed when you copy is committed first, so it is part of the image.
 s.editingNote = second.id; s.numberDraft.text = "Typed, not submitted"; _ = s.flattened()
 check(s.editingNote == nil && s.marks.first(where:{$0.id == second.id})?.note == "Typed, not submitted")
 let typedText = Mark(tool:"textformat",start:CGPoint(x:0.1,y:0.1),end:CGPoint(x:0.1,y:0.1),text:"")
 s.commit(s.marks + [typedText]); s.editingNote = typedText.id; s.textDraft = "Hello"; _ = s.flattened()
 check(s.marks.first(where:{$0.id == typedText.id})?.text == "Hello")
 let plain = s.render(base,marks:[counter])
 counter.note = "Note"
 let noted = s.render(base,marks:[counter])
 // A numbered note widens the export with a notes column; the image itself keeps its size and place.
 check(plain.size == base.size && noted.size.width >= base.size.width+220 && noted.size.height == base.size.height)
 let column = NSBitmapImageRep(data:noted.tiffRepresentation!)!
 let far = column.colorAt(x:column.pixelsWide-3,y:column.pixelsHigh-3)!.usingColorSpace(.deviceRGB)!
 check(far.redComponent > 0.99 && far.greenComponent > 0.99 && far.blueComponent > 0.99)
 // Compare each tile at its exact pixel position, including tiles reused from the committed frame.
 let (sample, mixed) = renderSample(width:1600,height:1000)
 do {
  let editor = Studio(), preview = CanvasRaster()
  let suite = "Snapline.ToolTest." + UUID().uuidString
  let preferences = UserDefaults(suiteName:suite)!
  defer { preferences.removePersistentDomain(forName:suite) }
  check(editor.tool == "number.circle" && Studio.initialTool("unknown") == "number.circle")
  editor.setDefaultTool("rectangle",preferences:preferences)
  check(Studio.initialTool(preferences.string(forKey:"defaultMarkupTool")) == "rectangle")
  editor.chooseTool("pencil")
  editor.add(sample,name:"Typing")
  check(editor.tool == "rectangle")
  editor.setDefaultTool("number.circle",preferences:preferences)
  check(editor.tool == "rectangle")
  editor.add(sample,name:"Next capture")
  check(editor.tool == "number.circle")
  let privateEditor = Studio(isPrivate:true)
  privateEditor.add(sample,name:"Private")
  check(privateEditor.tool == "drop.halffull")
  let plain = preview.display(editor,image:sample,live:nil)
  check(plain.tiles.count == 1 && plain.tiles.first?.image === sample && plain.extent == sample.size)
  let drawing = preview.display(editor,image:sample,live:counter)
  check(!drawing.tiles.isEmpty && drawing.tiles.allSatisfy { $0.image !== sample })
  check(preview.display(editor,image:sample,live:nil).tiles.first?.image === sample)
  editor.commit([counter]); editor.beginNote(counter)
  let original = preview.update(editor,image:sample,marks:editor.marks,live:nil)
  var updates = 0
  let observer = editor.objectWillChange.sink { updates += 1 }
  let message = "A longer numbered note that wraps to another line without moving the editor."
  for character in message {
   editor.numberDraft.text.append(character)
   let frame = preview.update(editor,image:sample,marks:editor.marks,live:editor.noteBeingEdited)
   check(frame.0 == original.0 && frame.1.count == original.1.count &&
         zip(frame.1,original.1).allSatisfy { $0.image === $1.image })
  }
  observer.cancel()
  check(updates == 0 && editor.marks == [counter])
  editor.finishNote()
  check(editor.marks.first?.note == counter.note + message)
  editor.undo(); check(editor.marks == [counter])
  editor.beginNote(counter); editor.numberDraft.text = "Cancelled"; editor.finishNote(save:false)
  check(editor.marks == [counter])
  editor.commit([counter,second])
  let initial = preview.update(editor,image:sample,marks:editor.canvasMarks,live:nil)
  editor.beginNote(counter)
  editor.numberDraft.text = "First line\nSecond line"
  editor.stepNumber(1)
  check(editor.editingNote == second.id && editor.numberDraft.text == second.note)
  check(editor.marks.first?.note == "First line\nSecond line")
  editor.stepNumber(-1)
  check(editor.editingNote == counter.id && editor.numberDraft.text == "First line\nSecond line")
  let switched = preview.update(editor,image:sample,marks:editor.canvasMarks,live:nil)
  check(switched.0 == sample.size && switched.1.count == initial.1.count &&
        zip(initial.1,switched.1).allSatisfy { $0.image === $1.image })
  check(numberColumnTest(editor))
 }
 let raster = CanvasRaster()
 func matchesFull(_ live: Mark?, marks: [Mark] = mixed) -> Bool {
  let effective = live.map { draft in marks.replacingMark(with:draft) } ?? marks
  let (size, tiles) = raster.update(s,image:sample,marks:marks,live:live)
  let full = s.render(sample,marks:effective)
  guard size == full.size, let reference = full.representations.first as? NSBitmapImageRep else { return false }
  for tile in tiles {
   guard let bitmap = tile.image.representations.first as? NSBitmapImageRep else { return false }
   let top = reference.pixelsHigh-Int(tile.rect.maxY)
   for y in 0..<bitmap.pixelsHigh {
    let source = reference.bitmapData! + (top+y)*reference.bytesPerRow + Int(tile.rect.minX)*4
    let row = bitmap.bitmapData! + y*bitmap.bytesPerRow
    if memcmp(source,row,bitmap.pixelsWide*4) != 0 {
     let i = (0..<bitmap.pixelsWide*4).first { source[$0] != row[$0] }!
     print("Pixel mismatch",tile.rect,y,i/4,Array(UnsafeBufferPointer(start:source+i/4*4,count:4)),Array(UnsafeBufferPointer(start:row+i/4*4,count:4)))
     return false
    }
   }
  }
  return true
 }
 check(matchesFull(nil))
 check(matchesFull(Mark(tool:"rectangle",start:CGPoint(x:0.08,y:0.1),end:CGPoint(x:0.28,y:0.35))))
 let under = Mark(tool:"rectangle.fill",start:CGPoint(x:0.1,y:0.1),end:CGPoint(x:0.6,y:0.6),tint:.red)
 let over = Mark(tool:"textformat",start:CGPoint(x:0.3,y:0.4),end:CGPoint(x:0.3,y:0.4),text:"Keep me visible",tint:.blue)
 let expanding = MarkGeometry(mark:under,image:sample.size).resized(.corner(left:false,top:false),by:CGSize(width:250,height:60))
 check(matchesFull(expanding,marks:[under,over]))
 let committedPNG = Studio.pngData(s.render(sample,marks:[expanding,over]))
 check(committedPNG != Studio.pngData(s.render(sample,marks:[over,expanding])))
 var spotlight = mixed[0]; spotlight.start.x += 0.08; spotlight.width = 15
 check(matchesFull(spotlight))
 spotlight.end.y += 0.06; check(matchesFull(spotlight))
 var movedBlur = mixed[1]; movedBlur.start.x += 0.1; movedBlur.end.x += 0.1
 check(matchesFull(movedBlur))
 var movedNote = mixed[5]; movedNote.start.x -= 0.2; movedNote.end = movedNote.start
 check(matchesFull(movedNote))
 movedNote.note = String(repeating:"A longer note ",count:80)
 check(matchesFull(movedNote))
 var restyled = mixed; restyled[5].tint = .systemYellow
 check(matchesFull(nil,marks:restyled)); check(matchesFull(nil))
 // Previews: a capture in memory gets a 512-pixel copy, a stored one its thumbnail file, never the full-size original.
 // Handing a stored capture's original to the image cache keeps the object the render caches are keyed on.
 let previewRoot = FileManager.default.temporaryDirectory.appendingPathComponent("Snapline-Preview-\(UUID())")
 let previewStore = HistoryStore(root:previewRoot)
 let memoryShot = Shot(image:sample,name:"In memory")
 check(s.thumbnail(memoryShot).cgImage(forProposedRect:nil,context:nil,hints:nil)?.width == 512)
 if (try? previewStore.write(HistoryRecord(memoryShot),original:sample)) != nil, let stored = previewStore.load(.forever).first {
  let preview = s.thumbnail(stored)
  check(stored.original == nil && preview === stored.thumbnail && (preview.representations.first?.pixelsWide ?? 0) == 512)
  Shot.adopt(sample,directory:stored.directory!)
  check(stored.image === sample && s.resources(sample) === s.resources(stored.image!))
 } else { check(false) }
 Shot.clearImageCaches(); try? previewStore.clear()
 // Copy writes PNG without touching the real clipboard.
 let board = NSPasteboard.withUniqueName()
 // macOS also lists TIFF, converted only if an app asks for it; the data we write, and the first type apps see, is PNG.
 var copied: Bool?, superseded: Bool?
 s.copy(to:board) { superseded = $0 }
 s.copy(to:board) { copied = $0 }
 let deadline = Date().addingTimeInterval(5)
 while copied == nil && Date() < deadline { RunLoop.current.run(until:Date().addingTimeInterval(0.01)) }
 check(superseded == false && copied == true && board.types?.first == .png && board.data(forType:.png)?.prefix(4) == Data([0x89,0x50,0x4E,0x47]))
 var conflicted: Bool?
 s.copy(to:board) { conflicted = $0 }
 board.clearContents()
 board.setString("Newer copy",forType:.string)
 let limit = Date().addingTimeInterval(5)
 while conflicted == nil && Date() < limit { RunLoop.current.run(until:Date().addingTimeInterval(0.01)) }
 check(conflicted == false && board.string(forType:.string) == "Newer copy")
 let isolated = Studio(isPrivate:true)
 isolated.add(base,name:"Private")
 isolated.commit([Mark(tool:"drop.halffull",start:.zero,end:CGPoint(x:1,y:1))])
 check(isolated.historyStore == nil && isolated.historyPending.isEmpty && isolated.stack.ids.isEmpty)
 check(isolated.makeDragExport(isolated.shots[0].id) == nil)
 var denied: Bool?
 isolated.copy(to:board) { denied = $0 }
 check(denied == false && board.string(forType:.string) == "Newer copy")
 let preview = isolated.stackThumbnail(isolated.shots[0])
 check(brightness(preview,50,50) < 0.02)
 board.releaseGlobally()
 check(linkSharingTest(image:base))
 let searchable = Studio()
 searchable.add(base,name:"Sample")
 var searchableNote = counter; searchableNote.note = "Reposition the title"
 searchable.commit([searchableNote]); searchable.search = "REPOSITION"
 check(searchable.visibleCaptures.count == 1)
 searchable.selectedMark = searchableNote.id
 searchable.duplicateMark()
 check(searchable.marks.count == 2 && searchable.marks.last?.text == "2" && searchable.marks.last?.id != searchableNote.id)
 searchable.undo(); searchable.selectedMark = searchableNote.id
 searchable.nudge(124,step:1)
 check(abs(searchable.marks[0].start.x-searchableNote.start.x-0.01) < 0.0001)
 searchable.undo(); check(searchable.marks == [searchableNote])
 searchable.selectedMark = searchableNote.id; searchable.deleteMark()
 check(searchable.visibleCaptures.isEmpty)
 // Menu bar hiding: a divider is only pushed wide while the arrow stays to its right, so the arrow can never be hidden with the rest.
 let inOrder = MenuBarLayout(arrow:900,divider:870,alwaysHidden:700), arrowLeft = MenuBarLayout(arrow:850,divider:870,alwaysHidden:700), mixedUp = MenuBarLayout(arrow:900,divider:870,alwaysHidden:880)
 check(inOrder.lengths(for:.hidden,normal:12) == (.hidden,MenuBarLayout.pushed,12) && inOrder.lengths(for:.shown,normal:12) == (.shown,12,MenuBarLayout.pushed) && inOrder.lengths(for:.all,normal:12) == (.all,12,12))
 check(arrowLeft.lengths(for:.hidden,normal:12) == (.shown,12,12) && mixedUp.lengths(for:.hidden,normal:12).reveal == .hidden && mixedUp.lengths(for:.shown,normal:12) == (.shown,12,12))
 check(MenuBarLayout().lengths(for:.hidden,normal:12) == (.shown,12,12) && MenuBarLayout(arrow:900,divider:870).lengths(for:.shown,normal:12) == (.shown,12,12))
 // Preferences saved before a setting existed still load, with the new setting at its default.
 let olderPreferences = try? JSONDecoder().decode(MenuBarPreferences.self,from:Data(#"{"enabled":false,"delay":30}"#.utf8))
 check(olderPreferences?.enabled == false && olderPreferences?.delay == 30 && olderPreferences?.dividers == true && olderPreferences?.alwaysHidden == false && olderPreferences?.hover == false && olderPreferences?.show == .automatic)
 let newerPreferences = try? JSONDecoder().decode(MenuBarPreferences.self,from:Data(#"{"show":"somewhere new","hover":true}"#.utf8)), chosenPreferences = try? JSONDecoder().decode(MenuBarPreferences.self,from:Data(#"{"show":"shelf"}"#.utf8))
 check(newerPreferences?.show == .automatic && newerPreferences?.hover == true && chosenPreferences?.show == .shelf)
 // Icon spacing: the three choices map to the system values and back; anything else on the Mac counts as custom.
 check(MenuBarSpacing.matching(spacing:nil,padding:nil) == .standard && MenuBarSpacing.matching(spacing:10,padding:6) == .small && MenuBarSpacing.matching(spacing:6,padding:4) == .tiny && MenuBarSpacing.matching(spacing:12,padding:8) == nil)
 check(CaptureShortcut.defaults["MenuBar"] == nil && CaptureShortcut.defaults["FindItem"] == nil && CaptureShortcut.actions.count == 6 && CaptureShortcut.title("Fullscreen") == "Capture Screen")
 // The finder: which side of the dividers an item is on, and what it is called.
 let spot = CGRect(x:-3700,y:0,width:40,height:24)
 check(MenuBarScanner.place(spot,divider:-3460,alwaysHidden:nil) == .hidden && MenuBarScanner.place(spot,divider:-3460,alwaysHidden:-3600) == .alwaysHidden && MenuBarScanner.place(CGRect(x:1700,y:0,width:30,height:24),divider:1500,alwaysHidden:1300) == .visible && MenuBarScanner.place(spot,divider:nil,alwaysHidden:nil) == .visible)
 check(MenuBarScanner.label(app:"Control Center",system:true,description:"Battery",title:"") == ("Battery","macOS") && MenuBarScanner.label(app:"Google Drive",system:false,description:"Google Drive",title:"") == ("Google Drive","") && MenuBarScanner.label(app:"Cotypist",system:false,description:"",title:"59") == ("Cotypist","59"))
 // The room in the menu bar. One display, 1512 wide: a pushed divider, the arrow, six icons. macOS has left the arrow and two icons out (behind the notch).
 func barWindow(_ x: CGFloat, _ width: CGFloat, _ on: Bool, y: CGFloat = 0) -> MenuBarRoom.Window { MenuBarRoom.Window(bounds:CGRect(x:x,y:y,width:width,height:37),onScreen:on) }
 let display = CGRect(x:0,y:0,width:1512,height:982), external = CGRect(x:1512,y:-100,width:1920,height:1080)
 let tucked = [barWindow(-4300,40,false),barWindow(-4260,5010,false)], cut = [barWindow(750,34,false),barWindow(784,40,false),barWindow(824,38,false)], fine = [barWindow(862,40,true),barWindow(902,36,true),barWindow(938,574,true)]
 let elsewhere = [barWindow(3000,40,true,y:-100),barWindow(3040,392,true,y:-100),barWindow(-2000,40,false,y:-100)]
 check(MenuBarRoom.crowded(tucked+cut+fine+elsewhere,screens:[display,external]) == cut && MenuBarRoom.crowded(tucked+fine+elsewhere,screens:[display,external]).isEmpty)
 // A menu bar that is hidden as a whole (a full-screen app) has nothing left out, and neither has a row whose missing window is not at the left end.
 check(MenuBarRoom.crowded((cut+fine).map { barWindow($0.bounds.minX,$0.bounds.width,false) },screens:[display]).isEmpty && MenuBarRoom.crowded([barWindow(862,40,true),barWindow(902,36,false),barWindow(938,574,true)],screens:[display]).isEmpty)
 // An item is matched to its window by the middle of the frame Accessibility gives, on the right display's row, and never to a pushed divider.
 check(MenuBarRoom.window(at:CGRect(x:788,y:6,width:44,height:24),in:tucked+cut+fine) == cut[1] && MenuBarRoom.window(at:CGRect(x:3004,y:-94,width:30,height:24),in:tucked+cut+fine+elsewhere) == elsewhere[0] && MenuBarRoom.window(at:CGRect(x:-1000,y:6,width:20,height:24),in:tucked+cut+fine) == nil)
 check(MenuBarRoom.fits([40,36,38],chrome:60,room:174) && !MenuBarRoom.fits([40,36,38],chrome:60,room:173) && MenuBarRoom.fits([],chrome:60,room:60))
 // The bar holds the hidden items and whatever macOS left out, in menu bar order, with the always-hidden ones only on request.
 func barItem(_ id: String, _ x: CGFloat, _ place: MenuBarItem.Place, crowded: Bool = false) -> MenuBarItem { MenuBarItem(id:id,pid:0,name:id,detail:"",frame:CGRect(x:x,y:0,width:30,height:24),place:place,width:38,crowded:crowded,element:AXUIElementCreateSystemWide()) }
 let barItems = [barItem("clock",1400,.visible),barItem("cut",790,.visible,crowded:true),barItem("b",-4100,.hidden),barItem("a",-4200,.hidden),barItem("deep",-9300,.alwaysHidden)]
 check(MenuBarShelf.contents(barItems,all:false).map(\.id) == ["a","b","cut"] && MenuBarShelf.contents(barItems,all:true).map(\.id) == ["deep","a","b","cut"])
 check(MenuBarShelf.size(for:MenuBarShelf.contents(barItems,all:true),limit:2000).width == 4*MenuBarShelf.cell.width+2*MenuBarShelf.gap+2*MenuBarShelf.inset && MenuBarShelf.size(for:MenuBarShelf.contents(barItems,all:true),limit:100).width == 100 && MenuBarShelf.size(for:[],limit:2000).width == 150)
 check(MenuBarSettings.leftOut(0,arrow:false) == nil && MenuBarSettings.leftOut(1,arrow:false)?.hasPrefix("Right now 1 icon does not fit") == true && MenuBarSettings.leftOut(3,arrow:true)?.contains("3 icons do not fit") == true)
 // Area selection: an edge snaps only where it can be seen, as far as it can be seen, and a selection crops the right pixels of a Retina picture.
 let backWindow = CGRect(x:100,y:100,width:400,height:300), frontWindow = CGRect(x:300,y:50,width:400,height:200), stack = [frontWindow,backWindow]
 check(AreaSelection.snap(CGPoint(x:104,y:200),to:stack) == AreaSelection.Snap(point:CGPoint(x:100,y:200),vertical:100...400))
 check(AreaSelection.snap(CGPoint(x:497,y:150),to:stack).vertical == nil && AreaSelection.snap(CGPoint(x:200,y:103),to:stack).horizontal == 100...300)
 check(AreaSelection.snap(CGPoint(x:400,y:396),to:stack) == AreaSelection.Snap(point:CGPoint(x:400,y:400),horizontal:100...500) && AreaSelection.snap(CGPoint(x:200,y:200),to:stack) == AreaSelection.Snap(point:CGPoint(x:200,y:200)))
 // Resize against the opposite edge, preserving the grab offset. Then resize the new box again.
 do {
  let display = CGRect(x:0,y:0,width:800,height:600)
  let right = AreaAdjustment(backWindow,at:CGPoint(x:504,y:200))!
  let resized = right.updated(at:CGPoint(x:554,y:260),in:display,edges:[]).0
  check(resized == CGRect(x:100,y:100,width:450,height:300))
  let corner = AreaAdjustment(resized,at:CGPoint(x:100,y:400))!
  check(corner.updated(at:CGPoint(x:-20,y:650),in:display,edges:[]).0 == CGRect(x:0,y:100,width:550,height:500))
  check(corner.updated(at:CGPoint(x:700,y:30),in:display,edges:[]).0 == CGRect(x:548,y:100,width:2,height:2))
  let bottom = AreaAdjustment(resized,at:CGPoint(x:200,y:100))!
  let snapped = bottom.updated(at:CGPoint(x:303,y:248),in:display,edges:[frontWindow])
  check(snapped.0 == CGRect(x:100,y:250,width:450,height:150) && snapped.1.vertical == nil)
  let move = AreaAdjustment(resized,at:CGPoint(x:200,y:200))!
  check(move.updated(at:CGPoint(x:790,y:0),in:display,edges:stack).0 == CGRect(x:350,y:0,width:450,height:300))
  check(AreaAdjustment(resized,at:CGPoint(x:60,y:120)) == nil)
 }
 // Resize an annotated Retina crop, including its undo/redo history, and expand back.
 do {
  let source = CGContext(data:nil,width:800,height:600,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
  let small = CGRect(x:50,y:60,width:200,height:100), large = CGRect(x:0,y:30,width:320,height:200)
  let area = AreaCrop(source:source,bounds:CGRect(x:0,y:0,width:400,height:300),edges:[],rect:small)
  let test = Studio()
  test.add(area.image(in:small)!,name:"Area")
  test.markupArea = area
  let center = CGPoint(x:0.5,y:0.5)
  let ink = Mark(tool:"pencil",start:.zero,end:center,points:[.zero,center])
  test.commit([ink]); test.commit([ink,counter]); test.undo()
  test.resizeMarkupArea(large)
  check(test.image?.size == large.size && test.image?.representations.first?.pixelsWide == 640)
  check(test.marks[0].end == CGPoint(x:150.0/320,y:120.0/200) && test.marks[0].points.last == test.marks[0].end)
  test.redo(); check(test.marks.count == 2 && test.marks[0].end.x == 150.0/320)
  test.undo(); test.resizeMarkupArea(small)
  check(test.marks == [ink] && test.shots.count == 1)
  test.undo(); check(test.markupArea?.rect == large && test.marks.count == 1)
  test.undo(); check(test.markupArea?.rect == small && test.marks == [ink])
  test.redo(); check(test.markupArea?.rect == large)
  test.redo(); check(test.markupArea?.rect == small)
  test.dismissMarkup(); check(test.markupArea == nil && test.cropUndo.isEmpty && test.cropRedo.isEmpty)
 }
 // The color under the pointer reads the same from BGRA bytes (what ScreenCaptureKit returns), RGBA bytes, and by drawing.
 for info in [CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue, CGImageAlphaInfo.premultipliedLast.rawValue] {
  let context = CGContext(data:nil,width:2,height:1,bitsPerComponent:8,bytesPerRow:8,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:info)!
  context.setFillColor(CGColor(srgbRed:1,green:59/255,blue:48/255,alpha:1)); context.fill(CGRect(x:0,y:0,width:1,height:1))
  context.setFillColor(CGColor(srgbRed:0,green:122/255,blue:1,alpha:1)); context.fill(CGRect(x:1,y:0,width:1,height:1))
  let picture = context.makeImage()!
  check(AreaStyle.sample(picture,x:0,y:0,pixels:picture.dataProvider?.data)?.hex == "#FF3B30" && AreaStyle.sample(picture,x:1,y:0,pixels:picture.dataProvider?.data)?.hex == "#007AFF" && AreaStyle.sample(picture,x:1,y:0,pixels:nil)?.hex == "#007AFF")
 }
 check(AreaSelection.pixelRect(CGRect(x:10,y:20,width:100,height:50),in:CGSize(width:1000,height:600),pixels:CGSize(width:2000,height:1200)) == CGRect(x:20,y:1060,width:200,height:100))
 // Both drag payloads carry the flattened file, even when another capture is selected.
 s.add(base,name:"../Review: notes.PNG")
 let dragID = s.selected!
 s.commit([counter]); s.editingNote = counter.id; s.numberDraft.text = "Draft note"
 let selectedExport = s.makeDragExport(dragID)
 check(s.editingNote == nil && s.marks.first?.note == "Draft note")
 let expected = Studio.pngData(s.render(base,marks:s.marks))
 check(expected != nil && selectedExport?.png == expected)
 s.add(base,name:"Other capture")
 let otherID = s.selected
 if let export = s.makeDragExport(dragID) {
  let item = export.pasteboardItem()
  let provider = export.itemProvider()
  check(export.url.lastPathComponent == "-Review- notes.png")
  check(item.string(forType:.fileURL) == export.url.absoluteString && item.data(forType:.png) == expected)
  check(export.png == expected && (try? Data(contentsOf:export.url)) == expected && s.selected == otherID)
  check(provider.suggestedName == "-Review- notes")
  check(provider.hasItemConformingToTypeIdentifier(NSPasteboard.PasteboardType.fileURL.rawValue) && provider.hasItemConformingToTypeIdentifier(NSPasteboard.PasteboardType.png.rawValue))
 } else { check(false) }
 check(DragExport.filename(" ... ") == "Capture.png" && DragExport.filename("Desktop.png") == "Desktop.png")
 check(DragExport.filename(String(repeating:"界",count:100)).utf8.count <= 244)
 // A capture only in history is flattened from its stored original, read without evicting the open capture's cached image.
 let dragRoot = FileManager.default.temporaryDirectory.appendingPathComponent("Snapline-Drag-Test-\(UUID())")
 let dragStore = HistoryStore(root:dragRoot)
 let (dragSample, _) = renderSample(width:400,height:240)
 let openShot = Shot(image:dragSample,name:"Open"), storedShot = Shot(image:dragSample,name:"Stored",marks:[counter,Mark(tool:"aqi.medium",start:CGPoint(x:0.1,y:0.1),end:CGPoint(x:0.6,y:0.7),width:6)])
 if (try? dragStore.write(HistoryRecord(openShot),original:dragSample)) != nil, (try? dragStore.write(HistoryRecord(storedShot),original:dragSample)) != nil {
  let restored = dragStore.load(.forever)
  if let open = restored.first(where:{ $0.id == openShot.id }), let stored = restored.first(where:{ $0.id == storedShot.id }) {
   let openImage = open.detachedImage!
   Shot.adopt(openImage,directory:open.directory!)
   s.shots.append(contentsOf:[open,stored])
   let export = s.makeDragExport(stored.id)
   let reference = Studio.pngData(s.render(NSImage(contentsOf:stored.directory!.appendingPathComponent("original.png")).map { $0.size = stored.size; return $0 }!,marks:stored.marks))
   check(stored.original == nil && export != nil && export?.png == reference && s.selected == otherID)
   let pixels = export.flatMap { NSBitmapImageRep(data:$0.png) }
   let canvas = s.noteLayout(stored.size,marks:stored.marks).canvas
   check(pixels?.pixelsWide == Int((canvas.width*2).rounded()) && pixels?.pixelsHigh == Int((canvas.height*2).rounded()) && stored.size == NSSize(width:200,height:120))
   check(open.image === openImage)
   // Batch export flattens stored captures, continues past a missing image, and preserves existing files.
   let destination = dragRoot.appendingPathComponent("Batch",isDirectory:true)
   let existing = destination.appendingPathComponent("Review.png")
   let existingData = Data("Existing file".utf8)
   do {
    try FileManager.default.createDirectory(at:destination,withIntermediateDirectories:true)
    try existingData.write(to:existing)
    var firstExport = stored, secondExport = open
    firstExport.name = "Review"
    secondExport.name = "Review"
    let missing = Shot(image:nil,name:"Missing")
    var result: (saved: Int, error: String?)?
    s.exportCaptures([firstExport,missing,secondExport],to:destination) { result = ($0,$1) }
    let deadline = Date().addingTimeInterval(5)
    while result == nil && Date() < deadline { RunLoop.current.run(until:Date().addingTimeInterval(0.01)) }
    let firstURL = destination.appendingPathComponent("Review 2.png")
    let secondURL = destination.appendingPathComponent("Review 3.png")
    check(result?.saved == 2 && result?.error?.contains("Missing") == true && s.selected == otherID)
    check((try? Data(contentsOf:existing)) == existingData && (try? Data(contentsOf:firstURL)) == reference)
    check((try? Data(contentsOf:secondURL)) == Studio.pngData(s.render(openImage,marks:open.marks)))
    check(s.shots.first { $0.id == stored.id }?.savedURL?.path == firstURL.path)
    check(s.shots.first { $0.id == open.id }?.savedURL?.path == secondURL.path)
    check((try? FileManager.default.contentsOfDirectory(atPath:destination.path).sorted()) == ["Review 2.png","Review 3.png","Review.png"])
   } catch { check(false) }
   s.shots.removeAll { $0.id == open.id || $0.id == stored.id }
  } else { check(false) }
 } else { check(false) }
 // Use a private board so stack tests never paste into another application.
 do {
  check(stackRecoveryTest())
  let model = CaptureStack(), one = UUID(), two = UUID()
  model.add(one); model.add(two); model.add(one)
  check(model.ids == [one,two])
  model.move(one,by:-1); model.move(two,by:-1)
  check(model.ids == [two,one])
  model.notes[two] = "Move this"
  model.toggle(two); check(model.ids == [one] && model.notes.isEmpty)
  model.add(two); model.notes[one] = "Sent"; model.notes[two] = "Next"
  model.pasted([one],instructions:nil)
  check(model.ids == [two] && model.notes == [two:"Next"])
  model.pasted([two],instructions:nil)
  check(model.ids.isEmpty && model.notes.isEmpty)
  model.clear(); check(model.ids.isEmpty)
  var legacy = CaptureShortcut.defaults.filter { CaptureShortcut.required.contains($0.key) }
  check(CaptureShortcut.restored(legacy,legacy:true) == CaptureShortcut.defaults)
  check(CaptureShortcut.restored(legacy,legacy:false) == legacy)
  legacy["Area"] = CaptureShortcut(key:"v",code:9,modifiers:NSEvent.ModifierFlags([.command,.option]).rawValue)
  check(CaptureShortcut.restored(legacy,legacy:true)["PasteStack"] == nil)
  var note = counter; note.text = "3"; note.note = "Align the title"
  let prompt = StackOutput.prompt([("First",[note],"Keep icons"),("Second",[],"Match colors")])
  check(prompt == "Image 1 — First\nKeep icons\n3. Align the title\n\nImage 2 — Second\nMatch colors")
  let output = StackOutput.combined([redacted,base])
  check(output != nil && output!.size.height > redacted.size.height && StackOutput.combined([]) == nil)
  let board = NSPasteboard.withUniqueName()
  defer { board.releaseGlobally() }
  let payload = [Studio.pngData(redacted)!,Studio.pngData(base)!]
  let files = try StackPaste.write(payload,to:board)
  check(board.pasteboardItems?.compactMap { $0.data(forType:.png) } == payload)
  check(board.pasteboardItems?.compactMap { $0.string(forType:.fileURL) } == files.map { $0.url.absoluteString })
  check(files.compactMap { try? Data(contentsOf:$0.url) } == payload)
  check((try? StackPaste.write([],to:board)) == nil && board.pasteboardItems?.count == 2)
  let studio = Studio()
  studio.add(base,name:"First"); let original = studio.selected!
  studio.stack.add(original); studio.commit([Mark(tool:"drop.halffull",start:.zero,end:CGPoint(x:1,y:1))])
  studio.add(base,name:"Second"); studio.stack.add(studio.selected!)
  check(studio.stackShots.map(\.name) == ["First","Second"] && studio.stackShots.first?.marks.count == 1)
  check(StackOutput.preview(studio.stackShots,studio:studio)?.size == StackOutput.combined([redacted,base])?.size)
  studio.remove(original); check(studio.stack.ids == [studio.selected!])
  studio.clearHistory(); check(studio.stack.ids.isEmpty)
 } catch { print(error); check(false) }
 Shot.clearImageCaches(); try? dragStore.clear()
 guard failures == 0 else { DragExport.cleanUp(); fflush(stdout); exit(1) }
 print("PASS: numbered-note typing reuses every preview tile without publishing editor updates, submit, undo and cancel")
 print("PASS: search invalidation, filters, alignment, structured feedback, redacted close-ups and revision review")
 print("PASS: opt-in link sharing, private draft exclusion, flattened PNG, signed URL validation and clipboard ordering")
 print("PASS: private draft isolation, clipboard conflict, masked previews, note search, nudging, crop undo, grouped tools and stack recovery")
 print("PASS: style undo, deletion undo, flattened redaction, blur and pixelate, spotlight, counter notes, default capture flow, ordered PNG clipboard and byte-identical preview tiles, stored and in-memory previews")
 print("PASS: per-capture annotations, undo/redo, selection, deletion, default shortcut uniqueness")
 print("PASS: annotation hit testing, resizing, layer order, text editing, and counter size persistence")
 print("PASS: menu bar hiding order checks, older preferences, icon spacing choices, finder places and names")
 print("PASS: items left out for lack of room, items matched to windows, room needed, contents and size of the bar")
 print("PASS: drag export filename, file URL and PNG payloads, per-capture flattening, and stored captures flattened from disk")
 print("PASS: asynchronous gallery previews, redaction, visible priority, bounded prefetch, filtered neighbors and sidebar isolation")
 print("PASS: gallery selection, filtered selection, batch PNG flattening, filename collisions, and partial export recovery")
 print("PASS: capture stack ordering, shortcut migration, history cleanup, combined images, instructions and multi-item clipboard")
 print("PASS: area selection snapping to visible window edges, Retina crops, color under the pointer")
 DragExport.cleanUp()
 }

extension ContentView {
 func screenshotIfNeeded() {
  let args = CommandLine.arguments
  guard let idx = args.firstIndex(of:"--screenshot"), args.count > idx+1 else { return }
  DispatchQueue.main.asyncAfter(deadline:.now()+2.5) {
   let selection: NSWindow? = AreaSelection.current?.windows.first
   let floating: NSWindow? = selection ?? Studio.shared.stack.panel ?? MenuBarFinder.shared.panel ?? MenuBarShelf.shared.panel
   guard let first = floating ?? SettingsWindow.shared.visibleWindow ?? Studio.shared.markup ?? Studio.shared.preview ?? Studio.shared.editorWindow else { NSApp.terminate(nil); return }
   let target = first.attachedSheet ?? first
   // The frame view rather than the content view, so the title bar and toolbar are part of the picture.
   guard let view = target.contentView?.superview ?? target.contentView, let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { NSApp.terminate(nil); return }
   view.cacheDisplay(in:view.bounds,to:rep)
   if let data = rep.representation(using:.png,properties:[:]) { try? data.write(to:URL(fileURLWithPath:args[idx+1])) }
   if first.attachedSheet != nil { exit(0) }
   NSApp.terminate(nil)
  }
 }
}
extension NSToolbarItem.Identifier {
 static let captureArea = Self("captureArea"), captureWindow = Self("captureWindow"), captureScreen = Self("captureScreen")
 static let openImage = Self("openImage"), copyImage = Self("copyImage"), saveImage = Self("saveImage"), searchCaptures = Self("searchCaptures"), inspector = Self("inspector")
}
@MainActor final class Delegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSToolbarDelegate, NSToolbarItemValidation, NSSearchFieldDelegate {
 private var workspace: NSWindow?
 private var statusItem: NSStatusItem?
 private var chrome: AnyCancellable?
 private var sidebarVisibility: AnyCancellable?
 private var headless: Bool { CommandLine.arguments.contains("--screenshot") || CommandLine.arguments.contains("--self-test") }
 // Started by macOS at login, Snapline goes straight to the menu bar without opening its window.
 private var launchedAtLogin: Bool {
  guard let event = NSAppleEventManager.shared().currentAppleEvent, event.eventID == kAEOpenApplication else { return false }
  return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
 }
 func applicationWillTerminate(_ notification: Notification) { DragExport.cleanUp() }
 func applicationWillFinishLaunching(_ notification: Notification) {
  // Snapline lives in the menu bar: no Dock icon and no entry in the app switcher.
  NSApp.setActivationPolicy(.accessory)
  // For checking the dark appearance without changing the system setting.
  if CommandLine.arguments.contains("--dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
 }
 func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
  let studio = Studio.shared
  guard let store = studio.historyStore else { return .terminateNow }
  studio.finishNote()
  studio.flushHistory(includingActiveArea:true)
  store.queue.async {
   DispatchQueue.main.async { sender.reply(toApplicationShouldTerminate:true) }
  }
  return .terminateLater
 }
 func applicationDidFinishLaunching(_ notification: Notification) {
  // Own the workspace explicitly so startup never depends on SwiftUI's
  // asynchronous scene creation or a previously restored window position.
  let studio = Studio.shared
  studio.loadHistory()
  let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 790),
                        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                        backing: .buffered, defer: false)
  window.title = "Snapline"
  window.isReleasedWhenClosed = false
  window.minSize = NSSize(width: 1080, height: 720)
  // Sidebar and content are a standard split view, so the sidebar gets the system material,
  // runs the full height of the window and collapses the usual way.
  let split = NSSplitViewController()
  let updates = SidebarUpdates(studio)
  let sidebar = NSSplitViewItem(sidebarWithViewController: host(SidebarView(s:studio,updates:updates)))
  sidebar.minimumThickness = 220
  sidebar.maximumThickness = 320
  let content = NSSplitViewItem(viewController: host(ContentView()))
  content.titlebarSeparatorStyle = .line
  split.addSplitViewItem(sidebar)
  split.addSplitViewItem(content)
  window.contentViewController = split
  sidebar.isCollapsed = true
  sidebarVisibility = sidebar.publisher(for:\.isCollapsed).removeDuplicates().sink { updates.collapsed = $0 }
  window.setContentSize(NSSize(width: 1200, height: 790))
  let toolbar = NSToolbar(identifier: "Snapline")
  toolbar.delegate = self
  toolbar.displayMode = .iconOnly
  window.toolbar = toolbar
  window.toolbarStyle = .unified
  workspace = window
  studio.editorWindow = window
  // The title, subtitle and toolbar follow whatever is open.
  chrome = studio.objectWillChange.debounce(for:.milliseconds(1),scheduler:DispatchQueue.main).sink { [weak self] _ in self?.refreshChrome() }
  refreshChrome()
  window.center()
  installMainMenu()
  if CommandLine.arguments.contains("--menubar-check") { MenuBarManager.shared.runCheck(); return }
  if CommandLine.arguments.contains("--menubar-items") { MenuBarFinder.shared.runListing(); return }

  if headless { showWorkspace(); return }
  installStatusItem()

  // Shortcuts are set up here as well as by the window, so they work when the window has never been opened.
  studio.installKeyboard()
  if !launchedAtLogin { showWorkspace() }
 }
 private func host<V: View>(_ view: V) -> NSViewController {
  let controller = NSHostingController(rootView: view)
  // The split view and the window decide the sizes, not the SwiftUI content.
  controller.sizingOptions = []
  return controller
 }
 private func refreshChrome() {
  guard let window = workspace else { return }
  let studio = Studio.shared
  var title = "Snapline", subtitle = ""
  if studio.section == "History" {
   title = "All Captures"; subtitle = studio.shots.count == 1 ? "1 capture" : "\(studio.shots.count) captures"
  } else if let shot = studio.shots.first(where: { $0.id == studio.selected }) {
   let canvas = studio.canvasSize()
   title = shot.name.isEmpty ? "Untitled" : shot.name
   subtitle = "\(Int(shot.size.width)) × \(Int(shot.size.height))" + (canvas == shot.size ? "" : " (\(Int(canvas.width)) × \(Int(canvas.height)) with notes)") + (shot.savedURL == nil ? "" : " · PNG exported")
  }
  if window.title != title { window.title = title }
  if window.subtitle != subtitle { window.subtitle = subtitle }
  window.toolbar?.validateVisibleItems()
 }

 // MARK: Toolbar
 private let toolbarItems: [NSToolbarItem.Identifier: (label: String, symbol: String, tip: String)] = [
  .captureArea: ("Area", "rectangle.dashed", "Capture Area"), .captureWindow: ("Window", "macwindow", "Capture Window"), .captureScreen: ("Screen", "display", "Capture Screen"),
  .openImage: ("Open", "photo.badge.plus", "Open Image (⌘O)"), .copyImage: ("Copy", "doc.on.doc", "Copy with Annotations"),
  .saveImage: ("Save", "square.and.arrow.down", "Save as PNG (⌘S)"), .inspector: ("Inspector", "sidebar.trailing", "Show or Hide the Inspector")
 ]
 private let captureModes: [NSToolbarItem.Identifier: String] = [.captureArea: "Area", .captureWindow: "Window", .captureScreen: "Fullscreen"]
 func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
  [.toggleSidebar, .sidebarTrackingSeparator, .flexibleSpace, .captureArea, .captureWindow, .captureScreen, .space, .openImage, .copyImage, .saveImage, .space, .searchCaptures, .inspector]
 }
 func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(toolbar) }
 func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
  if id == .searchCaptures {
   // A search field of a fixed, modest width; left to itself the system search item stretches across the toolbar.
   let item = NSToolbarItem(itemIdentifier: id)
   let field = NSSearchField()
   field.placeholderString = "Search captures"
   field.delegate = self
   field.target = self
   field.action = #selector(searchChanged(_:))
   field.translatesAutoresizingMaskIntoConstraints = false
   field.widthAnchor.constraint(equalToConstant: 170).isActive = true
   item.label = "Search"
   item.view = field
   return item
  }
  guard let spec = toolbarItems[id] else { return nil }
  let item = NSToolbarItem(itemIdentifier: id)
  item.label = spec.label
  item.toolTip = spec.tip
  item.image = NSImage(systemSymbolName: spec.symbol, accessibilityDescription: spec.tip)
  item.isBordered = true
  item.target = self
  item.action = #selector(toolbarAction(_:))
  return item
 }
 func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
  let studio = Studio.shared
  if let mode = captureModes[item.itemIdentifier] {
   // Capture shortcuts can be changed in Settings, so the tooltips are kept current here.
   item.toolTip = (toolbarItems[item.itemIdentifier]?.tip ?? "") + (studio.shortcuts[mode].map { " (\($0.label))" } ?? "")
   return !studio.capturing
  }
  switch item.itemIdentifier {
  case .copyImage: return studio.section != "History" && studio.image != nil
  case .saveImage:
   item.toolTip = studio.section == "History" ? "Save Selected Captures (⌘S)" : toolbarItems[.saveImage]?.tip
   return studio.canSaveCurrentView
  case .inspector: return studio.section != "History" && studio.image != nil && !studio.focusMode
  default: return true
  }
 }
 @objc private func toolbarAction(_ sender: NSToolbarItem) {
  let studio = Studio.shared
  if let mode = captureModes[sender.itemIdentifier] { studio.capture(mode); return }
  switch sender.itemIdentifier {
  case .openImage: studio.open()
  case .copyImage: studio.copy()
  case .saveImage: studio.saveCurrentView()
  case .inspector: withAnimation(.easeInOut(duration: 0.2)) { studio.inspector.toggle() }
  default: break
  }
 }
 // Typing in the search field shows All Captures, filtered by name.
 @objc private func searchChanged(_ sender: NSSearchField) {
  let studio = Studio.shared
  guard studio.search != sender.stringValue else { return }
  studio.search = sender.stringValue
  if !sender.stringValue.isEmpty, studio.section != "History" { studio.finishNote(); studio.section = "History" }
 }
 func controlTextDidChange(_ notification: Notification) { if let field = notification.object as? NSSearchField { searchChanged(field) } }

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
  if studio.privateDraft != nil {
   let item = NSMenuItem(title:"Return to Private Capture",action:#selector(resumePrivate),keyEquivalent:"")
   item.target = self; menu.addItem(item)
   menu.addItem(withTitle:"Quit Snapline",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
   return
  }
  for (mode, title) in [("Area","Capture Area"),("PrivateArea","Capture Private Area…"),("Window","Capture Window"),("Fullscreen","Capture Screen")] {
   let item = NSMenuItem(title:title,action:#selector(captureFromMenu(_:)),keyEquivalent:"")
   item.target = self; item.representedObject = mode
   if let shortcut = studio.shortcuts[mode] { item.keyEquivalent = shortcut.key; item.keyEquivalentModifierMask = shortcut.flags }
   menu.addItem(item)
  }
  menu.addItem(.separator())
  let count = studio.stack.ids.count
  let stackItem = NSMenuItem(title:"Capture Stack (\(count))…",action:#selector(showStack),keyEquivalent:"")
  stackItem.target = self; menu.addItem(stackItem)
  for action in ["PickCaptures","PasteStack"] {
   let item = NSMenuItem(title:CaptureShortcut.title(action),action:#selector(captureFromMenu(_:)),keyEquivalent:"")
   item.target = self; item.representedObject = action
   if let shortcut = studio.shortcuts[action] { item.keyEquivalent = shortcut.key; item.keyEquivalentModifierMask = shortcut.flags }
   menu.addItem(item)
  }
  if count > 0 || studio.stack.hasPendingInstructions {
   let instructions = NSMenuItem(title:count == 0 ? "Copy Last Instructions" : "Copy Stack Instructions",action:#selector(copyInstructions),keyEquivalent:"")
   instructions.target = self; menu.addItem(instructions)
  }
  if studio.stack.canRestore {
   let restore = NSMenuItem(title:"Restore Last Stack",action:#selector(restoreStack),keyEquivalent:"")
   restore.target = self; menu.addItem(restore)
  }
  if count > 0 || studio.stack.hasRecovery {
   let clear = NSMenuItem(title:"Clear Stack",action:#selector(clearStack),keyEquivalent:"")
   clear.target = self; menu.addItem(clear)
  }
  menu.addItem(.separator())
  let open = NSMenuItem(title:"Open Snapline",action:#selector(openWorkspace),keyEquivalent:""); open.target = self; menu.addItem(open)
  let image = NSMenuItem(title:"Open Image…",action:#selector(openImage),keyEquivalent:""); image.target = self; menu.addItem(image)
  let settings = NSMenuItem(title:"Settings…",action:#selector(openSettings),keyEquivalent:""); settings.target = self; menu.addItem(settings)
  menu.addItem(.separator())
  menu.addItem(withTitle:"Quit Snapline",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
 }
 @objc private func captureFromMenu(_ sender: NSMenuItem) { if let mode = sender.representedObject as? String { Studio.shared.perform(mode) } }
 @objc private func showStack() { Studio.shared.openStack(recent:false) }
 @objc private func clearStack() { Studio.shared.stack.clear() }
 @objc private func copyInstructions() { Studio.shared.copyStackInstructions() }
 @objc private func restoreStack() { Studio.shared.restoreStack() }
 @objc private func resumePrivate() { NSApp.activate(ignoringOtherApps:true); Studio.shared.privateDraft?.markup?.makeKeyAndOrderFront(nil) }
 @objc private func openWorkspace() { showWorkspace() }
 @objc private func openImage() { showWorkspace(); Studio.shared.open() }
 @objc private func openSettings() { Studio.shared.showSettings() }
 private func showWorkspace() {
  if Studio.shared.privateDraft != nil { resumePrivate(); return }
  guard let window = workspace else { return }
  NSApp.unhide(nil)
  if window.isMiniaturized { window.deminiaturize(nil) }
  if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(window.frame) }) { window.center() }
  window.makeKeyAndOrderFront(nil)
  Studio.shared.historySearch.refresh(Studio.shared)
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
 @MainActor static func main() {
  if CommandLine.arguments.contains("--bench") { renderBenchmark(); return }
  let app = NSApplication.shared
  if let i = CommandLine.arguments.firstIndex(of:"--render-check"), i+1 < CommandLine.arguments.count {
   app.setActivationPolicy(.prohibited)
   do { try renderInterfaceChecks(to:URL(fileURLWithPath:CommandLine.arguments[i+1],isDirectory:true)) }
   catch { print(error); exit(1) }
   return
  }
  if CommandLine.arguments.contains("--self-test") {
   app.setActivationPolicy(.prohibited)
   selfTest(Studio())
   if CommandLine.arguments.contains("--check-ocr") {
    guard HistorySearch.verifyRecognition() else { print("FAIL: Vision fixture or local model unavailable"); exit(1) }
    print("PASS: Vision recognized visible text, excluded covered text and mapped the matching region")
   }
   return
  }
  let delegate = Delegate()
  app.delegate = delegate
  withExtendedLifetime(delegate) { app.run() }
 }
}
