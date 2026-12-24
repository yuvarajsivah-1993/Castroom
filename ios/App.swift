import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct ImportFile: Transferable {
    let url:URL
    static func copy(_ source:URL)throws->Self {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        let target=dir.appendingPathComponent(source.lastPathComponent)
        try FileManager.default.copyItem(at:source,to:target)
        return Self(url:target)
    }
    static var transferRepresentation:some TransferRepresentation {
        FileRepresentation(importedContentType:.movie){try copy($0.file)}
        FileRepresentation(importedContentType:.image){try copy($0.file)}
    }
}

@main struct CastroomMobile: App {
    var body: some Scene {WindowGroup {Sender()}}
}
struct Sender: View {
    @State private var discovery=Discovery()
    @State private var address=""
    @State private var pin=""
    @State private var remember=false
    @State private var adaptive=true
    @State private var delay=6
    @State private var files=[URL]()
    @State private var photos=[PhotosPickerItem]()
    @State private var picker=false
    @State private var busy=false
    @State private var stream:Stream?
    @State private var status="Open Castroom on your TV. Keep this app open during playback."
    var body:some View {
        NavigationStack {
            Form {
                Section("TV on your Wi-Fi") {
                    TextField("TV address",text:$address).keyboardType(.decimalPad).environment(\.locale, Locale(identifier:"en_US"))
                    SecureField("Pairing code",text:$pin).keyboardType(.numberPad)
                    Toggle("Remember TV",isOn:$remember)
                    if remember {Button("Forget this address"){Pairing.forget(address);remember=false}}
                }.disabled(busy || stream != nil)
                Section("Media") {
                    PhotosPicker(selection:$photos,maxSelectionCount:100,matching:.any(of:[.images,.videos])){Label("Photos and videos",systemImage:"photo")}
                    Button("Choose from Files"){picker=true}
                    Toggle("Adaptive Wi-Fi",isOn:$adaptive)
                    Picker("Slide duration",selection:$delay){forEachDelay}
                    if !files.isEmpty {Button("Clear \(files.count) selected items",role:.destructive){replace([])}}
                }.disabled(busy || stream != nil)
                Section {
                    if busy {ProgressView()}
                    Text(status).font(.callout)
                    if let s=stream {
                        HStack {
                            ForEach(["PREV","STEP -10000","TOGGLE","STEP 10000","NEXT"],id:\.self){cmd in
                                Button {s.command(cmd)} label:{Image(systemName:["PREV":"backward.end","STEP -10000":"gobackward.10","TOGGLE":"playpause","STEP 10000":"goforward.10","NEXT":"forward.end"][cmd]!).frame(maxWidth:.infinity)}
                            }
                        }.buttonStyle(.borderless)
                        Button("Mute or unmute"){s.command("MUTE")}
                        Button("TV library"){s.command("BROWSE")}
                        Button("Stop sharing",role:.destructive){s.command("STOP");DispatchQueue.main.asyncAfter(deadline:.now()+1){s.stop()}}
                    } else {
                        Button("Play on TV"){play()}.disabled(busy || files.isEmpty)
                    }
                }
            }.navigationTitle("Castroom").scrollDismissesKeyboard(.immediately)
        }.onAppear{
            discovery.found={ip in if address.isEmpty {address=ip}}
            discovery.start()
        }.onChange(of:photos){_,items in
            guard !items.isEmpty else{return}
            load {
                var urls=[URL]()
                do {
                    for item in items {
                        guard let file=try await item.loadTransferable(type:ImportFile.self) else{throw Failure("Unable to import. Try Files.")}
                        urls.append(file.url)
                    }
                    return urls
                }catch{Self.clean(urls);throw error}
            }
            photos=[]
        }.fileImporter(isPresented:$picker,allowedContentTypes:[.movie,.image],allowsMultipleSelection:true){result in
            load {
                let selected=try result.get()
                return try await Task.detached {
                    var urls=[URL]()
                    do {
                        for file in selected {
                            let access=file.startAccessingSecurityScopedResource()
                            defer{if access{file.stopAccessingSecurityScopedResource()}}
                            urls.append(try ImportFile.copy(file).url)
                        }
                        return urls
                    }catch{Self.clean(urls);throw error}
                }.value
            }
        }
    }
    var forEachDelay:some View {ForEach([3,6,10,20,0],id:\.self){Text($0==0 ? "Manual":"\($0) seconds").tag($0)}}
    nonisolated static func clean(_ urls:[URL]){
        for url in urls {try? FileManager.default.removeItem(at:url.deletingLastPathComponent())}
    }
    func replace(_ urls:[URL]){
        Self.clean(files);files=urls;status="\(files.count) items selected"
    }
    func load(_ action:@escaping () async throws->[URL]){
        busy=true;status="Importing to temporary storage…"
        Task {do{replace(try await action())}catch{status=error.localizedDescription};busy=false}
    }
    func play(){
        busy=true;status="Connecting…"
        let urls=files,ip=address,code=pin,wifi=adaptive,seconds=delay,trust=remember
        Task {
            defer{busy=false}
            do {
                let s=try await Task.detached {
                    let sender=try Stream(urls,ip,adaptive:wifi)
                    try sender.start(code,seconds,remember:trust)
                    return sender
                }.value
                stream=s;pin="";status="Keep Castroom open while sharing"
                UIApplication.shared.isIdleTimerDisabled=true
                s.monitor(status:{msg in
                    let parts=msg.split(separator:" ")
                    if parts.count>2,parts.first=="STATE",let n=Int(parts[1]),urls.indices.contains(n){status="\(parts[2].capitalized) · \(urls[n].lastPathComponent)"}
                    else if msg=="RECONNECTING"{status="Reconnecting…"}
                }){
                    UIApplication.shared.isIdleTimerDisabled=false
                    stream=nil;status="Sharing ended"
                }
            }catch{status=error.localizedDescription}
        }
    }
}
