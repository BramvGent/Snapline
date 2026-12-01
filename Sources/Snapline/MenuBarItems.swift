import SwiftUI
import AppKit
import ApplicationServices

// Finding a menu bar item by name and opening it from the keyboard, including the ones that are hidden.
//
// Unlike hiding (MenuBar.swift), this needs the Accessibility permission: it is the only supported way to ask other
// apps which items they have in the menu bar and to press one for you. Since macOS 26 the item windows all belong to
// Control Center, so the window list no longer says whose icon is whose; Accessibility still does.
// Nothing is moved: a hidden item is opened by showing the hidden section for as long as its menu is open.

struct MenuBarItem: Identifiable {
 enum Place: Int { case hidden, alwaysHidden, visible }
 let id: String
 let pid: pid_t
 var name: String
 var detail: String
 var symbol: String?
 var icon: NSImage?
 var frame: CGRect
 var place: Place = .visible
 // The room it takes in the menu bar, and whether macOS is leaving it out because there is none (behind the notch, or under a long menu).
 var width: CGFloat = 0
 var crowded = false
 let element: AXUIElement
}

enum MenuBarScanner {
 // settled: running long enough that not having menu bar items now means it will not have them a moment from now either.
 struct App { let pid: pid_t; let name: String; let bundle: String; let own: Bool; var settled = true }
 // The items found, and the left edges of Snapline's two dividers as seen in the same pass. Everything is measured by
 // Accessibility at one moment, so the positions compare directly whichever display the menu bar is on.
 // barless: the apps that have nothing in the menu bar, so the next pass can leave them alone. arrowCrowded: Snapline's own arrow is one of the items macOS is leaving out.
 struct Result { var items: [MenuBarItem] = []; var divider: CGFloat?; var alwaysHidden: CGFloat?; var barless: Set<pid_t> = []; var arrowCrowded = false }
 // What the dividers call themselves to Accessibility (set in MenuBar.swift), so they can be told apart here.
 static let dividerLabel = "Snapline divider", alwaysHiddenLabel = "Snapline always-hidden divider"
 // The system's own items all come from Control Center, so its app icon says nothing. These are drawn as symbols instead.
 static let systemSymbols = ["com.apple.menuextra.sound": "speaker.wave.2", "com.apple.menuextra.battery": "battery.75percent", "com.apple.menuextra.clock": "clock", "com.apple.menuextra.controlcenter": "switch.2", "com.apple.menuextra.now-playing": "play.circle", "com.apple.menuextra.wifi": "wifi", "com.apple.menuextra.bluetooth": "dot.radiowaves.left.and.right", "com.apple.menuextra.focusmode": "moon", "com.apple.menuextra.display": "display", "com.apple.menuextra.spotlight": "magnifyingglass"]

 private static func value(_ element: AXUIElement, _ name: String, error: inout AXError) -> AnyObject? {
  var result: AnyObject?
  error = AXUIElementCopyAttributeValue(element, name as CFString, &result)
  return error == .success ? result : nil
 }
 private static func value(_ element: AXUIElement, _ name: String) -> AnyObject? { var error = AXError.success; return value(element, name, error: &error) }
 private static func text(_ element: AXUIElement, _ name: String) -> String { (value(element, name) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
 static func frame(_ element: AXUIElement) -> CGRect? {
  guard let position = value(element, kAXPositionAttribute as String), let size = value(element, kAXSizeAttribute as String), CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
  var origin = CGPoint.zero, extent = CGSize.zero
  guard AXValueGetValue(position as! AXValue, .cgPoint, &origin), AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
  return CGRect(origin: origin, size: extent)
 }
 // What to call an item: the app for an ordinary app, the item's own description for the system's.
 static func label(app: String, system: Bool, description: String, title: String) -> (name: String, detail: String) {
  let said = !description.isEmpty ? description : title
  if system { return (said.isEmpty ? app : said, "macOS") }
  return (app, said == app ? "" : said)
 }

 // Asks every running app for the items it has in the menu bar. Apps are asked in parallel, and one that does not answer
 // is given up on quickly, so a hung app cannot hold the list up. Safe to call off the main thread.
 // `screens` are the displays in the window list's coordinates (MenuBarRoom.screens), for telling which items macOS is leaving out.
 static func scan(_ apps: [App], screens: [CGRect] = []) -> Result {
  AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.25)
  var found = [[MenuBarItem]](repeating: [], count: apps.count)
  var result = Result()
  var arrow: CGRect?
  let lock = NSLock()
  DispatchQueue.concurrentPerform(iterations: apps.count) { index in
   let app = apps[index]
   var error = AXError.success
   guard let bar = value(AXUIElementCreateApplication(app.pid), "AXExtrasMenuBar", error: &error), CFGetTypeID(bar) == AXUIElementGetTypeID() else {
    // An app that is merely busy (cannotComplete) is asked again next time; one that has no menu bar items is not.
    if error != .cannotComplete, app.settled { lock.lock(); result.barless.insert(app.pid); lock.unlock() }
    return
   }
   guard let children = value(bar as! AXUIElement, kAXChildrenAttribute as String) as? [AXUIElement] else { return }
   var items: [MenuBarItem] = []
   for (number, child) in children.enumerated() {
    // Control Center lists every module it could show; the ones not in the menu bar have no size.
    guard let frame = frame(child), frame.width > 0 else { continue }
    let description = text(child, kAXDescriptionAttribute as String), identifier = text(child, kAXIdentifierAttribute as String)
    // Of Snapline's own items only the viewfinder is something to find. The dividers say where the hidden sections begin.
    // A divider is never an item, whichever copy of Snapline it belongs to.
    if description == dividerLabel || description == alwaysHiddenLabel {
     if app.own { lock.lock(); if description == dividerLabel { result.divider = frame.minX } else { result.alwaysHidden = frame.minX }; lock.unlock() }
     continue
    }
    if app.own, description != "Snapline" { lock.lock(); arrow = frame; lock.unlock(); continue }
    let system = app.bundle == "com.apple.controlcenter" || app.bundle == "com.apple.systemuiserver"
    let label = label(app: app.name, system: system, description: description, title: text(child, kAXTitleAttribute as String))
    items.append(MenuBarItem(id: "\(app.pid)-\(number)", pid: app.pid, name: label.name, detail: label.detail, symbol: system ? systemSymbols[identifier] ?? "menubar.rectangle" : nil, frame: frame, element: child))
   }
   lock.lock(); found[index] = items; lock.unlock()
  }
  result.items = found.flatMap { $0 }
  let windows = MenuBarRoom.windows(), crowded = MenuBarRoom.crowded(windows, screens: screens)
  for index in result.items.indices {
   let frame = result.items[index].frame
   result.items[index].place = place(frame, divider: result.divider, alwaysHidden: result.alwaysHidden)
   // Apps report their items a little narrower or wider than the room macOS gives them; the window is what counts.
   let window = MenuBarRoom.window(at: frame, in: windows)
   result.items[index].width = window?.bounds.width ?? frame.width + 8
   result.items[index].crowded = window.map(crowded.contains) ?? false
  }
  result.arrowCrowded = arrow.flatMap { MenuBarRoom.window(at: $0, in: windows) }.map(crowded.contains) ?? false
  return result
 }
 // Which side of Snapline's dividers an item is on.
 static func place(_ frame: CGRect, divider: CGFloat?, alwaysHidden: CGFloat?) -> MenuBarItem.Place {
  if let alwaysHidden, frame.midX < alwaysHidden { return .alwaysHidden }
  if let divider, frame.midX < divider { return .hidden }
  return .visible
 }
}

final class FinderPanel: NSPanel { override var canBecomeKey: Bool { true } }

@MainActor final class MenuBarFinder: NSObject, ObservableObject, NSWindowDelegate {
 static let shared = MenuBarFinder()
 @Published private(set) var items: [MenuBarItem] = []
 @Published var query = "" { didSet { selection = shown.first?.id } }
 @Published var selection: String?
 @Published private(set) var trusted = AXIsProcessTrusted()
 @Published private(set) var scanning = false
 // Snapline's own arrow is behind the notch or under a menu. Said in Settings, since the arrow cannot say it itself.
 @Published private(set) var arrowCrowded = false
 private(set) var panel: NSPanel?
 private var barless: Set<pid_t> = [], barlessSince = Date.distantPast
 private var waiting: [() -> Void] = []
 private var keys: Any?
 static let size = NSSize(width: 340, height: 400)

 // Hidden items first, since those are the ones you cannot simply click; within each group left to right as in the menu bar.
 var shown: [MenuBarItem] {
  let words = query.lowercased().split(separator: " ")
  return items.filter { item in let text = (item.name + " " + item.detail).lowercased(); return words.allSatisfy { text.contains($0) } }
   .sorted { ($0.crowded ? 0 : $0.place.rawValue, $0.frame.minX) < ($1.crowded ? 0 : $1.place.rawValue, $1.frame.minX) }
 }
 // Whether the menu bar has room for the hidden items next to everything already in it. `chrome` is the room Snapline's own arrow and dividers take.
 // With nothing listed yet the answer is yes: the items are tried in the menu bar, and MenuBarManager looks afterwards whether they all made it.
 func fits(all: Bool, chrome: CGFloat, room: CGFloat) -> Bool {
  items.isEmpty || MenuBarRoom.fits(items.filter { all || $0.place != .alwaysHidden }.map(\.width), chrome: chrome, room: room)
 }

 func toggle() { if panel == nil { open() } else { close() } }
 func open() {
  close()
  trusted = AXIsProcessTrusted()
  query = ""
  let panel = FinderPanel(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  panel.isReleasedWhenClosed = false; panel.level = .floating; panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
  panel.backgroundColor = .clear; panel.isOpaque = false; panel.hasShadow = true
  panel.contentView = NSHostingView(rootView: MenuBarFinderView(finder: self))
  panel.delegate = self
  // Under the menu bar, hanging from the arrow when there is one, on the screen the pointer is on.
  let pointer = NSEvent.mouseLocation
  let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }) ?? NSScreen.main
  let area = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
  var right = area.maxX - 8
  if let arrow = MenuBarManager.shared.arrowFrame, arrow.maxX > area.minX + Self.size.width, arrow.maxX < area.maxX { right = min(right, arrow.maxX) }
  panel.setFrameOrigin(NSPoint(x: right - Self.size.width, y: area.maxY - Self.size.height - 6))
  self.panel = panel
  keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
   let handled = MainActor.assumeIsolated { self?.key(event.keyCode, in: event.window) ?? false }
   return handled ? nil : event
  }
  panel.makeKeyAndOrderFront(nil)
  refresh()
 }
 func close() {
  if let keys { NSEvent.removeMonitor(keys) }; keys = nil
  panel?.delegate = nil; panel?.orderOut(nil); panel = nil
 }
 // Clicking anywhere else dismisses it, like a menu. The picture taken by --screenshot needs it to stay.
 func windowDidResignKey(_ notification: Notification) { if !CommandLine.arguments.contains("--screenshot") { close() } }
 private func key(_ code: UInt16, in window: NSWindow?) -> Bool {
  guard let panel, window === panel else { return false }
  switch code {
  case 53: close()
  case 125, 126:
   let list = shown
   guard !list.isEmpty else { return true }
   let current = list.firstIndex { $0.id == selection } ?? -1
   selection = list[max(0, min(list.count - 1, current + (code == 125 ? 1 : -1)))].id
  case 36, 76: if let item = shown.first(where: { $0.id == selection }) ?? shown.first { activate(item) }
  default: return false
  }
  return true
 }

 // macOS shows its own prompt and adds Snapline to the list in System Settings; the switch there still has to be turned on by hand.
 func requestAccess() {
  _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
  NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
  close()
 }

 func refresh(then done: (() -> Void)? = nil) {
  trusted = AXIsProcessTrusted()
  guard trusted else { done?(); return }
  if let done { waiting.append(done) }
  guard !scanning else { return }
  scanning = true
  let own = ProcessInfo.processInfo.processIdentifier, now = Date()
  // Most apps have nothing in the menu bar. Once known, they are left alone for two minutes, which makes the passes in between quick.
  if now.timeIntervalSince(barlessSince) > 120 { barless = []; barlessSince = now }
  // The pictures for --screenshot are taken by a copy that has no arrow of its own; it goes by the dividers of the Snapline that is installed.
  let borrowed = CommandLine.arguments.contains("--demo")
  let apps = NSWorkspace.shared.runningApplications.filter { !barless.contains($0.processIdentifier) }.map {
   MenuBarScanner.App(pid: $0.processIdentifier, name: $0.localizedName ?? "", bundle: $0.bundleIdentifier ?? "", own: $0.processIdentifier == own || (borrowed && $0.bundleIdentifier == "com.bramvgent.snapline"), settled: now.timeIntervalSince($0.launchDate ?? .distantPast) > 30)
  }
  let screens = MenuBarRoom.screens()
  DispatchQueue.global(qos: .userInitiated).async {
   let result = MenuBarScanner.scan(apps, screens: screens)
   var found = result.items
   DispatchQueue.main.async {
    for index in found.indices where found[index].symbol == nil { found[index].icon = NSRunningApplication(processIdentifier: found[index].pid)?.icon }
    self.items = found
    self.arrowCrowded = result.arrowCrowded
    self.barless.formUnion(result.barless)
    self.scanning = false
    if self.shown.first(where: { $0.id == self.selection }) == nil { self.selection = self.shown.first?.id }
    let callbacks = self.waiting
    self.waiting = []
    callbacks.forEach { $0() }
   }
  }
 }

 // Opens the item's menu, the way a click on it would. A hidden item is brought into view first and tucked away again when its menu closes.
 // An item macOS has left out for lack of room needs no moving: pressed, its menu opens where the icon would have been.
 func activate(_ item: MenuBarItem) {
  close()
  MenuBarShelf.shared.close()
  let bar = MenuBarManager.shared
  let reveal = (item.place == .hidden && bar.reveal == .hidden) || (item.place == .alwaysHidden && bar.reveal != .all)
  if reveal { bar.revealTemporarily(all: item.place == .alwaysHidden) }
  let element = item.element
  // The menu bar needs a moment to slide the item into place; pressing earlier opens the menu off screen.
  DispatchQueue.main.asyncAfter(deadline: .now() + (reveal ? 0.45 : 0.05)) {
   // Off the main thread: some apps do not answer until their menu has closed again.
   DispatchQueue.global(qos: .userInitiated).async {
    AXUIElementPerformAction(element, kAXPressAction as CFString)
    DispatchQueue.main.async { if reveal { bar.hideWhenFree() } }
   }
  }
 }

 // MARK: `--menubar-items`
 // Prints what the finder would list. Like --menubar-check, it puts Snapline's arrow in the real menu bar for a moment.
 func runListing() {
  guard trusted else { print("Accessibility permission is needed to list menu bar items. Turn it on for whatever is running this (the terminal, or Snapline) in System Settings > Privacy & Security > Accessibility."); exit(1) }
  MenuBarManager.shared.start()
  DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
   let began = Date()
   self.refresh {
    for item in self.shown { print("\(item.crowded ? "does not fit" : "\(item.place)") | \(item.name)\(item.detail.isEmpty ? "" : " (\(item.detail.prefix(40)))") | x \(Int(item.frame.minX)), takes \(Int(item.width))") }
    print(String(format: "%d items in %.2f seconds", self.items.count, Date().timeIntervalSince(began)))
    // A second pass skips the apps that turned out to have nothing in the menu bar; this is the speed the bar gets.
    let again = Date()
    self.refresh {
     let screen = NSScreen.main, room = MenuBarRoom.available(on: screen), chrome = MenuBarManager.shared.chromeWidth(all: false)
     print(String(format: "again in %.2f seconds", Date().timeIntervalSince(again)))
     print("room on \(screen?.localizedName ?? "the screen"): \(Int(room)), needed with the hidden items shown: \(Int(self.items.filter { $0.place != .alwaysHidden }.reduce(chrome) { $0 + $1.width })), fits \(self.fits(all: false, chrome: chrome, room: room)), arrow left out \(self.arrowCrowded)")
     fflush(stdout)
     exit(self.items.isEmpty ? 1 : 0)
    }
   }
  }
 }
}

// The panel: a search field over the list of items. Always dark, like the other things Snapline floats over the screen.
struct MenuBarFinderView: View {
 @ObservedObject var finder: MenuBarFinder
 @FocusState private var typing: Bool
 var body: some View {
  VStack(spacing: 0) {
   HStack(spacing: 8) {
    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
    TextField("Find a Menu Bar Item", text: $finder.query).textFieldStyle(.plain).focused($typing)
    if finder.scanning { ProgressView().controlSize(.small) }
   }.font(.system(size: 15)).padding(.horizontal, 14).frame(height: 44)
   Divider()
   if !finder.trusted { permission } else if finder.shown.isEmpty { Text(finder.scanning ? "Looking…" : finder.query.isEmpty ? "No menu bar items found" : "No results for “\(finder.query)”").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) } else { list }
  }
  .frame(width: MenuBarFinder.size.width, height: MenuBarFinder.size.height)
  .background(BlurBackdrop(radius: 12)).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
  .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
  .preferredColorScheme(.dark)
  .onAppear { typing = true }
 }
 var permission: some View {
  VStack(spacing: 10) {
   Image(systemName: "hand.raised").font(.system(size: 28, weight: .light)).foregroundStyle(.secondary)
   Text("Snapline needs the Accessibility permission to list the items in the menu bar and open one for you.").multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
   Text("Hiding and showing items works without it.").font(.callout).foregroundStyle(.secondary)
   Button("Open Accessibility Settings…") { finder.requestAccess() }.padding(.top, 4)
  }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
 }
 var list: some View {
  ScrollViewReader { scroll in
   ScrollView {
    LazyVStack(spacing: 1) { ForEach(finder.shown) { row($0).id($0.id) } }.padding(6)
   }.onChange(of: finder.selection) { id in if let id { scroll.scrollTo(id) } }
  }
 }
 func row(_ item: MenuBarItem) -> some View {
  let on = item.id == finder.selection
  return Button { finder.activate(item) } label: {
   HStack(spacing: 10) {
    Group {
     if let icon = item.icon { Image(nsImage: icon).resizable().interpolation(.high) } else { Image(systemName: item.symbol ?? "menubar.rectangle").font(.system(size: 14)).foregroundStyle(on ? Color.white : Color.secondary) }
    }.frame(width: 22, height: 22)
    Text(item.name).lineLimit(1)
    if !item.detail.isEmpty { Text(item.detail).foregroundStyle(on ? Color.white.opacity(0.75) : Color.secondary).lineLimit(1).truncationMode(.tail) }
    Spacer(minLength: 6)
    if item.crowded || item.place != .visible { Text(item.crowded ? "Does Not Fit" : item.place == .hidden ? "Hidden" : "Always Hidden").font(.caption).foregroundStyle(on ? Color.white.opacity(0.75) : Color.secondary).fixedSize() }
   }.padding(.horizontal, 8).frame(height: 32)
    .background(on ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous)).contentShape(Rectangle())
  }.buttonStyle(.plain).accessibilityLabel(item.name + (item.crowded ? ", does not fit in the menu bar" : item.place == .visible ? "" : ", hidden"))
 }
}
