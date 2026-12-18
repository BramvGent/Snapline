import AppKit
import QuartzCore
import ScreenCaptureKit

// Area capture with Snapline's own crosshair instead of the system's.
// The moment a capture starts, every display is photographed and the picture is shown frozen behind the overlay, so a
// menu that closes or a video that keeps playing cannot change what you are framing. The loupe magnifies the frozen
// pixels, and the capture is a crop of that same picture.
// The crosshair is a pair of hairlines that run the full width and height of the display (the snap lines). An edge that
// comes within a few points of a visible window edge or the bottom of the menu bar snaps to it, and both light up in the
// accent color. macOS 13 has no single-frame ScreenCaptureKit call, so there Area keeps the system crosshair.
@MainActor final class AreaSelection {
 enum Outcome { case captured(NSImage, NSScreen, AreaCrop), cancelled, unavailable }
 struct Frame { var screen: NSScreen; var shown: CGImage; var source: CGImage }
 // `vertical` is the visible run (bottom to top) of the edge that x snapped to; `horizontal` the run of the edge y snapped to.
 struct Snap: Equatable { var point: CGPoint; var vertical: ClosedRange<CGFloat>? = nil; var horizontal: ClosedRange<CGFloat>? = nil }
 static private(set) var current: AreaSelection?
 private(set) var windows: [NSWindow] = []
 private var views: [SelectionView] = []
 private weak var active: SelectionView?
 private var completion: ((Outcome) -> Void)?
 private var observers: [NSObjectProtocol] = []
 private var cursorHidden = false
 // The --screenshot demo holds still, whatever the real pointer does.
 private(set) var still = false
 private(set) var quickMarkup = false
 private(set) var privately = false

 @available(macOS 14.0, *)
 static func begin(includeCursor: Bool, quickMarkup: Bool, privately: Bool = false, completion: @escaping (Outcome) -> Void) {
  guard current == nil else { completion(.cancelled); return }
  let selection = AreaSelection(); current = selection; selection.completion = completion; selection.quickMarkup = quickMarkup; selection.privately = privately
  Task { @MainActor in
   let edges = windowFrames()
   guard let frames = await freeze(includeCursor: includeCursor) else { current = nil; completion(.unavailable); return }
   selection.present(frames, edges: edges)
  }
 }

 // One picture per display at its full pixel size. The overlay shows a picture without the pointer; with Show Pointer on,
 // the capture is cropped from a second one that has it.
 @available(macOS 14.0, *)
 private static func freeze(includeCursor: Bool) async -> [Frame]? {
  guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { return nil }
  var frames: [Frame] = []
  for screen in NSScreen.screens {
   guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
         let display = content.displays.first(where: { $0.displayID == number.uint32Value }) else { continue }
   let filter = SCContentFilter(display: display, excludingWindows: [])
   let config = SCStreamConfiguration()
   config.width = Int((screen.frame.width * screen.backingScaleFactor).rounded())
   config.height = Int((screen.frame.height * screen.backingScaleFactor).rounded())
   config.captureResolution = .best
   config.colorSpaceName = screen.canRepresent(.p3) ? CGColorSpace.displayP3 : CGColorSpace.sRGB
   config.showsCursor = false
   guard let shown = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) else { return nil }
   var source = shown
   if includeCursor {
    config.showsCursor = true
    if let withPointer = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) { source = withPointer }
   }
   frames.append(Frame(screen: screen, shown: shown, source: source))
  }
  return frames.isEmpty ? nil : frames
 }

 // Ordinary app windows on screen, front to back, in global AppKit coordinates. Read once, while the screen is frozen.
 static func windowFrames() -> [CGRect] {
  guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
  let top = NSScreen.screens.first?.frame.maxY ?? 0
  return list.compactMap { entry in
   guard entry[kCGWindowLayer as String] as? Int == 0, entry[kCGWindowOwnerPID as String] as? pid_t != getpid(),
         (entry[kCGWindowAlpha as String] as? Double ?? 1) > 0.05,
         let box = entry[kCGWindowBounds as String] as? NSDictionary, let b = CGRect(dictionaryRepresentation: box),
         b.width >= 40, b.height >= 40 else { return nil }
   return CGRect(x: b.minX, y: top - b.maxY, width: b.width, height: b.height)
  }
 }

 // The nearest edge within `distance` on each axis, but only where you can see it: an edge that a window in front
 // covers at the pointer does not count. Windows are front to back.
 static func snap(_ p: CGPoint, to windows: [CGRect], within distance: CGFloat = 6) -> Snap {
  var result = Snap(point: p)
  var bestX = distance + 0.001, bestY = distance + 0.001
  for (index, w) in windows.enumerated() {
   let front = windows[..<index]
   if p.y >= w.minY - distance && p.y <= w.maxY + distance {
    for x in [w.minX, w.maxX] where abs(p.x - x) < bestX {
     guard let run = visibleRun(w.minY...w.maxY, at: min(max(p.y, w.minY), w.maxY), line: x, vertical: true, front: front) else { continue }
     bestX = abs(p.x - x); result.point.x = x; result.vertical = run
    }
   }
   if p.x >= w.minX - distance && p.x <= w.maxX + distance {
    for y in [w.minY, w.maxY] where abs(p.y - y) < bestY {
     guard let run = visibleRun(w.minX...w.maxX, at: min(max(p.x, w.minX), w.maxX), line: y, vertical: false, front: front) else { continue }
     bestY = abs(p.y - y); result.point.y = y; result.horizontal = run
    }
   }
  }
  return result
 }
 // The stretch of an edge around `at` that no window in front of it covers, or nil when it is covered right there.
 static func visibleRun(_ span: ClosedRange<CGFloat>, at: CGFloat, line: CGFloat, vertical: Bool, front: ArraySlice<CGRect>) -> ClosedRange<CGFloat>? {
  var low = span.lowerBound, high = span.upperBound
  for f in front {
   guard vertical ? (f.minX < line && line < f.maxX) : (f.minY < line && line < f.maxY) else { continue }
   let a = vertical ? f.minY : f.minX, b = vertical ? f.maxY : f.maxX
   if a < at && at < b { return nil }
   if b <= at { low = max(low, b) } else { high = min(high, a) }
  }
  return low <= high ? low...high : nil
 }
 // A selection in view points (origin bottom left) as a crop of the frozen picture (origin top left).
 static func pixelRect(_ rect: CGRect, in size: CGSize, pixels: CGSize) -> CGRect {
  let sx = pixels.width / size.width, sy = pixels.height / size.height
  return CGRect(x: (rect.minX * sx).rounded(), y: ((size.height - rect.maxY) * sy).rounded(), width: (rect.width * sx).rounded(), height: (rect.height * sy).rounded())
 }

 private func present(_ frames: [Frame], edges: [CGRect], demo: (anchor: CGPoint?, pointer: CGPoint)? = nil) {
  let pointer = demo.map { $0.pointer } ?? NSEvent.mouseLocation
  for frame in frames {
   let screen = frame.screen
   let window = SelectionWindow(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
   window.hidesOnDeactivate = false; window.becomesKeyOnlyIfNeeded = false
   window.title = "Snapline Area Selection"
   window.level = .screenSaver
   window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
   window.isOpaque = true; window.backgroundColor = .black; window.hasShadow = false
   window.isReleasedWhenClosed = false; window.animationBehavior = .none; window.acceptsMouseMovedEvents = true
   let local = CGRect(origin: .zero, size: screen.frame.size)
   var snapTargets = edges.map { $0.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY) }.filter { $0.intersects(local) }
   // The menu bar sits in front of every window, so its bottom edge comes first.
   let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
   if menuBar > 0 { snapTargets.insert(CGRect(x: 0, y: local.maxY - menuBar, width: local.width, height: menuBar), at: 0) }
   let view = SelectionView(frame: local, picture: frame, edges: snapTargets, owner: self)
   window.contentView = view
   window.setFrame(screen.frame, display: false)
   windows.append(window); views.append(view)
  }
  NSApp.activate(ignoringOtherApps: true)
  var keyed = false
  for (window, view) in zip(windows, views) {
   if NSMouseInRect(pointer, window.frame, false) {
    window.makeKeyAndOrderFront(nil); window.makeFirstResponder(view); keyed = true
    active = view
    view.enter(at: CGPoint(x: pointer.x - window.frame.minX, y: pointer.y - window.frame.minY), animated: demo == nil)
    if let demo { view.demo(anchor: demo.anchor.map { CGPoint(x: $0.x - window.frame.minX, y: $0.y - window.frame.minY) }) }
   } else {
    window.orderFrontRegardless(); view.enter(at: nil, animated: demo == nil)
   }
  }
  if !keyed, let window = windows.first { window.makeKeyAndOrderFront(nil); window.makeFirstResponder(window.contentView) }
  guard demo == nil else { return }
  setCursorHidden(true)
  // Switching away or plugging in a display ends the selection rather than leaving a frozen screen behind.
  for name in [NSApplication.didResignActiveNotification, NSApplication.didChangeScreenParametersNotification] {
   observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
    MainActor.assumeIsolated { self?.cancel() }
   })
  }
 }

 // The display under the pointer owns the crosshair; the others show the frozen picture only. A drag stays on its display.
 func setCursorHidden(_ hidden: Bool) {
  guard cursorHidden != hidden else { return }
  if hidden { NSCursor.hide() } else { NSCursor.unhide() }
  cursorHidden = hidden
 }
 func claim(_ view: SelectionView, starting: Bool = false) -> Bool {
  if still { return false }
  if let active, active !== view {
   guard !active.dragging, starting || active.pending == nil else { return false }
   active.clearPending()
  }
  if active !== view { active?.leave(); active = view }
  return true
 }
 func keyDown(_ event: NSEvent) {
  switch event.keyCode {
  case 53: cancel()
  case 36, 76: if let active, let rect = active.pending, !active.dragging { finish(active, rect) }
  case 49: if !event.isARepeat { active?.setMoving(true) }
  case 123...126: active?.nudge(event.keyCode, by: event.modifierFlags.contains(.shift) ? 10 : 1)
  default: break
  }
 }
 func keyUp(_ event: NSEvent) { if event.keyCode == 49 { active?.setMoving(false) } }
 func flagsChanged(_ event: NSEvent) { active?.setFlags(event.modifierFlags) }

 func finish(_ view: SelectionView, _ rect: CGRect) {
  let area = AreaCrop(source:view.source,bounds:view.bounds,edges:view.edges,rect:rect)
  guard let image = area.image(in:rect) else { cancel(); return }
  end(.captured(image,view.screen,area))
 }
 func cancel() { end(.cancelled) }
 private func end(_ outcome: Outcome) {
  guard AreaSelection.current === self else { return }
  observers.forEach { NotificationCenter.default.removeObserver($0) }; observers = []
  AreaSelection.current = nil
  let completion = self.completion; self.completion = nil
  // Quick Markup opens synchronously underneath the higher-level selection
  // windows. Leave the frozen image in place until the new panel is ready,
  // so the desktop never has to appear or take focus between the two panels.
  if quickMarkup, case .captured = outcome {
   completion?(outcome)
   hideOverlays()
   return
  }
  hideOverlays()
  completion?(outcome)
 }
 private func hideOverlays() {
  windows.forEach { $0.orderOut(nil) }
  setCursorHidden(false); NSCursor.arrow.set()
 }

 // For --demo --selection --screenshot: a made-up desktop with the example capture as a window. By default a selection
 // is being dragged whose right edge has snapped to that window; with --hover it shows the crosshair before the drag.
 static func demo(_ example: NSImage, hover: Bool) {
  guard current == nil, let screen = NSScreen.main else { return }
  let size = screen.frame.size, scale = screen.backingScaleFactor
  let card = CGRect(x: ((size.width - 1000) / 2).rounded(), y: ((size.height - 620) / 2 - 20).rounded(), width: 1000, height: 620)
  let side = CGRect(x: card.minX - 260, y: card.minY + 150, width: 340, height: 300)
  guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
  rep.size = size
  NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
  NSGradient(colors: [NSColor(calibratedRed: 0.13, green: 0.25, blue: 0.36, alpha: 1), NSColor(calibratedRed: 0.42, green: 0.55, blue: 0.62, alpha: 1)])?.draw(in: CGRect(origin: .zero, size: size), angle: 70)
  NSColor(calibratedWhite: 0.96, alpha: 0.6).setFill(); CGRect(x: 0, y: size.height - 24, width: size.width, height: 24).fill()
  for (rect, fill) in [(side, NSColor(calibratedWhite: 0.16, alpha: 1)), (card, NSColor.white)] {
   let shadow = NSShadow(); shadow.shadowBlurRadius = 30; shadow.shadowOffset = NSSize(width: 0, height: -10); shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.35)
   NSGraphicsContext.saveGraphicsState(); shadow.set(); fill.setFill(); NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10).fill(); NSGraphicsContext.restoreGraphicsState()
  }
  NSGraphicsContext.saveGraphicsState(); NSBezierPath(roundedRect: card, xRadius: 10, yRadius: 10).addClip(); example.draw(in: card); NSGraphicsContext.restoreGraphicsState()
  NSGraphicsContext.restoreGraphicsState()
  guard let picture = rep.cgImage else { return }
  let global = { (r: CGRect) in r.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY) }
  let selection = AreaSelection(); current = selection; selection.still = true
  let pointer = hover ? CGPoint(x: card.minX + 2, y: card.maxY - 2) : CGPoint(x: card.maxX - 3, y: card.minY + 140)
  selection.present([Frame(screen: screen, shown: picture, source: picture)], edges: [global(card), global(side)],
                    demo: (anchor: hover ? nil : CGPoint(x: card.minX + 90 + screen.frame.minX, y: card.maxY - 110 + screen.frame.minY),
                           pointer: CGPoint(x: pointer.x + screen.frame.minX, y: pointer.y + screen.frame.minY)))
 }
}

// A panel that takes the keyboard without waiting for Snapline to become the active app, so Escape works even when
// macOS is slow to hand over (or refuses) activation.
final class SelectionWindow: NSPanel {
 override var canBecomeKey: Bool { true }
 override var canBecomeMain: Bool { true }
}

// Keep the initial grab offset so a handle can be picked up slightly outside the outline.
@MainActor struct AreaAdjustment {
 let original: CGRect
 let start: CGPoint
 let x, y: Int
 var moves: Bool { x == 0 && y == 0 }

 init?(_ rect: CGRect, at p: CGPoint) {
  guard rect.insetBy(dx: -8, dy: -8).contains(p) else { return nil }
  func side(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> Int {
   let inset = min(8, (high - low) / 3)
   return value <= low + inset ? -1 : value >= high - inset ? 1 : 0
  }
  original = rect; start = p
  x = side(p.x, rect.minX, rect.maxX); y = side(p.y, rect.minY, rect.maxY)
 }

 func updated(at p: CGPoint, in bounds: CGRect, edges: [CGRect]) -> (CGRect, AreaSelection.Snap) {
  let r = original, dx = (p.x - start.x).rounded(), dy = (p.y - start.y).rounded()
  if moves {
   return (r.offsetBy(dx: min(max(dx, -r.minX), bounds.maxX - r.maxX),
                      dy: min(max(dy, -r.minY), bounds.maxY - r.maxY)), .init(point: p))
  }
  let target = CGPoint(x: x == 0 ? p.x : (x < 0 ? r.minX : r.maxX) + dx,
                       y: y == 0 ? p.y : (y < 0 ? r.minY : r.maxY) + dy)
  var snap = AreaSelection.snap(target, to: edges)
  let left = x < 0 ? min(max(0, snap.point.x), r.maxX - 2) : r.minX
  let right = x > 0 ? max(min(bounds.maxX, snap.point.x), r.minX + 2) : r.maxX
  let bottom = y < 0 ? min(max(0, snap.point.y), r.maxY - 2) : r.minY
  let top = y > 0 ? max(min(bounds.maxY, snap.point.y), r.minY + 2) : r.maxY
  if x == 0 || snap.point.x != (x < 0 ? left : right) { snap.vertical = nil }
  if y == 0 || snap.point.y != (y < 0 ? bottom : top) { snap.horizontal = nil }
  snap.point = CGPoint(x: x == 0 ? p.x : x < 0 ? left : right, y: y == 0 ? p.y : y < 0 ? bottom : top)
  return (CGRect(x: left, y: bottom, width: right - left, height: top - bottom), snap)
 }
}

// One display's overlay: the frozen picture, a shade, the snap lines and the loupe, all as layers so following the
// pointer only moves a few of them instead of redrawing the screen.
@MainActor final class SelectionView: NSView {
 let screen: NSScreen
 let shown: CGImage
 let source: CGImage
 let edges: [CGRect]
 private weak var owner: AreaSelection?
 private let scale: CGFloat
 private var px: CGFloat { 1 / scale }

 private var pointer: CGPoint?
 private var current = CGPoint.zero
 private var anchor: CGPoint?
 private var snapped = AreaSelection.Snap(point: .zero)
 private var lastCorner = CGPoint.zero
 private var flags: NSEvent.ModifierFlags = []
 private var moving = false
 private(set) var pending: CGRect?
 private var adjustment: AreaAdjustment?
 private var didDrag = false
 var dragging: Bool { anchor != nil || adjustment != nil }

 private let frozen = CALayer()
 private let shade = CAShapeLayer()
 private let crosshair = CALayer()
 private let verticalHalo = CAShapeLayer(), vertical = CAShapeLayer()
 private let horizontalHalo = CAShapeLayer(), horizontal = CAShapeLayer()
 private let snapEdge = CAShapeLayer()
 private let borderHalo = CAShapeLayer(), border = CAShapeLayer()
 private let brackets = CAShapeLayer()
 private let loupe = CALayer(), card = CALayer(), lens = CALayer(), lensImage = CALayer()
 private let lensGrid = CAShapeLayer(), lensCrossHalo = CAShapeLayer(), lensCross = CAShapeLayer(), lensCrossAccent = CAShapeLayer()
 private let readout = CATextLayer(), swatch = CALayer(), hex = CATextLayer()
 private let hint = CALayer(), review = CALayer()
 // The frozen picture's bytes, for reading the color under the pointer. Copied once, off the main thread.
 private var pixels: CFData?
 private var requestedPixels = false

 // The loupe shows 16 by 16 points around the crosshair, 9 points each.
 private static let cells: CGFloat = 16, zoom: CGFloat = 9, strip: CGFloat = 48
 private static var lensSize: CGFloat { cells * zoom }
 private static var cardSize: CGSize { CGSize(width: lensSize, height: lensSize + strip) }
 private static let white = CGColor(gray: 1, alpha: 0.94)
 private var accent: CGColor { NSColor.controlAccentColor.usingColorSpace(.sRGB)?.cgColor ?? NSColor.systemBlue.cgColor }

 init(frame: CGRect, picture source: AreaSelection.Frame, edges: [CGRect], owner: AreaSelection) {
  self.screen = source.screen; self.shown = source.shown; self.source = source.source
  self.edges = edges; self.owner = owner; self.scale = source.screen.backingScaleFactor
  super.init(frame: frame)
  wantsLayer = true
  build()
 }
 // Only the screen with a loupe needs a full pixel readback. Avoid allocating
 // and releasing a second display-sized buffer for each untouched monitor.
 private func prepareLoupePixels() {
  guard !requestedPixels else { return }
  requestedPixels = true
  let picture = shown
  DispatchQueue.global(qos: .userInitiated).async {
   let data = picture.dataProvider?.data
   DispatchQueue.main.async { [weak self] in self?.pixels = data }
  }
 }
 required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

 override var acceptsFirstResponder: Bool { true }
 override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
 override var isOpaque: Bool { true }

 private func build() {
  guard let root = layer else { return }
  root.backgroundColor = .black
  frozen.contents = shown; frozen.contentsGravity = .resize; frozen.frame = bounds
  shade.fillRule = .evenOdd; shade.fillColor = CGColor(gray: 0, alpha: 0.2)
  for shape in [verticalHalo, horizontalHalo, borderHalo, lensCrossHalo] { shape.fillColor = AreaStyle.halo }
  for shape in [vertical, horizontal, border, lensCross] { shape.fillColor = SelectionView.white }
  brackets.fillColor = nil; brackets.strokeColor = SelectionView.white; brackets.lineWidth = 3; brackets.lineCap = .round; brackets.lineJoin = .round
  snapEdge.fillColor = accent; lensCrossAccent.fillColor = accent
  for shape in [brackets, snapEdge] { shape.shadowColor = .black; shape.shadowOpacity = 0.45; shape.shadowRadius = 1.5; shape.shadowOffset = .zero }
  crosshair.frame = bounds
  [verticalHalo, horizontalHalo, vertical, horizontal].forEach(crosshair.addSublayer)
  [frozen, shade, borderHalo, border, brackets, snapEdge, crosshair, loupe, hint, review].forEach(root.addSublayer)
  buildLoupe()
  for layer in [frozen, shade, crosshair, verticalHalo, horizontalHalo, vertical, horizontal, snapEdge, borderHalo, border, brackets, loupe, card, lens, lensImage, lensGrid, lensCrossHalo, lensCross, lensCrossAccent, readout, swatch, hex, hint] { layer.contentsScale = scale }
  shade.path = CGPath(rect: bounds, transform: nil)
  buildHint()
 }

 private func buildLoupe() {
  let size = SelectionView.cardSize, lensSize = SelectionView.lensSize
  loupe.bounds = CGRect(origin: .zero, size: size)
  loupe.shadowColor = .black; loupe.shadowOpacity = 0.45; loupe.shadowRadius = 16; loupe.shadowOffset = CGSize(width: 0, height: -6)
  loupe.shadowPath = CGPath(roundedRect: loupe.bounds, cornerWidth: 12, cornerHeight: 12, transform: nil)
  card.frame = loupe.bounds; card.cornerRadius = 12; card.cornerCurve = .continuous; card.masksToBounds = true
  card.backgroundColor = CGColor(gray: 0.09, alpha: 0.94)
  card.borderWidth = 1; card.borderColor = CGColor(gray: 1, alpha: 0.16)
  lens.frame = CGRect(x: 0, y: SelectionView.strip, width: lensSize, height: lensSize); lens.backgroundColor = .black; lens.masksToBounds = true
  lensImage.contents = shown; lensImage.magnificationFilter = .nearest; lensImage.contentsGravity = .resize
  // A faint grid, one cell per point, and the crosshair at the corner the selection will start from.
  let grid = CGMutablePath()
  for i in 1..<Int(SelectionView.cells) {
   let at = CGFloat(i) * SelectionView.zoom
   grid.addRect(CGRect(x: at, y: 0, width: px, height: lensSize)); grid.addRect(CGRect(x: 0, y: at, width: lensSize, height: px))
  }
  lensGrid.path = grid; lensGrid.fillColor = CGColor(gray: 0.5, alpha: 0.22)
  let middle = lensSize / 2, cross = CGMutablePath(), crossHalo = CGMutablePath()
  cross.addRect(CGRect(x: middle - 0.5, y: 0, width: 1, height: lensSize)); cross.addRect(CGRect(x: 0, y: middle - 0.5, width: lensSize, height: 1))
  crossHalo.addRect(CGRect(x: middle - 1.5, y: 0, width: 3, height: lensSize)); crossHalo.addRect(CGRect(x: 0, y: middle - 1.5, width: lensSize, height: 3))
  lensCross.path = cross; lensCrossHalo.path = crossHalo
  let divider = CALayer(); divider.frame = CGRect(x: 0, y: SelectionView.strip - 1, width: lensSize, height: 1); divider.backgroundColor = CGColor(gray: 1, alpha: 0.1)
  [lensImage, lensGrid, lensCrossHalo, lensCross, lensCrossAccent].forEach(lens.addSublayer)
  readout.frame = CGRect(x: 12, y: 23, width: lensSize - 24, height: 17)
  swatch.frame = CGRect(x: 12, y: 9, width: 11, height: 11); swatch.cornerRadius = 3; swatch.borderWidth = 1; swatch.borderColor = CGColor(gray: 1, alpha: 0.28)
  hex.frame = CGRect(x: 30, y: 7, width: lensSize - 42, height: 15)
  for text in [readout, hex] { text.alignmentMode = .left; text.truncationMode = .end; text.isWrapped = false }
  [lens, divider, readout, swatch, hex].forEach(card.addSublayer)
  loupe.addSublayer(card)
  divider.contentsScale = scale
 }

 // A strip of key hints near the bottom of the display, gone after a few seconds or as soon as you start dragging.
 private func buildHint() {
  let image = AreaStyle.hintImage(quickMarkup:owner?.quickMarkup == true,privately:owner?.privately == true)
  hint.contents = image.layerContents(forContentsScale: scale)
  let floor = screen.visibleFrame.minY - screen.frame.minY
  hint.frame = CGRect(x: ((bounds.width - image.size.width) / 2).rounded(), y: floor + 28, width: image.size.width, height: image.size.height)
  hint.isHidden = true
  let instructions = AreaStyle.hintImage(review: true)
  review.contentsScale = scale; review.contents = instructions.layerContents(forContentsScale: scale)
  review.frame = CGRect(x: ((bounds.width - instructions.size.width) / 2).rounded(), y: floor + 28, width: instructions.size.width, height: instructions.size.height)
  review.isHidden = true
 }

 // MARK: Pointer

 private func location(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }
 override func updateTrackingAreas() {
  super.updateTrackingAreas()
  trackingAreas.forEach(removeTrackingArea)
  addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
 }
 override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
 private func hover(_ point: CGPoint) {
  guard let pending, let grab = AreaAdjustment(pending, at: point) else { NSCursor.crosshair.set(); return }
  if grab.moves { NSCursor.openHand.set() }
  else if grab.x == 0 { NSCursor.resizeUpDown.set() }
  else if grab.y == 0 { NSCursor.resizeLeftRight.set() }
  else { NSCursor.crosshair.set() }
 }
 func clearPending() {
  guard pending != nil else { return }
  pending = nil; setShade(0.2); render()
 }
 override func mouseMoved(with event: NSEvent) {
  guard owner?.claim(self) == true else { return }
  if pending != nil { hover(location(event)); return }
  flags = event.modifierFlags; move(to: location(event))
 }
 override func mouseExited(with event: NSEvent) { if !dragging, owner?.still == false { leave() } }
 override func mouseDown(with event: NSEvent) {
  guard owner?.claim(self, starting: true) == true else { return }
  if let pending, let grab = AreaAdjustment(pending, at: location(event)) {
   adjustment = grab; didDrag = false
   if grab.moves { NSCursor.closedHand.set() }
   return
  }
  pending = nil; owner?.setCursorHidden(true)
  flags = event.modifierFlags; move(to: location(event))
  anchor = current; moving = false
  fadeHint()
  setShade(0.46)
  render()
 }
 override func mouseDragged(with event: NSEvent) {
  guard dragging, owner?.still == false else { return }
  flags = event.modifierFlags
  guard let adjustment else { move(to: location(event)); return }
  let p = location(event)
  guard didDrag || !adjustment.moves || hypot(p.x - adjustment.start.x, p.y - adjustment.start.y) >= 3 else { return }
  didDrag = true
  let (rect, snap) = adjustment.updated(at: p, in: bounds, edges: flags.contains(.command) ? [] : edges)
  pending = rect; snapped = snap; current = snap.point
  if !adjustment.moves { owner?.setCursorHidden(true); pointer = current }
  render()
 }
 override func mouseUp(with event: NSEvent) {
  guard dragging, owner?.still == false else { return }
  if let rect = selection, rect.width >= 2, rect.height >= 2 {
   if owner?.quickMarkup == true || event.modifierFlags.contains(.control) || (adjustment?.moves == true && !didDrag) {
    owner?.finish(self, rect); return
   }
   pending = rect; adjustment = nil; anchor = nil; moving = false; pointer = nil
   owner?.setCursorHidden(false); hover(location(event)); render()
   return
  }
  // A click without a drag selects nothing; carry on as before.
  anchor = nil; moving = false; setShade(0.2); render()
 }
 override func rightMouseDown(with event: NSEvent) { owner?.cancel() }
 override func keyDown(with event: NSEvent) { owner?.keyDown(event) }
 override func keyUp(with event: NSEvent) { owner?.keyUp(event) }
 override func flagsChanged(with event: NSEvent) { owner?.flagsChanged(event) }

 func enter(at point: CGPoint?, animated: Bool) {
  if let point { move(to: point) } else { render() }
  guard animated else { if point != nil { hint.isHidden = false }; return }
  // The shade fades in, the snap lines shoot out from the pointer to the edges of the display and the loupe settles in.
  let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 0; fade.toValue = 1; fade.duration = 0.16
  shade.add(fade, forKey: "enter")
  guard let point else { return }
  let reveal = CAShapeLayer(), reach = hypot(bounds.width, bounds.height)
  reveal.frame = bounds
  reveal.path = CGPath(ellipseIn: CGRect(x: point.x - reach, y: point.y - reach, width: reach * 2, height: reach * 2), transform: nil)
  reveal.anchorPoint = CGPoint(x: point.x / bounds.width, y: point.y / bounds.height); reveal.position = point
  crosshair.mask = reveal
  CATransaction.begin()
  CATransaction.setCompletionBlock { [weak self] in self?.crosshair.mask = nil }
  let grow = CABasicAnimation(keyPath: "transform.scale"); grow.fromValue = 0.01; grow.toValue = 1; grow.duration = 0.34
  grow.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
  reveal.add(grow, forKey: "reveal")
  CATransaction.commit()
  let pop = CAAnimationGroup()
  let scaleUp = CABasicAnimation(keyPath: "transform.scale"); scaleUp.fromValue = 0.92; scaleUp.toValue = 1
  let show = CABasicAnimation(keyPath: "opacity"); show.fromValue = 0; show.toValue = 1
  pop.animations = [scaleUp, show]; pop.duration = 0.2; pop.beginTime = CACurrentMediaTime() + 0.06; pop.fillMode = .backwards
  pop.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
  loupe.add(pop, forKey: "enter")
  hint.isHidden = false
  let hintIn = CABasicAnimation(keyPath: "opacity"); hintIn.fromValue = 0; hintIn.toValue = 1; hintIn.duration = 0.25; hintIn.beginTime = CACurrentMediaTime() + 0.15; hintIn.fillMode = .backwards
  hint.add(hintIn, forKey: "enter")
  DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) { [weak self] in self?.fadeHint() }
 }
 func leave() { pointer = nil; render() }
 func demo(anchor: CGPoint?) {
  guard let anchor else { return }
  self.anchor = AreaSelection.snap(CGPoint(x: anchor.x.rounded(), y: anchor.y.rounded()), to: edges).point
  hint.isHidden = true; shade.fillColor = CGColor(gray: 0, alpha: 0.46)
  render()
 }

 func setFlags(_ flags: NSEvent.ModifierFlags) { self.flags = flags; if pending == nil, let pointer { move(to: pointer) } }
 func setMoving(_ on: Bool) { guard anchor != nil || !on else { return }; moving = on }
 // Arrow keys move the pointer one point at a time (ten with Shift) for an exact edge.
 func nudge(_ key: UInt16, by step: CGFloat) {
  guard pending == nil, let p = pointer, let window else { return }
  let delta = key == 123 ? CGPoint(x: -step, y: 0) : key == 124 ? CGPoint(x: step, y: 0) : key == 125 ? CGPoint(x: 0, y: -step) : CGPoint(x: 0, y: step)
  let next = CGPoint(x: min(max((p.x + delta.x).rounded(), 0), bounds.width), y: min(max((p.y + delta.y).rounded(), 0), bounds.height))
  let global = window.convertPoint(toScreen: next), top = NSScreen.screens.first?.frame.maxY ?? 0
  CGWarpMouseCursorPosition(CGPoint(x: global.x, y: top - global.y))
  CGAssociateMouseAndMouseCursorPosition(1)
  let free = flags; flags.insert(.command)
  move(to: next)
  flags = free
 }

 private func move(to raw: CGPoint) {
  prepareLoupePixels()
  let p = CGPoint(x: min(max(raw.x, 0), bounds.width), y: min(max(raw.y, 0), bounds.height))
  let corner = CGPoint(x: p.x.rounded(), y: p.y.rounded())
  if moving, let a = anchor, let rect = selection {
   // Space held: the whole selection follows the pointer, and stays on the display.
   var dx = corner.x - lastCorner.x, dy = corner.y - lastCorner.y
   dx = min(max(dx, -rect.minX), bounds.width - rect.maxX); dy = min(max(dy, -rect.minY), bounds.height - rect.maxY)
   anchor = CGPoint(x: a.x + dx, y: a.y + dy); current = CGPoint(x: current.x + dx, y: current.y + dy)
   snapped = AreaSelection.Snap(point: current)
  } else {
   snapped = flags.contains(.command) ? AreaSelection.Snap(point: corner) : AreaSelection.snap(corner, to: edges)
   current = snapped.point
  }
  pointer = p; lastCorner = corner
  render()
 }

 // Shift makes it square, Option grows it from the point where the drag started.
 var selection: CGRect? {
  if let pending { return pending }
  guard var a = anchor else { return nil }
  var b = current
  if flags.contains(.shift) {
   let side = max(abs(b.x - a.x), abs(b.y - a.y))
   b = CGPoint(x: a.x + (b.x < a.x ? -side : side), y: a.y + (b.y < a.y ? -side : side))
  }
  if flags.contains(.option) { a = CGPoint(x: 2 * a.x - b.x, y: 2 * a.y - b.y) }
  let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y)).intersection(bounds)
  return rect.isNull ? nil : rect
 }

 // MARK: Drawing

 private func setShade(_ alpha: CGFloat) {
  let color = CGColor(gray: 0, alpha: alpha)
  let change = CABasicAnimation(keyPath: "fillColor"); change.fromValue = shade.presentation()?.fillColor ?? shade.fillColor; change.toValue = color; change.duration = 0.14
  shade.fillColor = color; shade.add(change, forKey: "shade")
 }
 private func fadeHint() {
  guard !hint.isHidden, hint.opacity > 0 else { return }
  let out = CABasicAnimation(keyPath: "opacity"); out.fromValue = hint.presentation()?.opacity ?? 1; out.toValue = 0; out.duration = 0.2
  hint.opacity = 0; hint.add(out, forKey: "fade")
 }

 private func render() {
  CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
  let selection = self.selection
  let shadePath = CGMutablePath(); shadePath.addRect(bounds)
  if let selection { shadePath.addRect(selection) }
  shade.path = shadePath
  drawSelection(selection)
  review.isHidden = pending == nil || dragging
  if let pending {
   let bottom = screen.visibleFrame.minY - screen.frame.minY + 28
   review.frame.origin.y = pending.minY < bottom + review.bounds.height + 12 && pending.midY < bounds.midY
    ? screen.visibleFrame.maxY - screen.frame.minY - review.bounds.height - 28 : bottom
  }
  guard let pointer else {
   crosshair.isHidden = true; loupe.isHidden = true; snapEdge.path = nil
   return
  }
  crosshair.isHidden = false; loupe.isHidden = false
  drawCrosshair(at: current)
  drawSnapEdges()
  drawLoupe(at: current, pointer: pointer, selection: selection)
 }

 // Two hairlines across the display, broken around the crosshair, with short heavier ticks close in.
 private func drawCrosshair(at c: CGPoint) {
  let w = bounds.width, h = bounds.height, gap: CGFloat = 3, reach: CGFloat = 12
  let line = CGMutablePath(), lineHalo = CGMutablePath()
  for rect in [CGRect(x: c.x, y: c.y + reach, width: px, height: max(0, h - c.y - reach)), CGRect(x: c.x, y: 0, width: px, height: max(0, c.y - reach))] {
   line.addRect(rect); lineHalo.addRect(rect.insetBy(dx: -px, dy: 0))
  }
  // While dragging, the brackets mark the corner and the ticks would only crowd them.
  let ticks = dragging ? [] : [CGRect(x: c.x - px, y: c.y + gap, width: 3 * px, height: reach - gap), CGRect(x: c.x - px, y: c.y - reach, width: 3 * px, height: reach - gap)]
  for rect in ticks {
   line.addRect(rect); lineHalo.addRect(rect.insetBy(dx: -px, dy: -px))
  }
  vertical.path = line; verticalHalo.path = lineHalo
  let across = CGMutablePath(), acrossHalo = CGMutablePath()
  for rect in [CGRect(x: c.x + reach, y: c.y - px, width: max(0, w - c.x - reach), height: px), CGRect(x: 0, y: c.y - px, width: max(0, c.x - reach), height: px)] {
   across.addRect(rect); acrossHalo.addRect(rect.insetBy(dx: 0, dy: -px))
  }
  let acrossTicks = dragging ? [] : [CGRect(x: c.x + gap, y: c.y - 2 * px, width: reach - gap, height: 3 * px), CGRect(x: c.x - reach, y: c.y - 2 * px, width: reach - gap, height: 3 * px)]
  for rect in acrossTicks {
   across.addRect(rect); acrossHalo.addRect(rect.insetBy(dx: -px, dy: -px))
  }
  horizontal.path = across; horizontalHalo.path = acrossHalo
  vertical.fillColor = snapped.vertical == nil ? SelectionView.white : accent
  horizontal.fillColor = snapped.horizontal == nil ? SelectionView.white : accent
 }
 // The window edge the crosshair is holding on to, as far as it can be seen.
 private func drawSnapEdges() {
  let path = CGMutablePath()
  if let run = snapped.vertical { path.addRect(CGRect(x: current.x - 1, y: run.lowerBound, width: 2, height: run.upperBound - run.lowerBound)) }
  if let run = snapped.horizontal { path.addRect(CGRect(x: run.lowerBound, y: current.y - 1, width: run.upperBound - run.lowerBound, height: 2)) }
  snapEdge.fillColor = accent
  snapEdge.path = path; snapEdge.shadowPath = path
 }
 // A hairline just outside the selection, and viewfinder brackets at its corners.
 private func drawSelection(_ rect: CGRect?) {
  guard let r = rect else { border.path = nil; borderHalo.path = nil; brackets.path = nil; brackets.shadowPath = nil; return }
  let outline = CGMutablePath(), outlineHalo = CGMutablePath()
  for side in [CGRect(x: r.minX - px, y: r.maxY, width: r.width + 2 * px, height: px), CGRect(x: r.minX - px, y: r.minY - px, width: r.width + 2 * px, height: px),
               CGRect(x: r.minX - px, y: r.minY, width: px, height: r.height), CGRect(x: r.maxX, y: r.minY, width: px, height: r.height)] {
   outline.addRect(side); outlineHalo.addRect(side.insetBy(dx: -px, dy: -px))
  }
  border.path = outline; borderHalo.path = outlineHalo
  let weight: CGFloat = 3, out = weight / 2 + px, arm = min(16, max(5, min(r.width, r.height) / 2))
  let marks = CGMutablePath()
  for (x, y, sx, sy) in [(r.minX, r.maxY, -1.0, 1.0), (r.maxX, r.maxY, 1.0, 1.0), (r.minX, r.minY, -1.0, -1.0), (r.maxX, r.minY, 1.0, -1.0)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
   // Each bracket hugs its corner from outside, so it never covers a captured pixel.
   let corner = CGPoint(x: x + sx * out, y: y + sy * out)
   marks.move(to: CGPoint(x: corner.x, y: corner.y - sy * arm)); marks.addLine(to: corner); marks.addLine(to: CGPoint(x: corner.x - sx * arm, y: corner.y))
  }
  if pending != nil {
   for y in [r.minY - out, r.maxY + out] where r.width > 56 {
    marks.move(to: CGPoint(x: r.midX - 8, y: y)); marks.addLine(to: CGPoint(x: r.midX + 8, y: y))
   }
   for x in [r.minX - out, r.maxX + out] where r.height > 56 {
    marks.move(to: CGPoint(x: x, y: r.midY - 8)); marks.addLine(to: CGPoint(x: x, y: r.midY + 8))
   }
  }
  brackets.path = marks; brackets.shadowPath = marks.copy(strokingWithWidth: weight, lineCap: .round, lineJoin: .round, miterLimit: 4)
 }

 private func drawLoupe(at c: CGPoint, pointer: CGPoint, selection: CGRect?) {
  let size = SelectionView.cardSize, gap: CGFloat = 22, margin: CGFloat = 8
  // Beside the crosshair, on the side away from the selection so it never covers what you are framing.
  var right = true, below = true
  if let adjustment { right = adjustment.x >= 0; below = adjustment.y <= 0 }
  else if let anchor, dragging { right = current.x >= anchor.x; below = current.y <= anchor.y }
  var x = right ? c.x + gap : c.x - gap - size.width
  var y = below ? c.y - gap - size.height : c.y + gap
  if x + size.width > bounds.width - margin { x = c.x - gap - size.width } else if x < margin { x = c.x + gap }
  if y < margin { y = c.y + gap } else if y + size.height > bounds.height - margin { y = c.y - gap - size.height }
  loupe.position = CGPoint(x: x.rounded() + size.width / 2, y: y.rounded() + size.height / 2)

  // The lens: the frozen pixels around the crosshair, unsmoothed. Off the display it stays black.
  let half = SelectionView.cells / 2, zoom = SelectionView.zoom
  let region = CGRect(x: c.x - half, y: c.y - half, width: SelectionView.cells, height: SelectionView.cells)
  let visible = region.intersection(bounds)
  if visible.isNull || visible.isEmpty { lensImage.isHidden = true } else {
   lensImage.isHidden = false
   lensImage.frame = CGRect(x: (visible.minX - region.minX) * zoom, y: (visible.minY - region.minY) * zoom, width: visible.width * zoom, height: visible.height * zoom)
   lensImage.contentsRect = CGRect(x: visible.minX / bounds.width, y: visible.minY / bounds.height, width: visible.width / bounds.width, height: visible.height / bounds.height)
  }
  let middle = SelectionView.lensSize / 2, accentCross = CGMutablePath()
  if snapped.vertical != nil { accentCross.addRect(CGRect(x: middle - 0.5, y: 0, width: 1, height: SelectionView.lensSize)) }
  if snapped.horizontal != nil { accentCross.addRect(CGRect(x: 0, y: middle - 0.5, width: SelectionView.lensSize, height: 1)) }
  lensCrossAccent.path = accentCross; lensCrossAccent.fillColor = accent

  // Below the lens: the size of the selection while dragging, the position before; then the color under the pointer.
  if let selection, dragging {
   readout.string = AreaStyle.readout([("\(Int(selection.width))", false), (" × ", true), ("\(Int(selection.height))", false)])
  } else {
   readout.string = AreaStyle.readout([("X ", true), ("\(Int(c.x))", false), ("   Y ", true), ("\(Int(bounds.height - c.y))", false)])
  }
  let sx = CGFloat(shown.width) / bounds.width, sy = CGFloat(shown.height) / bounds.height
  let column = min(max(Int(pointer.x * sx), 0), shown.width - 1), row = min(max(Int((bounds.height - pointer.y) * sy), 0), shown.height - 1)
  if let sample = AreaStyle.sample(shown, x: column, y: row, pixels: pixels) {
   swatch.backgroundColor = sample.color
   hex.string = AreaStyle.hexString(sample.hex)
  }
 }
}

// Colors, type and the drawn pieces of the overlay. Always dark, like quick markup, because it sits on the frozen screen.
enum AreaStyle {
 static let halo = CGColor(gray: 0, alpha: 0.32)
 static func readout(_ parts: [(String, Bool)]) -> NSAttributedString {
  let text = NSMutableAttributedString()
  for (part, dim) in parts {
   text.append(NSAttributedString(string: part, attributes: [
    .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: dim ? .regular : .semibold),
    NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: dim ? 0.45 : 0.96)]))
  }
  return text
 }
 static func hexString(_ value: String) -> NSAttributedString {
  NSAttributedString(string: value, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular), NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 0.62)])
 }
 // The pixel's color in sRGB, so the hex code is the one to paste into a design tool. Read straight from the picture's
 // bytes once they have been copied; until then (or for an unusual pixel format) by drawing that one pixel.
 static func sample(_ image: CGImage, x: Int, y: Int, pixels: CFData?) -> (color: CGColor, hex: String)? {
  guard let srgb = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
  var color = pixels.flatMap { read(image, x: x, y: y, from: $0) }?.converted(to: srgb, intent: .defaultIntent, options: nil)
  if color == nil, let pixel = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
     let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
   context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
   if let data = context.data?.assumingMemoryBound(to: UInt8.self) { color = CGColor(srgbRed: CGFloat(data[0]) / 255, green: CGFloat(data[1]) / 255, blue: CGFloat(data[2]) / 255, alpha: 1) }
  }
  guard let components = color?.components, components.count >= 3 else { return nil }
  let channel = { (value: CGFloat) in Int((min(max(value, 0), 1) * 255).rounded()) }
  let (r, g, b) = (channel(components[0]), channel(components[1]), channel(components[2]))
  return (CGColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1), String(format: "#%02X%02X%02X", r, g, b))
 }
 // One pixel of an 8-bit RGB picture with four bytes per pixel, in whichever byte order and alpha position it uses.
 static func read(_ image: CGImage, x: Int, y: Int, from data: CFData) -> CGColor? {
  guard image.bitsPerComponent == 8, image.bitsPerPixel == 32, let space = image.colorSpace, space.model == .rgb,
        let base = CFDataGetBytePtr(data), y * image.bytesPerRow + x * 4 + 4 <= CFDataGetLength(data) else { return nil }
  let p = base + y * image.bytesPerRow + x * 4
  var bytes = [p[0], p[1], p[2], p[3]]
  if image.bitmapInfo.rawValue & CGBitmapInfo.byteOrderMask.rawValue == CGBitmapInfo.byteOrder32Little.rawValue { bytes.reverse() }
  let first = [.first, .premultipliedFirst, .noneSkipFirst].contains(image.alphaInfo)
  let rgb = first ? [bytes[1], bytes[2], bytes[3]] : [bytes[0], bytes[1], bytes[2]], alpha = first ? bytes[0] : bytes[3]
  let premultiplied = [.premultipliedFirst, .premultipliedLast].contains(image.alphaInfo) && alpha > 0
  let components = rgb.map { premultiplied ? min(1, CGFloat($0) / CGFloat(alpha)) : CGFloat($0) / 255 } + [1]
  return CGColor(colorSpace: space, components: components)
 }
 // Show the relevant actions before drawing and while adjusting the crop.
 static func hintImage(review: Bool = false, quickMarkup: Bool = false, privately: Bool = false) -> NSImage {
  var items: [(key: String?, label: String)] = review
   ? [(nil, "Drag edges to resize · Drag inside to move · Click inside to capture"), ("↩", "Capture"), ("esc", "Cancel")]
   : [(nil, "Drag to select"), ("⌃", "Capture on release"), ("Space", "Move"), ("⇧", "Square"), ("⌥", "From Center"), ("⌘", "No Snapping"), ("←→", "Nudge"), ("esc", "Cancel")]
  if quickMarkup { items[0] = (nil,privately ? "Private Area · Drag to review" : "Drag to capture"); items.remove(at:1) }
  let labelFont = NSFont.systemFont(ofSize: 12), keyFont = NSFont.systemFont(ofSize: 11, weight: .medium)
  let lead: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor(white: 1, alpha: 0.95)]
  let label: [NSAttributedString.Key: Any] = [.font: labelFont, .foregroundColor: NSColor(white: 1, alpha: 0.7)]
  let key: [NSAttributedString.Key: Any] = [.font: keyFont, .foregroundColor: NSColor(white: 1, alpha: 0.92)]
  let inset: CGFloat = 16, spacing: CGFloat = 16, height: CGFloat = 34, cap: CGFloat = 19
  var widths: [CGFloat] = []
  for item in items {
   let text = ceil((item.label as NSString).size(withAttributes: item.key == nil ? lead : label).width)
   let chip = item.key.map { max(cap, ceil(($0 as NSString).size(withAttributes: key).width) + 10) } ?? 0
   widths.append(item.key == nil ? text : chip + 6 + text)
  }
  let total = inset * 2 + widths.reduce(0, +) + spacing * CGFloat(items.count - 1)
  return NSImage(size: NSSize(width: total, height: height), flipped: false) { rect in
   let capsule = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: height / 2 - 0.5, yRadius: height / 2 - 0.5)
   NSColor(white: 0.08, alpha: 0.86).setFill(); capsule.fill()
   NSColor(white: 1, alpha: 0.16).setStroke(); capsule.lineWidth = 1; capsule.stroke()
   var x = inset
   for (index, item) in items.enumerated() {
    if index == 1 {
     NSColor(white: 1, alpha: 0.18).setFill(); NSRect(x: x - spacing / 2, y: 10, width: 1, height: height - 20).fill()
    }
    if let k = item.key {
     let size = (k as NSString).size(withAttributes: key), chip = max(cap, ceil(size.width) + 10)
     let box = NSRect(x: x, y: (height - cap) / 2, width: chip, height: cap)
     NSColor(white: 1, alpha: 0.14).setFill(); NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5).fill()
     (k as NSString).draw(at: NSPoint(x: box.midX - size.width / 2, y: box.midY - size.height / 2), withAttributes: key)
     x += chip + 6
    }
    let attributes = item.key == nil ? lead : label
    let size = (item.label as NSString).size(withAttributes: attributes)
    (item.label as NSString).draw(at: NSPoint(x: x, y: (height - size.height) / 2), withAttributes: attributes)
    x += ceil(size.width) + spacing
   }
   return true
  }
 }
}
