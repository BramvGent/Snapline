import SwiftUI
import AppKit
import ApplicationServices

// Settings: a window of its own, with the categories across the top the way macOS settings windows have always had them.
// It opens whenever `Studio.settings` becomes true and sets it back to false when it is closed, so everything that used
// to open the old sheet still works unchanged.

enum SettingsTab: String, CaseIterable {
 case general, capture, menubar, shortcuts
 var title: String { switch self { case .general: return "General"; case .capture: return "Capture"; case .menubar: return "Menu Bar"; case .shortcuts: return "Shortcuts" } }
 var symbol: String { switch self { case .general: return "gearshape"; case .capture: return "camera.viewfinder"; case .menubar: return "menubar.rectangle"; case .shortcuts: return "keyboard" } }
}

// The tab bar is the window's toolbar. Each pane has its own natural height, and the window follows it, growing downward from the title bar.
final class SettingsTabs: NSTabViewController {
 override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
  super.tabView(tabView, didSelect: tabViewItem)
  fit(animated: view.window?.isVisible == true)
  // A pane shown for the first time only knows its real height after its first layout, so the fit is repeated once it has had one.
  DispatchQueue.main.async { [weak self] in self?.fit(animated: false) }
  UserDefaults.standard.set(selectedTabViewItemIndex, forKey: "settingsTab")
 }
 override func preferredContentSizeDidChange(for viewController: NSViewController) {
  super.preferredContentSizeDidChange(for: viewController)
  if tabViewItems.indices.contains(selectedTabViewItemIndex), tabViewItems[selectedTabViewItemIndex].viewController === viewController { fit(animated: view.window?.isVisible == true) }
 }
 func fit(animated: Bool) {
  guard let window = view.window, tabViewItems.indices.contains(selectedTabViewItemIndex), let pane = tabViewItems[selectedTabViewItemIndex].view else { return }
  let wanted = window.frameRect(forContentRect: NSRect(origin: .zero, size: pane.fittingSize)).size
  var frame = window.frame
  frame.origin.y += frame.height - wanted.height
  frame.size = wanted
  window.setFrame(frame, display: true, animate: animated)
 }
}

@MainActor final class SettingsWindow: NSObject, NSWindowDelegate {
 static let shared = SettingsWindow()
 private var window: NSWindow?
 private var tabs: SettingsTabs?
 var isKey: Bool { window?.isKeyWindow == true }
 // For --screenshot.
 var visibleWindow: NSWindow? { window?.isVisible == true ? window : nil }

 private func build() -> NSWindow {
  let tabs = SettingsTabs()
  tabs.tabStyle = .toolbar
  for tab in SettingsTab.allCases {
   let pane = NSHostingController(rootView: SettingsPane(tab: tab, s: Studio.shared))
   // Reports when a setting adds or removes a row, so the window can follow (preferredContentSizeDidChange below).
   pane.sizingOptions = [.preferredContentSize]
   // The tab controller names the window after the open pane.
   pane.title = tab.title
   let item = NSTabViewItem(viewController: pane)
   item.label = tab.title
   item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: tab.title)
   tabs.addTabViewItem(item)
  }
  let saved = UserDefaults.standard.integer(forKey: "settingsTab")
  if tabs.tabViewItems.indices.contains(saved) { tabs.selectedTabViewItemIndex = saved }
  let window = NSWindow(contentViewController: tabs)
  window.styleMask = [.titled, .closable, .miniaturizable]
  window.toolbarStyle = .preference
  window.isReleasedWhenClosed = false
  window.delegate = self
  self.tabs = tabs; self.window = window
  tabs.fit(animated: false)
  window.center()
  return window
 }
 func select(_ tab: SettingsTab) {
  _ = window ?? build()
  if let index = SettingsTab.allCases.firstIndex(of: tab) { tabs?.selectedTabViewItemIndex = index }
 }
 // Follows Studio.settings.
 func sync(open: Bool) {
  if open {
   let window = self.window ?? build()
   if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(window.frame) }) { window.center() }
   NSApp.unhide(nil)
   if window.isMiniaturized { window.deminiaturize(nil) }
   window.makeKeyAndOrderFront(nil)
   NSApp.activate(ignoringOtherApps: true)
  } else if window?.isVisible == true { window?.orderOut(nil) }
 }
 func windowWillClose(_ notification: Notification) { if Studio.shared.settings { Studio.shared.settings = false } }
}

struct SettingsPane: View {
 let tab: SettingsTab
 @ObservedObject var s: Studio
 var body: some View {
  Form {
   switch tab {
   case .general: GeneralSettings()
   case .capture: capture
   case .menubar: MenuBarSettings()
   case .shortcuts: shortcuts
   }
  }.formStyle(.grouped).frame(width: 560).fixedSize(horizontal: false, vertical: true)
 }

 @ViewBuilder var capture: some View {
  Section {
   Picker("Capture Mode", selection: $s.settingsMode) { Text("Area").tag("Area"); Text("Window").tag("Window"); Text("Screen").tag("Fullscreen") }.pickerStyle(.segmented).labelsHidden()
   Picker("After Capture", selection: s.modeBinding(\.destination)) { Text("Quick Markup").tag("Markup"); Text("Show Thumbnail").tag("Thumbnail"); Text("Open Editor").tag("Editor"); Text("Keep Working").tag("Quiet") }
   Picker("Timer", selection: s.modeBinding(\.delay)) { Text("None").tag(0); Text("3 Seconds").tag(3); Text("5 Seconds").tag(5); Text("10 Seconds").tag(10) }
   Toggle("Copy to Clipboard", isOn: s.modeBinding(\.copyAutomatically))
   Toggle("Show Pointer", isOn: s.modeBinding(\.includeCursor))
   if s.settingsMode == "Window" { Toggle("Include Window Shadow", isOn: s.modeBinding(\.windowShadow)) }
  } header: { Text("Capture Mode") } footer: {
   footnote((s.settingsMode == "Area" ? "Drag to select an area. Escape cancels without changing the clipboard." : s.settingsMode == "Window" ? "Click a window to capture it. Escape cancels." : "Captures the main display after the timer.") + " The original is copied; copy again in the editor to include annotations.")
  }
  Section {
   Picker("Position", selection: $s.workflow.corner) { ForEach(["Bottom right", "Bottom left", "Top right", "Top left"], id: \.self) { Text($0.capitalized).tag($0) } }
   Picker("Dismiss After", selection: $s.workflow.duration) { Text("4 Seconds").tag(4); Text("8 Seconds").tag(8); Text("15 Seconds").tag(15); Text("Never").tag(0) }
   Picker("Size", selection: $s.workflow.thumbnailWidth) { Text("Small").tag(220); Text("Medium").tag(280); Text("Large").tag(360) }
   Toggle("Play Sound", isOn: $s.workflow.sound)
  } header: { Text("Floating Thumbnail") } footer: { footnote("Applies to every capture mode.") }
  Section { Button("Reset Capture Settings") { s.workflow = CaptureWorkflow() } }
 }

 @ViewBuilder var shortcuts: some View {
  Section {
   ForEach(CaptureShortcut.actions.filter { MenuBarManager.available || $0 != "MenuBar" }, id: \.self) { action in
    let title = CaptureShortcut.title(action), on = s.recording == action
    LabeledContent(title) {
     Button { s.recording = action; s.shortcutMessage = "Press a combination for \(title). Escape cancels." + (!CaptureShortcut.required.contains(action) ? " Delete removes it." : "") } label: { Text(on ? "Type Shortcut" : s.shortcuts[action]?.label ?? "Record Shortcut").monospacedDigit().frame(minWidth: 96) }
      .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.accentColor, lineWidth: on ? 2 : 0))
    }
   }
  } header: { Text("In Every App") } footer: { footnote("These work even when Snapline is in the background. " + s.shortcutMessage) }
  Section("In the Editor") {
   ForEach([("Open Image", "⌘O"), ("Paste Image", "⌘V"), ("Add to Stack in Quick Markup", "⇧Return"), ("Save", "⌘S"), ("Undo", "⌘Z"), ("Redo", "⇧⌘Z"), ("Settings", "⌘,")], id: \.0) { label, key in LabeledContent(label) { Shortcut(text: key) } }
  }
  Section { Button("Restore Default Shortcuts") { if s.updateShortcuts(CaptureShortcut.defaults) { s.recording = nil; s.shortcutMessage = "Default shortcuts restored." } } }
 }
}

// Opening at login, and the two permissions Snapline can use, with where each stands.
struct GeneralSettings: View {
 @ObservedObject private var studio = Studio.shared
 @State private var confirmClear = false
 @State private var confirmUntilQuit = false
 @State private var atLogin = MenuBarManager.shared.opensAtLogin
 @State private var loginProblem: String?
 @State private var screenRecording = CGPreflightScreenCaptureAccess()
 @State private var accessibility = AXIsProcessTrusted()
 var body: some View {
  Section {
   Toggle("Open Snapline at Login", isOn: Binding(get: { atLogin }, set: { on in loginProblem = MenuBarManager.shared.setOpensAtLogin(on); atLogin = MenuBarManager.shared.opensAtLogin }))
  } header: { Text("Startup") } footer: { footnote(["Started at login, Snapline goes straight to the menu bar without opening a window.", loginProblem].compactMap { $0 }.joined(separator: " ")) }
  Section {
   Picker("Keep Captures", selection: Binding(get:{ studio.historyRetention },set:{ retention in
    if retention == .untilQuit && studio.historyRetention != .untilQuit { confirmUntilQuit = true }
    else { studio.setHistoryRetention(retention) }
   })) {
    ForEach(HistoryRetention.allCases,id:\.self) { Text($0.rawValue).tag($0) }
   }
   Button("Clear History…") { confirmClear = true }
    .alert("Clear Capture History?",isPresented:$confirmClear) {
     Button("Clear History",role:.destructive) { studio.clearHistory() }
     Button("Cancel",role:.cancel) {}
    } message: { Text("This removes all captures and annotations from Snapline history. Exported PNGs stay where you saved them.") }
  } header: { Text("Capture History") } footer: {
   footnote("History includes original images and editable annotations. Until Quit keeps new captures in memory.")
  }
  .alert("Switch to Until Quit?",isPresented:$confirmUntilQuit) {
   Button("Clear History and Switch",role:.destructive) { studio.setHistoryRetention(.untilQuit) }
   Button("Cancel",role:.cancel) {}
  } message: { Text("This clears existing capture history. New captures are kept in memory until you quit. Exported PNGs stay where you saved them.") }
  Section {
   permission("Screen Recording", allowed: screenRecording) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!) }
   permission("Accessibility", allowed: accessibility) {
    // The first time, macOS has to be asked to list Snapline before its switch exists in System Settings.
    if !accessibility { _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) }
    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
   }
  } header: { Text("Permissions") } footer: {
   footnote("Screen Recording is needed to capture; after turning it on, quit and reopen Snapline. Accessibility enables automatic stack pasting and Find a Menu Bar Item. Without it, you can copy the stack and paste it manually.")
  }
  // Coming back from System Settings is when these change.
  .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
   screenRecording = CGPreflightScreenCaptureAccess(); accessibility = AXIsProcessTrusted(); atLogin = MenuBarManager.shared.opensAtLogin
  }
 }
 func permission(_ name: String, allowed: Bool, open: @escaping () -> Void) -> some View {
  LabeledContent(name) {
   HStack(spacing: 10) {
    Text(allowed ? "Allowed" : "Not Allowed").foregroundStyle(.secondary)
    Button("Open Settings…", action: open)
   }
  }
 }
}
