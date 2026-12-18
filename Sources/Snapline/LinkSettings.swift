import SwiftUI

struct LinkSettings: View {
 @ObservedObject var s: Studio
 @State private var input = ""
 @State private var copiedFor: String?
 @State private var checking = false
 @State private var problem: String?
 private var reference: String? { LinkProject.projectID(input) }

 var body: some View {
  Section {
   if let id = s.linkReference {
    LabeledContent("Supabase Project",value:id).textSelection(.enabled)
    HStack {
     Link("Manage Files",destination:URL(string:"https://supabase.com/dashboard/project/\(id)/storage/buckets")!)
     Spacer()
     Button("Disconnect") {
      input = id
      s.linkReference = nil
      UserDefaults.standard.removeObject(forKey:"linkProject")
     }.disabled(s.linkDraft != nil)
    }
   } else {
    LabeledContent("1. Create your own Supabase project") {
     Link("Open Supabase",destination:URL(string:"https://supabase.com/dashboard/new")!)
    }
    VStack(alignment:.leading,spacing:6) {
     HStack {
      TextField("Project URL or ID",text:$input,prompt:Text("Paste your project’s dashboard URL"))
       .onChange(of:input) { _ in problem = nil }
      Button("Paste") {
       guard let text = NSPasteboard.general.string(forType:.string), let id = LinkProject.projectID(text) else {
        problem = "Open your project in Supabase and copy the URL from the address bar."
        return
       }
       input = id
       problem = nil
      }
     }
     if !input.isEmpty && reference == nil {
      footnote("Enter your project’s dashboard URL, project URL or 20-character ID.")
     } else {
      footnote("Use a dedicated project on the Free plan. You don’t need an API key.")
     }
    }
    VStack(alignment:.leading,spacing:6) {
     HStack {
      Text("2. Deploy the upload function")
      Spacer()
      Button(copiedFor != nil && copiedFor == reference ? "Copy Code Again" : "Copy Function Code",action:copyFunction)
       .disabled(reference == nil)
     }
     footnote("Copy the code, then open Edge Functions. Choose Deploy a new function → Via Editor. Replace the sample code, name the function snapline-upload and deploy it.")
     if let id = reference {
      Link("Open Edge Functions",destination:URL(string:"https://supabase.com/dashboard/project/\(id)/functions")!)
     }
    }
    VStack(alignment:.leading,spacing:6) {
     HStack {
      Text("3. Connect this Mac")
      Spacer()
      if checking { ProgressView().controlSize(.small) }
      Button("Connect",action:connect).disabled(reference == nil)
     }
     footnote("In Supabase, turn off Verify JWT for snapline-upload only and save. The function checks a key stored in macOS Keychain. Connect tests the key without uploading an image.")
    }
    if let problem { Text(problem).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true) }
   }
  } header: {
   HStack {
    Text("Upload to Link · Experimental")
    Spacer()
    Link("Setup Guide",destination:URL(string:"https://github.com/BramvGent/Snapline/blob/main/docs/user-guide.md#upload-to-link")!)
   }
  } footer: {
   if s.linkReference != nil {
    footnote("Choose Upload to Link in Quick Markup’s More menu or in the editor inspector. Only the PNG you confirm is uploaded. Disconnect hides these actions and keeps your key in Keychain. Existing links remain valid until they expire.")
   } else {
    footnote("Sharing is off. Once connected, you choose which PNGs to upload (up to 6 MB each). Anyone with the link can view the image for 24 hours. Later uploads remove files over 25 hours old.")
   }
  }.disabled(checking)
 }

 private func copyFunction() {
  guard let reference else { return }
  do {
   let source = try LinkProject.forSetup(reference).functionSource()
   s.clipboardRequest = UUID()
   let board = NSPasteboard.general
   board.clearContents()
   guard board.setString(source,forType:.string) else { problem = "Couldn’t copy the code. Try again."; return }
   copiedFor = reference
   problem = nil
  } catch { problem = error.localizedDescription }
 }

 private func connect() {
  guard let reference, !checking else { return }
  checking = true
  problem = nil
  Task { @MainActor in
   defer { checking = false }
   do {
    guard let project = try LinkProject.load(reference) else {
     problem = "Copy and deploy the function code from this Mac first."
     return
    }
    try await project.verify()
    UserDefaults.standard.set(reference,forKey:"linkProject")
    s.linkReference = reference
   } catch {
    problem = (error as? UploadError)?.errorDescription ?? "Couldn’t reach the project. Check its URL and your connection."
   }
  }
 }
}
