import SwiftUI

extension Studio {
 func toggleFocusMode() {
  guard let sidebar = (editorWindow?.contentViewController as? NSSplitViewController)?.splitViewItems.first else { return }
  if focusMode {
   sidebar.isCollapsed = sidebarWasCollapsed
   focusMode = false
  } else {
   sidebarWasCollapsed = sidebar.isCollapsed
   sidebar.isCollapsed = true
   focusMode = true
  }
 }
 func nudge(_ code: UInt16, step: CGFloat) {
  guard let mark = activeMark, let size = image?.size else { return }
  let delta = CGSize(width:code == 123 ? -step : code == 124 ? step : 0,
                     height:code == 126 ? -step : code == 125 ? step : 0)
  let moved = MarkGeometry(mark:mark,image:size).moved(by:delta)
  guard (0...1).contains(moved.start.x), (0...1).contains(moved.start.y) else { return }
  commit(marks.replacingMark(with:moved))
 }
}

struct EditorViewport: View {
 @ObservedObject var s: Studio
 @GestureState private var pinch: CGFloat = 1
 var body: some View {
  GeometryReader { proxy in
   if let image = s.image {
    let canvas = image.size
    let fit = min(proxy.size.width / max(canvas.width,1),proxy.size.height / max(canvas.height,1))
    let scale = min(8,max(0.01,(s.editorZoom ?? fit) * pinch))
    ScrollView([.horizontal,.vertical]) {
     MarkupCanvas(s:s)
      .frame(width:canvas.width * scale,height:canvas.height * scale)
      .overlay(alignment:.topLeading) {
       if let id = s.selected, !s.search.isEmpty, let r = s.historySearch.region(id,query:s.search) {
        SearchMatch(rect:r,size:CGSize(width:image.size.width*scale,height:image.size.height*scale)).id(id)
       }
      }
      .frame(minWidth:proxy.size.width,minHeight:proxy.size.height)
    }
    .simultaneousGesture(MagnificationGesture().updating($pinch) { value,state,_ in state = value }
     .onEnded { s.editorZoom = min(8,max(0.01,(s.editorZoom ?? fit) * $0)) })
    .overlay(alignment:.topTrailing) {
     HStack(spacing:8) {
      Button { s.editorZoom = max(0.01,scale/1.25) } label: { Image(systemName:"minus.magnifyingglass") }.help("Zoom out (⌘−)")
      Menu(s.editorZoom == nil ? "Fit" : "\(Int((scale*100).rounded()))%") {
       Button("Fit to Window") { s.editorZoom = nil }.keyboardShortcut("0")
       ForEach([25,50,100,150,200,400],id:\.self) { value in
        Button("\(value)%") { s.editorZoom = CGFloat(value)/100 }
       }
      }.fixedSize()
      Button { s.editorZoom = min(8,scale*1.25) } label: { Image(systemName:"plus.magnifyingglass") }.help("Zoom in (⌘+)")
      Divider().frame(height:14)
      Button { s.toggleFocusMode() } label: { Image(systemName:s.focusMode ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") }
       .help(s.focusMode ? "Leave Focus (Esc)" : "Focus on Capture")
     }.buttonStyle(.borderless).padding(.horizontal,10).padding(.vertical,6)
      .background(.regularMaterial,in:RoundedRectangle(cornerRadius:8)).offset(y:-32)
     .background(Group {
      Button("") { s.editorZoom = 1 }.keyboardShortcut("1")
      Button("") { s.editorZoom = min(8,scale*1.25) }.keyboardShortcut("=")
      Button("") { s.editorZoom = max(0.01,scale/1.25) }.keyboardShortcut("-")
      Button("") { s.editorZoom = nil }.keyboardShortcut("0")
     }.hidden())
    }
   }
  }
 }
}

extension Studio {
 func duplicateMark() {
  guard let mark = activeMark, let size = image?.size else { return }
  let geometry = MarkGeometry(mark:mark,image:size)
  let delta = CGSize(width:geometry.bounds.maxX + 14 < size.width ? 14 : -14,
                     height:geometry.bounds.maxY + 14 < size.height ? 14 : -14)
  let moved = geometry.moved(by:delta)
  let number = marks.filter { $0.tool == "number.circle" }.count + 1
  var copy = Mark(tool:moved.tool,start:moved.start,end:moved.end,
                  text:moved.tool == "number.circle" ? String(number) : moved.text,
                  points:moved.points,tint:moved.tint,width:moved.width,note:moved.note,counterDiameter:moved.counterDiameter)
  copy.calloutZoom = mark.calloutZoom; copy.feedback = mark.feedback; copy.proposal = mark.proposal
  commit(marks + [copy]); selectedMark = copy.id
 }
}
