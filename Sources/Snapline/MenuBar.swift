import SwiftUI
import AppKit
import ServiceManagement

// Hiding menu bar items, the way Hidden Bar and Bartender's basic mode do it.
//
// Snapline adds three small items of its own to the menu bar: an arrow, a divider and (optionally) a second divider.
// macOS lays menu bar items out from the right edge, so making the divider enormously wide pushes everything to its
// left off the screen. That is the whole trick: no permissions, no private API, nothing done to other apps' items.
//
//   always hidden  ┊  hidden  |  ‹  always visible ... Control Center, clock
//                  ^          ^  ^
//        second divider  divider arrow
//
// You choose what is hidden by holding Command and dragging icons, or the dividers, left and right.
// The one way this can go wrong is the arrow ending up to the left of a divider: pushing would then take the arrow
// with it and leave nothing to click. Every push is checked against the real positions first (MenuBarLayout), and a
// second check afterwards brings everything back if the arrow is not on screen anyway.

// Where the hidden items appear when you ask for them: in the menu bar itself, or in the bar under it (MenuBarShelf.swift).
enum MenuBarShow: String, Codable, CaseIterable, Identifiable {
 case menuBar, shelf, automatic
 var id: String { rawValue }
 var title: String { switch self { case .menuBar: return "In the Menu Bar"; case .shelf: return "In a Bar Below It"; case .automatic: return "In a Bar When They Do Not Fit" } }
}

struct MenuBarPreferences: Codable, Equatable {
 var enabled = true
 var autoHide = false
 var delay = 10
 var alwaysHidden = false
 var dividers = true
 var hover = false
 var show = MenuBarShow.automatic
 init() {}
 // Every key is optional when reading, so preferences saved by an older build keep working when a setting is added.
 init(from decoder: Decoder) throws {
  let saved = try decoder.container(keyedBy: CodingKeys.self), fresh = MenuBarPreferences()
  enabled = try saved.decodeIfPresent(Bool.self, forKey: .enabled) ?? fresh.enabled
  autoHide = try saved.decodeIfPresent(Bool.self, forKey: .autoHide) ?? fresh.autoHide
  delay = try saved.decodeIfPresent(Int.self, forKey: .delay) ?? fresh.delay
  alwaysHidden = try saved.decodeIfPresent(Bool.self, forKey: .alwaysHidden) ?? fresh.alwaysHidden
  dividers = try saved.decodeIfPresent(Bool.self, forKey: .dividers) ?? fresh.dividers
  hover = try saved.decodeIfPresent(Bool.self, forKey: .hover) ?? fresh.hover
  // A choice this build does not know (saved by a newer one) falls back to the default as well.
  show = ((try? saved.decodeIfPresent(MenuBarShow.self, forKey: .show)) ?? nil) ?? fresh.show
 }
}

// hidden: only the items right of the arrow. shown: the hidden section too. all: the always-hidden section as well.
enum MenuBarReveal: String { case hidden, shown, all }

// Where the three items sit, as the position of each one's trailing edge along the menu bar (larger is further right
// in a left-to-right layout). Nil while an item has no place yet. Only the order matters: items never overlap, so an
// item that is left of another has the smaller trailing edge whether or not a divider is currently pushed wide.
struct MenuBarLayout: Equatable {
 var arrow: CGFloat?
 var divider: CGFloat?
 var alwaysHidden: CGFloat?
 static let pushed: CGFloat = 10_000
 var canCollapse: Bool { if let arrow, let divider { return divider < arrow }; return false }
 var canHideAlways: Bool { if canCollapse, let divider, let alwaysHidden { return alwaysHidden < divider }; return false }
 // The widths to give the two dividers, and the state that results: a request that would hide the arrow falls back to showing.
 func lengths(for request: MenuBarReveal, normal: CGFloat) -> (reveal: MenuBarReveal, divider: CGFloat, alwaysHidden: CGFloat) {
  switch request {
  case .hidden where canCollapse: return (.hidden, Self.pushed, normal)
  case .all: return (.all, normal, normal)
  default: return (.shown, normal, canHideAlways ? Self.pushed : normal)
  }
 }
}

// The gap macOS leaves between menu bar icons. This is a setting of macOS itself that System Settings has no control for,
// so it affects every app, not only Snapline. Each app reads it when it starts.
enum MenuBarSpacing: String, CaseIterable, Identifiable {
 case standard = "Default", small = "Small", tiny = "Tiny"
 var id: String { rawValue }
 // Points between icons, and the padding of the highlight behind a clicked icon. Nil leaves both to macOS (16 points between icons).
 var values: (spacing: Int, padding: Int)? { switch self { case .standard: return nil; case .small: return (10, 6); case .tiny: return (6, 4) } }
 // Nil when the Mac has values that are none of the three, set by hand or by another app.
 static func matching(spacing: Int?, padding: Int?) -> MenuBarSpacing? { allCases.first { $0.values?.spacing == spacing && $0.values?.padding == padding } }
 private static let spacingKey = "NSStatusItemSpacing" as CFString, paddingKey = "NSStatusItemSelectionPadding" as CFString
 private static func read(_ key: CFString) -> Int? { CFPreferencesCopyValue(key, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost) as? Int }
 static var current: MenuBarSpacing? { matching(spacing: read(spacingKey), padding: read(paddingKey)) }
 func apply() {
  CFPreferencesSetValue(Self.spacingKey, values.map { $0.spacing as CFNumber }, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
  CFPreferencesSetValue(Self.paddingKey, values.map { $0.padding as CFNumber }, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
  CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
 }
}

@MainActor final class MenuBarManager: NSObject, ObservableObject {
 static let shared = MenuBarManager()
 // Off for now: since macOS 27.2 a divider wider than the free room no longer pushes its neighbours away. macOS caps the
 // width at 5,000 points, parks the divider at the left end and lays the other items out as if it were not there, so
 // nothing is hidden. While this is false Snapline adds no arrow or dividers; the saved layout and settings are kept.
 // `--menubar-check` still runs the real thing, to see whether a fix or a macOS update brings it back.
 static let available = false
 @Published var preferences = MenuBarPreferences() { didSet { guard preferences != oldValue else { return }; save(); if live { rebuild() } } }
 @Published private(set) var reveal: MenuBarReveal = .shown
 // Shown in Settings when something needs your attention, such as a divider in the wrong place.
 @Published private(set) var notice: String?

 // The names macOS files each item's position under, so the layout survives a restart.
 static let arrowName = "snapline_arrow", dividerName = "snapline_divider", alwaysHiddenName = "snapline_always_hidden"
 static let positionPrefix = "NSStatusItem Preferred Position "
 static let wrongOrder = "Snapline can only hide items while the divider is to the left of the arrow. Hold Command and drag the divider there."
 private var arrow: NSStatusItem?, divider: NSStatusItem?, alwaysHidden: NSStatusItem?
 private var live = false
 private var hideTimer: DispatchWorkItem?
 private var guardTimer: DispatchWorkItem?
 private var popover: NSPopover?
 private var hoverMonitors: [Any] = []
 private var hoverTimer: DispatchWorkItem?
 private var pointerWasInMenuBar = false
 private var roomTimer: DispatchWorkItem?
 private var itemsTimer: DispatchWorkItem?
 // True while the items are showing only for the moment: the pointer came up to the menu bar, or the finder opened a hidden item.
 // A click on the arrow or the shortcut clears it, and the items then stay until you hide them.
 private var temporary = false
 private let defaults = UserDefaults.standard
 private var rightToLeft: Bool { NSApp.userInterfaceLayoutDirection == .rightToLeft }
 var isHidden: Bool { reveal == .hidden }

 override init() {
  super.init()
  if let data = defaults.data(forKey: "menuBar"), let saved = try? JSONDecoder().decode(MenuBarPreferences.self, from: data) { preferences = saved }
  if defaults.bool(forKey: "menuBarCollapsed") { reveal = .hidden }
 }
 private func save() { if let data = try? JSONEncoder().encode(preferences) { defaults.set(data, forKey: "menuBar") } }

 // Called once at launch, never in the headless modes (--self-test, --screenshot), which must not touch the real menu bar.
 func start(check: Bool = false) {
  guard Self.available || check, !live else { return }
  live = true
  NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
   Task { @MainActor [weak self] in self?.settle() }
  }
  // The bar's list of items is kept ready, so it can open at once and so the room they need is known before they are shown.
  for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
   NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
    Task { @MainActor [weak self] in self?.refreshItems(after: 3) }
   }
  }
  rebuild()
 }
 // Only when the bar can come into play: otherwise other apps are not asked anything until you open the finder.
 private func refreshItems(after seconds: Double = 1) {
  itemsTimer?.cancel(); itemsTimer = nil
  guard preferences.enabled, preferences.show != .menuBar, AXIsProcessTrusted() else { return }
  let work = DispatchWorkItem { MenuBarFinder.shared.refresh() }
  itemsTimer = work
  DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
 }

 // MARK: Items

 private func make(_ name: String) -> NSStatusItem {
  let item = NSStatusBar.system.statusItem(withLength: 12)
  item.autosaveName = name
  return item
 }
 // Removing a status item also makes macOS forget where it was. The position is put back, so turning the feature on again restores your layout.
 private func remove(_ item: NSStatusItem?) {
  guard let item else { return }
  let key = Self.positionPrefix + (item.autosaveName ?? "")
  let position = defaults.object(forKey: key)
  NSStatusBar.system.removeStatusItem(item)
  if let position { defaults.set(position, forKey: key) }
 }
 // Brings the menu bar in line with the preferences: creates or removes the items, then applies the hidden or shown state.
 private func rebuild() {
  watchPointer(preferences.enabled && preferences.hover)
  guard preferences.enabled else {
   hideTimer?.cancel(); guardTimer?.cancel(); roomTimer?.cancel(); itemsTimer?.cancel(); popover?.close(); MenuBarShelf.shared.close()
   remove(alwaysHidden); remove(divider); remove(arrow)
   alwaysHidden = nil; divider = nil; arrow = nil; notice = nil
   return
  }
  var created = false
  // Created right to left: a new item appears at the left end of the bar, so the arrow starts out to the right of its divider.
  if arrow == nil {
   let item = make(Self.arrowName)
   item.length = 24
   item.button?.target = self
   item.button?.action = #selector(arrowClicked(_:))
   item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
   arrow = item; created = true
  }
  if divider == nil { divider = make(Self.dividerName); created = true }
  if preferences.alwaysHidden, alwaysHidden == nil { alwaysHidden = make(Self.alwaysHiddenName); created = true }
  if !preferences.alwaysHidden, let item = alwaysHidden { remove(item); alwaysHidden = nil }
  refreshButtons()
  // A new item has no place in the menu bar until macOS has laid it out, so nothing is pushed before then.
  if created { settle() } else { apply() }
 }
 // Waits for macOS to place the items, then applies the state. At login the menu bar can take a moment, so this retries briefly.
 private func settle(attempt: Int = 0) {
  DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
   guard let self, self.arrow != nil else { return }
   let now = self.layout()
   if (now.arrow == nil || now.divider == nil) && attempt < 10 { self.settle(attempt: attempt + 1) } else { self.apply() }
  }
 }

 // MARK: Layout

 private func frame(_ item: NSStatusItem?) -> NSRect? {
  guard let frame = item?.button?.window?.frame, frame.width > 0 else { return nil }
  return frame
 }
 private func edge(_ item: NSStatusItem?) -> CGFloat? { frame(item).map { rightToLeft ? -$0.minX : $0.maxX } }
 func layout() -> MenuBarLayout { MenuBarLayout(arrow: edge(arrow), divider: edge(divider), alwaysHidden: edge(alwaysHidden)) }
 // Horizontal only: with the menu bar hidden (a full-screen app) the arrow is above the screen, which is fine.
 private var arrowOnScreen: Bool? {
  guard let frame = frame(arrow) else { return nil }
  return NSScreen.screens.contains { frame.maxX > $0.frame.minX && frame.minX < $0.frame.maxX }
 }

 private var normal: CGFloat { preferences.dividers ? 12 : 6 }
 // The room Snapline's own items take while nothing is pushed: the arrow and the divider, and the second divider when everything shows.
 // macOS adds its icon spacing to each item's length; the arrow's window says how much that is right now.
 func chromeWidth(all: Bool) -> CGFloat {
  let spacing = frame(arrow).map { max(0, $0.width - 24) } ?? 16
  return 24 + spacing + normal + spacing + (all && alwaysHidden != nil ? normal + spacing : 0)
 }

 private func apply() {
  guard let divider else { return }
  let result = layout().lengths(for: reveal, normal: normal)
  // Push before un-pushing, so items that should stay hidden never slide into view for a frame.
  let changes: [(NSStatusItem?, CGFloat)] = [(divider, result.divider), (alwaysHidden, result.alwaysHidden)]
  for (item, length) in changes.sorted(by: { $0.1 > $1.1 }) { if let item, item.length != length { item.length = length } }
  if reveal != result.reveal { reveal = result.reveal }
  defaults.set(reveal == .hidden, forKey: "menuBarCollapsed")
  if reveal == .hidden { notice = nil }
  refreshButtons()
  scheduleHide()
  scheduleGuard()
  refreshItems()
 }

 private func refreshButtons() {
  let hidden = reveal == .hidden
  if let button = arrow?.button {
   // The arrow points the way the items will move: toward the hidden side to reveal them, back to tuck them away.
   let description = hidden ? "Show hidden menu bar items" : "Hide menu bar items"
   let image = NSImage(systemSymbolName: hidden != rightToLeft ? "chevron.left" : "chevron.right", accessibilityDescription: description)?
    .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
   image?.isTemplate = true
   button.image = image
   button.toolTip = description + (preferences.alwaysHidden ? ". Option-click to show everything." : "")
  }
  // A pushed divider is thousands of points wide and off screen; it gets no drawing.
  // The finder recognises the dividers by these names.
  divider?.button?.setAccessibilityLabel(MenuBarScanner.dividerLabel)
  alwaysHidden?.button?.setAccessibilityLabel(MenuBarScanner.alwaysHiddenLabel)
  if let item = divider { item.button?.image = preferences.dividers && item.length < MenuBarLayout.pushed ? Self.line(dashed: false) : nil; item.button?.toolTip = "Items to the left of this divider can be hidden. Hold Command and drag to move it." }
  if let item = alwaysHidden { item.button?.image = item.length < MenuBarLayout.pushed ? Self.line(dashed: true) : nil; item.button?.toolTip = "Items to the left of this divider stay hidden until you Option-click the arrow." }
 }
 static func line(dashed: Bool) -> NSImage {
  let image = NSImage(size: NSSize(width: 6, height: 16), flipped: false) { rect in
   let path = NSBezierPath()
   path.move(to: NSPoint(x: rect.midX, y: 2)); path.line(to: NSPoint(x: rect.midX, y: 14))
   path.lineWidth = 1
   if dashed { path.setLineDash([2, 2], count: 2, phase: 0) }
   NSColor.black.withAlphaComponent(0.5).setStroke()
   path.stroke()
   return true
  }
  image.isTemplate = true
  return image
 }

 // MARK: Actions

 private func set(_ next: MenuBarReveal) { roomTimer?.cancel(); roomTimer = nil; reveal = next; apply() }
 func toggle() {
  guard preferences.enabled, arrow != nil else { return }
  popover?.close()
  temporary = false
  let shelf = MenuBarShelf.shared
  if shelf.isOpen || shelf.justDismissed { shelf.close(); return }
  if reveal == .hidden { show(all: false); return }
  set(.hidden)
  if reveal != .hidden { notice = Self.wrongOrder; explain(Self.wrongOrder) }
 }
 // The always-hidden section as well (Option-click on the arrow). A second time puts it away again.
 private func toggleAll() {
  popover?.close()
  temporary = false
  let shelf = MenuBarShelf.shared
  if shelf.isOpen || shelf.justDismissed { let had = shelf.all; shelf.close(); if !had { shelf.open(all: true) } }
  else if reveal == .all { set(.shown) }
  else { show(all: true) }
 }

 // MARK: The menu bar or the bar under it

 // Whether the hidden items go in the bar. The bar lists them through Accessibility, so without that permission it is always the menu bar.
 private func usesShelf(all: Bool) -> Bool {
  guard AXIsProcessTrusted() else { return false }
  switch preferences.show {
  case .menuBar: return false
  case .shelf: return true
  case .automatic: return !MenuBarFinder.shared.fits(all: all, chrome: chromeWidth(all: all), room: MenuBarRoom.available(on: MenuBarRoom.pointerScreen))
  }
 }
 private func show(all: Bool, key: Bool = true) {
  if usesShelf(all: all) {
   // Whatever is showing in the menu bar goes back first, so each item is in one place only.
   if reveal != .hidden { set(.hidden) }
   MenuBarShelf.shared.open(all: all, key: key)
   return
  }
  set(all ? .all : .shown)
  checkRoom(key: key)
 }
 // The room next to a notch is known beforehand; the room next to an app's menus is not. So after showing items in the
 // menu bar under "automatic", this looks whether macOS left any of them out, and if so uses the bar after all.
 private func checkRoom(key: Bool) {
  roomTimer?.cancel(); roomTimer = nil
  guard preferences.show == .automatic, reveal != .hidden, AXIsProcessTrusted(), let screen = MenuBarRoom.pointerScreen.map(MenuBarRoom.rect(of:)) else { return }
  let work = DispatchWorkItem { [weak self] in
   guard let self, self.reveal != .hidden, !MenuBarRoom.crowded(MenuBarRoom.windows(), screens: [screen]).isEmpty else { return }
   let all = self.reveal == .all
   self.set(.hidden)
   if self.reveal == .hidden { MenuBarShelf.shared.open(all: all, key: key) }
  }
  roomTimer = work
  DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
 }
 // For the finder (MenuBarItems.swift): show a hidden item long enough to use it, then hide again once its menu has closed.
 func revealTemporarily(all: Bool) { guard preferences.enabled, arrow != nil else { return }; temporary = true; set(all ? .all : .shown) }
 func hideWhenFree() { if temporary { hideAfterHover(1.5) } }
 var arrowFrame: NSRect? { frame(arrow) }

 @objc private func arrowClicked(_ sender: Any?) {
  let event = NSApp.currentEvent
  if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true { showMenu() }
  else if event?.modifierFlags.contains(.option) == true, preferences.alwaysHidden { toggleAll() }
  else { toggle() }
 }
 private func showMenu() {
  guard let arrow else { return }
  let menu = NSMenu()
  func add(_ title: String, _ action: Selector) { let item = NSMenuItem(title: title, action: action, keyEquivalent: ""); item.target = self; menu.addItem(item) }
  // The bar goes away for a click outside it, this one included, so the menu describes the menu bar alone.
  MenuBarShelf.shared.close()
  add(reveal == .hidden ? "Show Hidden Items" : "Hide Items", #selector(menuToggle))
  if preferences.alwaysHidden { add(reveal == .all ? "Hide Always-Hidden Items" : "Show Always-Hidden Items", #selector(menuShowAll)) }
  add("Find a Menu Bar Item…", #selector(menuFind))
  menu.addItem(.separator())
  add("Menu Bar Settings…", #selector(menuSettings))
  // A status item with a menu opens it on every click, so the menu is attached only for this one.
  arrow.menu = menu
  arrow.button?.performClick(nil)
  arrow.menu = nil
 }
 @objc private func menuToggle() { toggle() }
 @objc private func menuShowAll() { toggleAll() }
 @objc private func menuSettings() { Studio.shared.showSettings(.menubar) }
 @objc private func menuFind() { MenuBarFinder.shared.open() }

 private func explain(_ text: String) {
  guard let button = arrow?.button else { return }
  let bubble = NSPopover()
  bubble.behavior = .transient
  bubble.contentViewController = NSHostingController(rootView: Text(text).font(.callout).fixedSize(horizontal: false, vertical: true).padding(14).frame(width: 280))
  bubble.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
  popover = bubble
 }

 // MARK: Hiding again, and the safety net

 private var pointerInMenuBar: Bool {
  let pointer = NSEvent.mouseLocation
  guard let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }) else { return false }
  return pointer.y >= screen.frame.maxY - NSStatusBar.system.thickness - 4
 }
 // A menu (or a popover at menu level) is open somewhere. Checked through the window list, which needs no permission for this.
 private var menuOpen: Bool {
  let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
  let level = Int(CGWindowLevelForKey(.popUpMenuWindow))
  return windows.contains { $0[kCGWindowLayer as String] as? Int == level }
 }
 // The bar under the menu bar counts as part of it for the pointer, with the few points between the two.
 private var pointerAtBar: Bool {
  pointerInMenuBar || MenuBarShelf.shared.frame.map { NSMouseInRect(NSEvent.mouseLocation, $0.insetBy(dx: -8, dy: -8), false) } == true
 }
 // You may be reading the menu bar, using a menu or dragging an icon: not the moment to move things.
 private var busy: Bool { pointerAtBar || NSEvent.pressedMouseButtons != 0 || menuOpen }

 // Showing on hover: the pointer resting in the menu bar reveals the hidden items, and leaving it hides them again.
 private func watchPointer(_ on: Bool) {
  if !on {
   hoverMonitors.forEach { NSEvent.removeMonitor($0) }; hoverMonitors = []
   hoverTimer?.cancel(); hoverTimer = nil; temporary = false; pointerWasInMenuBar = false
   return
  }
  guard hoverMonitors.isEmpty else { return }
  // Mouse movement needs no permission to watch. One monitor sees it while another app is in front, the other while Snapline is.
  if let global = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] _ in MainActor.assumeIsolated { self?.pointerMoved() } }) { hoverMonitors.append(global) }
  if let local = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] event in MainActor.assumeIsolated { self?.pointerMoved() }; return event }) { hoverMonitors.append(local) }
 }
 private func pointerMoved() {
  let inside = pointerAtBar
  guard inside != pointerWasInMenuBar else { return }
  pointerWasInMenuBar = inside
  hoverTimer?.cancel(); hoverTimer = nil
  if inside {
   // A short rest, so the items do not jump out when the pointer only brushes the top of the screen or a window is being dragged there.
   guard reveal == .hidden, !MenuBarShelf.shared.isOpen, NSEvent.pressedMouseButtons == 0 else { return }
   hoverAfter(0.25) { bar in
    guard bar.pointerInMenuBar, bar.reveal == .hidden, !MenuBarShelf.shared.isOpen, NSEvent.pressedMouseButtons == 0 else { return }
    bar.temporary = true
    bar.show(all: false, key: false)
   }
  } else if temporary { hideAfterHover(0.8) }
 }
 private func hoverAfter(_ seconds: Double, _ action: @escaping (MenuBarManager) -> Void) {
  let work = DispatchWorkItem { [weak self] in if let self { action(self) } }
  hoverTimer = work
  DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
 }
 private func hideAfterHover(_ seconds: Double) {
  hoverAfter(seconds) { bar in
   guard bar.temporary else { return }
   // Already put away some other way, such as a click outside the bar.
   guard bar.reveal != .hidden || MenuBarShelf.shared.isOpen else { bar.temporary = false; return }
   // The pointer back in the menu bar, or a menu you opened from one of the revealed icons, keeps them in place.
   if bar.busy { bar.hideAfterHover(0.5); return }
   bar.temporary = false
   MenuBarShelf.shared.close()
   if bar.reveal != .hidden { bar.set(.hidden) }
  }
 }

 private func scheduleHide(after seconds: Double? = nil) {
  hideTimer?.cancel(); hideTimer = nil
  guard preferences.autoHide, reveal != .hidden else { return }
  let work = DispatchWorkItem { [weak self] in
   guard let self, self.preferences.autoHide, self.reveal != .hidden else { return }
   if self.busy { self.scheduleHide(after: 1); return }
   self.set(.hidden)
  }
  hideTimer = work
  DispatchQueue.main.asyncAfter(deadline: .now() + (seconds ?? Double(preferences.delay)), execute: work)
 }
 // If the arrow itself is off screen after a push, something is not where the layout said it was. Bring everything back.
 private func scheduleGuard() {
  guardTimer?.cancel(); guardTimer = nil
  guard divider?.length == MenuBarLayout.pushed || alwaysHidden?.length == MenuBarLayout.pushed else { return }
  let work = DispatchWorkItem { [weak self] in
   guard let self, self.arrowOnScreen == false else { return }
   self.notice = "Snapline brought the menu bar items back because its arrow had been pushed off screen. " + Self.wrongOrder
   self.set(.all)
  }
  guardTimer = work
  DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
 }

 // MARK: Open at login

 var opensAtLogin: Bool { SMAppService.mainApp.status == .enabled }
 // Returns what went wrong, if anything.
 func setOpensAtLogin(_ on: Bool) -> String? {
  do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; return nil }
  catch { return "Could not change the login item: \(error.localizedDescription) Snapline has to be in the Applications folder for this." }
 }

 // MARK: `--menubar-check`
 // Runs the real thing against the live menu bar for a few seconds and prints where everything ended up in each state:
 // the way to find out whether a macOS update has changed how the menu bar lays items out. Your items flicker while it runs.
 func runCheck() {
  guard preferences.enabled else { print("Hide Menu Bar Items is turned off in Settings, so there is nothing to check."); exit(0) }
  start(check: true)
  let before = reveal
  var failures = 0
  func visibleItems() -> Int {
   let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
   return windows.filter { window in
    guard window[kCGWindowLayer as String] as? Int == 25, let bounds = window[kCGWindowBounds as String] as? [String: CGFloat], let x = bounds["X"], let width = bounds["Width"] else { return false }
    return width < MenuBarLayout.pushed / 2 && NSScreen.screens.contains { x + width > $0.frame.minX && x < $0.frame.maxX }
   }.count
  }
  func describe(_ item: NSStatusItem?) -> String { guard let item else { return "none" }; return frame(item).map { "x \(Int($0.minX)) to \(Int($0.maxX))" } ?? "no window" }
  func report(_ label: String, expect: MenuBarReveal?) {
   let now = layout()
   print("\(label): state \(reveal.rawValue), arrow \(describe(arrow)), divider \(describe(divider)), always-hidden \(describe(alwaysHidden)), can hide \(now.canCollapse), can hide always \(now.canHideAlways), arrow on screen \(arrowOnScreen.map(String.init) ?? "unknown"), menu bar items on screen \(visibleItems())")
   if arrowOnScreen != true { failures += 1; print("FAIL: the arrow is not on screen") }
   if let expect, expect != reveal { failures += 1; print("FAIL: expected \(expect.rawValue)") }
  }
  let steps: [(String, MenuBarReveal?, MenuBarReveal?)] = [("At launch", nil, nil), ("Everything shown", .all, .all), ("Hidden", .hidden, .hidden), ("Shown", .shown, .shown), ("Hidden again", .hidden, .hidden), ("Restored", before, nil)]
  for (index, step) in steps.enumerated() {
   DispatchQueue.main.asyncAfter(deadline: .now() + 1.5 + Double(index) * 1.2) {
    if let request = step.1 { self.set(request) }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { report(step.0, expect: step.2) }
   }
  }
  func finish() {
   for name in [Self.arrowName, Self.dividerName, Self.alwaysHiddenName] { print("saved position \(name): \(self.defaults.object(forKey: Self.positionPrefix + name) ?? "none")") }
   print(failures == 0 ? "PASS: menu bar items hide and come back, and the arrow stays on screen" : "FAIL: \(failures) problem(s)")
   fflush(stdout)
   exit(failures == 0 ? 0 : 1)
  }
  DispatchQueue.main.asyncAfter(deadline: .now() + 1.5 + Double(steps.count) * 1.2 + 0.5) {
   // The bar, and what it depends on: the window list marking the items macOS leaves out, and each item being matched to its window.
   let screen = MenuBarRoom.pointerScreen, room = MenuBarRoom.available(on: screen), windows = MenuBarRoom.windows()
   print("Room: \(Int(room)) points on \(screen?.localizedName ?? "the screen")\(screen.map { $0.safeAreaInsets.top > 0 } == true ? " (next to the notch)" : ""), \(windows.count) item windows, \(MenuBarRoom.crowded(windows, screens: MenuBarRoom.screens()).count) left out by macOS for lack of room")
   guard AXIsProcessTrusted() else { print("Bar: not checked, it needs the Accessibility permission"); finish(); return }
   MenuBarFinder.shared.refresh {
    let items = MenuBarFinder.shared.items, unmatched = items.filter { MenuBarRoom.window(at: $0.frame, in: MenuBarRoom.windows()) == nil }.count
    MenuBarShelf.shared.open(all: true, key: false)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
     let shelf = MenuBarShelf.shared, chrome = self.chromeWidth(all: false)
     print("Bar: \(shelf.shown.count) of \(items.count) items in it, \(shelf.frame.map { "\(Int($0.width)) wide at x \(Int($0.minX))" } ?? "not open"), \(unmatched) items without a window, hidden items fit in the menu bar \(MenuBarFinder.shared.fits(all: false, chrome: chrome, room: room)) (they need \(Int(items.filter { $0.place != .alwaysHidden }.reduce(chrome) { $0 + $1.width })))")
     if !shelf.isOpen { failures += 1; print("FAIL: the bar did not open") }
     if unmatched > 0 { failures += 1; print("FAIL: items could not be matched to their windows") }
     shelf.close()
     finish()
    }
   }
  }
 }
}

// The Menu Bar tab of Settings.
struct MenuBarSettings: View {
 @ObservedObject var bar = MenuBarManager.shared
 @ObservedObject var finder = MenuBarFinder.shared
 @State private var trusted = AXIsProcessTrusted()
 @State private var spacing = MenuBarSpacing.current
 @State private var spacingChanged = false
 var body: some View {
  if MenuBarManager.available { hiding } else {
   Section { LabeledContent("Hide Menu Bar Items") { Text("Not Available").foregroundStyle(.secondary) } } header: { Text("Hidden Items") } footer: {
    footnote("Hiding menu bar items is turned off in this version: macOS 27.2 changed how the menu bar lays out its icons, and the arrow could no longer hide them. Your arrangement and settings are kept for when it returns.")
   }
  }
  Section {
   Picker("Spacing", selection: Binding(get: { spacing }, set: { choice in if let choice, choice != spacing { choice.apply(); spacing = MenuBarSpacing.current; spacingChanged = true } })) {
    ForEach(MenuBarSpacing.allCases) { Text($0.rawValue).tag(Optional($0)) }
    if spacing == nil { Text("Custom").tag(MenuBarSpacing?.none) }
   }
  } header: { Text("Icons") } footer: {
   footnote("The gap between all icons in the menu bar, for every app." + (spacingChanged ? " The new spacing shows in each app the next time it opens. Log out and back in to apply it everywhere." : ""))
  }
  Section {
   LabeledContent("Find a Menu Bar Item") { Button("Open…") { MenuBarFinder.shared.open() } }
  } header: { Text("Search") } footer: {
   footnote("Lists every menu bar item, hidden ones included, and opens the one you pick. Give it a shortcut in the Shortcuts tab.")
  }
 }
 @ViewBuilder private var hiding: some View {
  Section {
   Toggle("Hide Menu Bar Items", isOn: $bar.preferences.enabled)
   if bar.preferences.enabled {
    Toggle("Hide Again Automatically", isOn: $bar.preferences.autoHide)
    if bar.preferences.autoHide { Picker("Hide After", selection: $bar.preferences.delay) { Text("5 Seconds").tag(5); Text("10 Seconds").tag(10); Text("15 Seconds").tag(15); Text("30 Seconds").tag(30); Text("1 Minute").tag(60) } }
    Toggle("Show When the Pointer Is in the Menu Bar", isOn: $bar.preferences.hover)
    Toggle("Always-Hidden Section", isOn: $bar.preferences.alwaysHidden)
    Toggle("Show Dividers", isOn: $bar.preferences.dividers)
   }
  } header: { Text("Hidden Items") } footer: {
   footnote([bar.preferences.enabled ? "Click the arrow in the menu bar to hide or show the items to the left of the divider. Hold Command and drag an icon, or the divider, to choose what is hidden." + (bar.preferences.alwaysHidden ? " Items left of the dashed divider only appear when you Option-click the arrow." : "") : "Adds an arrow to the menu bar that tucks away the icons you rarely need.", bar.notice].compactMap { $0 }.joined(separator: " "))
  }
  if bar.preferences.enabled {
   Section {
    Picker("Show Hidden Items", selection: $bar.preferences.show) { ForEach(MenuBarShow.allCases) { Text($0.title).tag($0) } }
    if bar.preferences.show != .menuBar, !trusted { LabeledContent("The Bar Needs Accessibility") { Button("Allow…") { finder.requestAccess() } } }
   } header: { Text("Notch and Crowded Menu Bars") } footer: {
    footnote([Self.explanation(bar.preferences.show), bar.preferences.show != .menuBar && !trusted ? "Until Snapline has the Accessibility permission, the items show in the menu bar." : nil, Self.leftOut(finder.items.filter(\.crowded).count, arrow: finder.arrowCrowded)].compactMap { $0 }.joined(separator: " "))
   }
   // Coming back from System Settings is when the permission changes; the list of items says what does not fit right now.
   .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in trusted = AXIsProcessTrusted(); finder.refresh() }
   .onAppear { trusted = AXIsProcessTrusted(); finder.refresh() }
  }
 }
 static func explanation(_ show: MenuBarShow) -> String {
  switch show {
  case .menuBar: return "macOS leaves out the icons that do not fit next to the notch of a MacBook, or next to a long row of menus. Hidden items shown in the menu bar can end up there."
  case .shelf: return "The hidden items appear in a bar under the menu bar, and the menu bar itself stays as it is. Click an icon in the bar to open it."
  case .automatic: return "The hidden items appear in the menu bar while it has room for them, and in a bar under it when it does not: next to the notch of a MacBook, or next to a long row of menus."
  }
 }
 // What macOS is leaving out at the moment, if anything.
 static func leftOut(_ count: Int, arrow: Bool) -> String? {
  guard count > 0 || arrow else { return nil }
  let icons = count == 1 ? "1 icon does" : "\(count) icons do"
  return (count > 0 ? "Right now \(icons) not fit in the menu bar; the bar and Find a Menu Bar Item list what is missing." : "") + (arrow ? (count > 0 ? " " : "") + "Snapline's arrow is one of the things that do not fit. Use a shortcut or the viewfinder menu, or make room by dragging icons to the left of the divider." : "")
 }
}
