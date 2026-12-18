import AppKit

// The parent retains a separate Studio until dismissal. It never adopts the
// draft's shots, undo history, frozen display, recognition results or previews.
extension Studio {
 func finishPrivate(review: Bool) {
  guard isPrivate, let panel = markup, NSApp.modalWindow == nil else { return }
  if review {
   guard let result = flattened() else { return }
   let alert = NSAlert()
   alert.messageText = "Copy this image and discard the private original?"
   alert.informativeText = "Check that every sensitive detail is covered. Only this flattened image goes to the clipboard. Nothing enters Snapline history."
   let preview = NSImageView(frame:NSRect(x:0,y:0,width:440,height:270))
   preview.imageScaling = .scaleProportionallyUpOrDown
   preview.image = result
   alert.accessoryView = preview
   alert.addButton(withTitle:"Copy Image")
   alert.addButton(withTitle:"Keep Editing").keyEquivalent = "\u{1b}"
   alert.window.level = NSWindow.Level(rawValue:panel.level.rawValue + 1)
   guard alert.runModal() == .alertFirstButtonReturn else { return }
   let board = NSPasteboard.general, stamp = board.changeCount
   guard let png = Studio.pngData(result), board.changeCount == stamp else { privateCopyError(panel); return }
   board.clearContents()
   guard board.setData(png,forType:.png) else { privateCopyError(panel); return }
  }
  elements.reset()
  dismissMarkup()
  selected = nil; selectedMark = nil; shots = []; marks = []; undoStates = []; redoMarks = []
  numberDraft.text = ""; textDraft = ""; resetRenderCaches()
  let restore = markupRestore
  markupRestore = nil
  restore?()
 }

 private func privateCopyError(_ panel: NSPanel) {
  let alert = NSAlert()
  alert.messageText = "The image couldn’t be copied."
  alert.informativeText = "Your private draft is still open. Review it and try again."
  alert.window.level = NSWindow.Level(rawValue:panel.level.rawValue + 1)
  alert.runModal()
 }
}
