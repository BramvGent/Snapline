import SwiftUI
import AppKit
import Combine

// The bar: a strip under the menu bar that holds the hidden items, for when the menu bar itself has no room for them.
//
// On a MacBook the notch takes the middle of the menu bar, and macOS simply leaves out the icons that do not fit to the
// right of it. A long row of menus does the same on any display. Showing the hidden section in the menu bar is then
// no use: the icons that come back are the very ones macOS drops. The bar shows them below the menu bar instead.
//
// Two things are measured here (MenuBarRoom), both without any permission:
//   - how much room a display has for menu bar items, which on a display with a notch is the part to the right of it;
//   - which items macOS is leaving out right now. Such an item keeps its window and its place in the row, but the
//     window list marks it as not on screen. Pressing it through Accessibility still opens its menu, where the icon
//     would have been, so nothing has to be moved to use it.
// The bar's contents come from the same Accessibility pass as the finder (MenuBarItems.swift), so it needs that permission.

enum MenuBarRoom {
 struct Window: Equatable { var bounds: CGRect; var onScreen: Bool }

 // `--menubar-room 500` makes every display count as having that much room, to try the bar on a Mac without a notch.
 static let pretend: CGFloat? = {
  let args = CommandLine.arguments
  guard let index = args.firstIndex(of: "--menubar-room"), args.count > index + 1, let points = Double(args[index + 1]) else { return nil }
  return CGFloat(points)
 }()

 // The window of every menu bar item on every display, the pushed-away ones included. Coordinates start at the top left of the primary display.
 static func windows() -> [Window] {
  let level = Int(CGWindowLevelForKey(.statusWindow))
  let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
  return list.compactMap { entry in
   guard entry[kCGWindowLayer as String] as? Int == level, let box = entry[kCGWindowBounds as String] as? NSDictionary, let bounds = CGRect(dictionaryRepresentation: box) else { return nil }
   return Window(bounds: bounds, onScreen: entry[kCGWindowIsOnscreen as String] as? Bool ?? false)
  }
 }
 // A display in those same coordinates.
 @MainActor static func rect(of screen: NSScreen) -> CGRect {
  let height = NSScreen.screens.first?.frame.height ?? screen.frame.maxY
  return CGRect(x: screen.frame.minX, y: height - screen.frame.maxY, width: screen.frame.width, height: screen.frame.height)
 }
 @MainActor static func screens() -> [CGRect] { NSScreen.screens.map(rect(of:)) }
 @MainActor static var pointerScreen: NSScreen? {
  let pointer = NSEvent.mouseLocation
  return NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
 }

 // The window an item lives in, given the frame Accessibility reports for it. Apps report frames a few points narrower
 // or wider than the room macOS gives them, so the middle of the frame is what is looked up.
 static func window(at frame: CGRect, in windows: [Window]) -> Window? {
  windows.first { $0.bounds.width < MenuBarLayout.pushed / 4 && $0.bounds.minX <= frame.midX && frame.midX < $0.bounds.maxX && abs($0.bounds.midY - frame.midY) < 30 }
 }

 // The items macOS is leaving out for lack of room: in a display's row, not on screen, and to the left of everything that is.
 // A menu bar that is hidden altogether (a full-screen app) has nothing on screen and so nothing left out.
 static func crowded(_ windows: [Window], screens: [CGRect]) -> [Window] {
  let wide = MenuBarLayout.pushed / 4
  var result: [Window] = []
  for screen in screens {
   let row = windows.filter { abs($0.bounds.minY - screen.minY) < 2 && $0.bounds.height < 80 && $0.bounds.maxX > screen.minX && $0.bounds.minX < screen.maxX }
   // Whatever is beyond a pushed divider was hidden by Snapline, not left out by macOS.
   let wall = row.filter { $0.bounds.width >= wide }.map(\.bounds.minX).max() ?? -.infinity
   let items = row.filter { $0.bounds.width < wide && $0.bounds.minX >= wall }
   guard let firstShown = items.filter(\.onScreen).map(\.bounds.minX).min() else { continue }
   result += items.filter { !$0.onScreen && $0.bounds.minX < firstShown }
  }
  return result
 }

 // The room a display has for menu bar items. Next to a notch that is known exactly. Elsewhere the menus of the app in
 // front take an unknown part of it, which is why MenuBarManager also looks at the result after showing items.
 @MainActor static func available(on screen: NSScreen?) -> CGFloat {
  if let pretend { return pretend }
  guard let screen else { return .greatestFiniteMagnitude }
  if screen.safeAreaInsets.top > 0, let right = screen.auxiliaryTopRightArea { return right.width }
  return screen.frame.width
 }
 static func fits(_ widths: [CGFloat], chrome: CGFloat, room: CGFloat) -> Bool { widths.reduce(chrome, +) <= room }
}

// Lets the first click on the bar land on an icon even though Snapline is not the app in front.
final class FirstClickHost<Content: View>: NSHostingView<Content> {
 override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor final class MenuBarShelf: NSObject, ObservableObject, NSWindowDelegate {
 static let shared = MenuBarShelf()
 // Whether the always-hidden items are included.
 @Published private(set) var all = false
 @Published var selection: String?
 private(set) var panel: NSPanel?
 private var monitors: [Any] = []
 private var watching: AnyCancellable?
 private var dismissedAt = Date.distantPast
 // The top right corner the bar hangs from, and the stretch of the display it has to stay within.
 private var corner = NSPoint.zero, span: ClosedRange<CGFloat> = 0...0
 static let cell = NSSize(width: 32, height: 28), inset: CGFloat = 4, gap: CGFloat = 9

 var isOpen: Bool { panel != nil }
 var frame: NSRect? { panel?.frame }
 // A click on the arrow while the bar is open first dismisses the bar, like any click outside it, and then reaches the arrow.
 // This tells the arrow that the click has already done its work.
 var justDismissed: Bool { Date().timeIntervalSince(dismissedAt) < 0.4 }

 // Left to right as in the menu bar: always-hidden items, hidden items, then the visible ones macOS has left out.
 static func group(_ item: MenuBarItem) -> Int { item.crowded ? 2 : item.place == .alwaysHidden ? 0 : 1 }
 static func contents(_ items: [MenuBarItem], all: Bool) -> [MenuBarItem] {
  items.filter { $0.crowded || $0.place == .hidden || (all && $0.place == .alwaysHidden) }.sorted { (group($0), $0.frame.minX) < (group($1), $1.frame.minX) }
 }
 var shown: [MenuBarItem] { Self.contents(MenuBarFinder.shared.items, all: all) }
 static func size(for items: [MenuBarItem], limit: CGFloat) -> NSSize {
  let height = cell.height + inset * 2
  guard !items.isEmpty else { return NSSize(width: 150, height: height) }
  let gaps = zip(items, items.dropFirst()).filter { group($0) != group($1) }.count
  return NSSize(width: min(limit, CGFloat(items.count) * cell.width + CGFloat(gaps) * gap + inset * 2), height: height)
 }

 // `key` is false when the pointer opened the bar: it then leaves the keyboard with the app you are typing in.
 func open(all: Bool, key: Bool = true) {
  close()
  self.all = all
  selection = nil
  let panel = FinderPanel(contentRect: NSRect(x: 0, y: 0, width: 150, height: 36), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  panel.isReleasedWhenClosed = false; panel.level = .floating; panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
  panel.backgroundColor = .clear; panel.isOpaque = false; panel.hasShadow = true; panel.acceptsMouseMovedEvents = true
  panel.contentView = FirstClickHost(rootView: MenuBarShelfView(shelf: self, finder: MenuBarFinder.shared))
  panel.delegate = self
  // Under the menu bar of the display the pointer is on, ending below the arrow. With the arrow itself left out by macOS, at the right end.
  let pointer = NSEvent.mouseLocation
  let area = MenuBarRoom.pointerScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
  var right = area.maxX - 8
  if !MenuBarFinder.shared.arrowCrowded {
   if let arrow = MenuBarManager.shared.arrowFrame, arrow.maxX > area.minX, arrow.maxX < area.maxX { right = arrow.maxX }
   else if pointer.y >= area.maxY { right = pointer.x + 16 }
  }
  corner = NSPoint(x: right, y: area.maxY - 4)
  span = (area.minX + 8)...max(area.minX + 8, area.maxX - 8)
  self.panel = panel
  fit()
  watching = MenuBarFinder.shared.$items.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.fit() }
  // A click anywhere else puts the bar away, like a menu. One monitor sees clicks in other apps, the other clicks in Snapline's own windows.
  if let outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in MainActor.assumeIsolated { self?.close(dismissed: true) } }) { monitors.append(outside) }
  if let inside = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown], handler: { [weak self] event in
   let handled = MainActor.assumeIsolated { self?.handle(event) ?? false }
   return handled ? nil : event
  }) { monitors.append(inside) }
  if key { panel.makeKeyAndOrderFront(nil) } else { panel.orderFrontRegardless() }
  MenuBarFinder.shared.refresh()
 }
 func close(dismissed: Bool = false) {
  guard let panel else { return }
  monitors.forEach { NSEvent.removeMonitor($0) }; monitors = []
  watching = nil
  panel.delegate = nil; panel.orderOut(nil); self.panel = nil
  if dismissed { dismissedAt = Date() }
 }
 func windowDidResignKey(_ notification: Notification) { if !CommandLine.arguments.contains("--screenshot") { close(dismissed: true) } }

 // Keeps the right end where it is while the list of items comes in or changes.
 private func fit() {
  guard let panel else { return }
  let size = Self.size(for: shown, limit: max(150, span.upperBound - span.lowerBound))
  // Next to the notch the arrow can be closer to the left than the bar is long; the bar then slides right to stay whole.
  let x = min(max(span.lowerBound, corner.x - size.width), max(span.lowerBound, span.upperBound - size.width))
  panel.setFrame(NSRect(x: x, y: corner.y - size.height, width: size.width, height: size.height), display: true)
 }
 private func handle(_ event: NSEvent) -> Bool {
  guard let panel else { return false }
  if event.type != .keyDown { if event.window !== panel { close(dismissed: true) }; return false }
  guard event.window === panel else { return false }
  let list = shown
  switch event.keyCode {
  case 53: close()
  case 123, 124:
   guard !list.isEmpty else { return true }
   // The first press of either arrow starts at the end nearest the menu bar's own icons.
   guard let current = list.firstIndex(where: { $0.id == selection }) else { selection = list.last?.id; return true }
   selection = list[max(0, min(list.count - 1, current + (event.keyCode == 124 ? 1 : -1)))].id
  case 36, 76: if let item = list.first(where: { $0.id == selection }) { MenuBarFinder.shared.activate(item) }
  default: return false
  }
  return true
 }
}

// The bar: one icon per item. Always dark, like the other things Snapline floats over the screen.
struct MenuBarShelfView: View {
 @ObservedObject var shelf: MenuBarShelf
 @ObservedObject var finder: MenuBarFinder
 @State private var hovered: String?
 var body: some View {
  let items = shelf.shown
  Group {
   if items.isEmpty { Text(finder.scanning ? "Looking…" : "Nothing Hidden").font(.callout).foregroundStyle(.secondary) }
   else {
    ScrollView(.horizontal, showsIndicators: false) {
     HStack(spacing: 0) {
      ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
       if index > 0, MenuBarShelf.group(item) != MenuBarShelf.group(items[index - 1]) { Rectangle().fill(Color.white.opacity(0.22)).frame(width: 1, height: 16).frame(width: MenuBarShelf.gap) }
       cell(item)
      }
     }.padding(.horizontal, MenuBarShelf.inset)
    }
   }
  }
  .frame(maxWidth: .infinity, maxHeight: .infinity)
  .background(BlurBackdrop(radius: 10)).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
  .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
  .preferredColorScheme(.dark)
 }
 func cell(_ item: MenuBarItem) -> some View {
  let selected = item.id == shelf.selection, name = item.detail.isEmpty ? item.name : item.name + ": " + item.detail
  return Button { finder.activate(item) } label: {
   Group {
    if let icon = item.icon { Image(nsImage: icon).resizable().interpolation(.high) } else { Image(systemName: item.symbol ?? "menubar.rectangle").font(.system(size: 14)).foregroundStyle(Color.white.opacity(0.9)) }
   }.frame(width: 18, height: 18)
    .frame(width: MenuBarShelf.cell.width - 2, height: MenuBarShelf.cell.height)
    .background(selected ? Color.accentColor : item.id == hovered ? Color.white.opacity(0.16) : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    .frame(width: MenuBarShelf.cell.width).contentShape(Rectangle())
  }.buttonStyle(.plain)
   .onHover { inside in if inside { hovered = item.id } else if hovered == item.id { hovered = nil } }
   .help(name + (item.crowded ? " (does not fit in the menu bar)" : ""))
   .accessibilityLabel(name)
 }
}
