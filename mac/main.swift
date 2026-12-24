import AVFoundation
import UniformTypeIdentifiers
import AppKit
if CommandLine.arguments.count>4 && !CommandLine.arguments[1].hasPrefix("-") {
    do {
        let a=CommandLine.arguments
        let stream=try Stream(a.dropFirst(4).map{URL(fileURLWithPath:$0)},a[1])
        try stream.start(a[2],Int(a[3]) ?? 6)
        print("Connected");fflush(stdout)
        stream.monitor {exit(0)}
        DispatchQueue.main.asyncAfter(deadline:.now()+240){stream.stop()}
        dispatchMain()
    } catch {print(error.localizedDescription);exit(1)}
    exit(0)
}
final class Window:NSWindow,NSDraggingDestination {
    var transportKey:((String)->Bool)?
    override func sendEvent(_ event:NSEvent){
        if event.type == .keyDown, event.modifierFlags.intersection([.command,.control,.option]).isEmpty,
           let key=event.charactersIgnoringModifiers?.lowercased(),
           transportKey?(key)==true {return}
        super.sendEvent(event)
    }
    var dropped:(([URL])->Void)?
    func draggingEntered(_ sender:NSDraggingInfo)->NSDragOperation {.copy}
    func performDragOperation(_ sender:NSDraggingInfo)->Bool {
        guard let files=sender.draggingPasteboard.readObjects(forClasses:[NSURL.self]) as? [URL] else{return false}
        dropped?(files);return true
    }
}
final class App:NSObject,NSApplicationDelegate {
    let subtitle=NSTextField(labelWithString:"Open Castroom on your TV, then enter the details shown there.")
    let quality=NSPopUpButton()
    let mirrorButton=NSButton()
    let shareAudio=NSButton(checkboxWithTitle:"Share audio",target:nil,action:nil)
    var mirror:AnyObject?
    var relay:FrameRelay?
    let remember=NSButton(checkboxWithTitle:"Remember TV",target:nil,action:nil)
    let folderButton=NSButton(),addButton=NSButton(),browseButton=NSButton()
    var folder:URL?
    let player=NSView(),media=NSPopUpButton(),delay=NSPopUpButton(),timeline=NSSlider(),sound=NSSlider()
    let speedButton=NSButton(),toggle=NSButton(),loop=NSButton(),mute=NSButton()
    let clock=NSTextField(labelWithString:""),details=NSTextField(wrappingLabelWithString:"")
    var preparation:Preparation?,prepared:[URL]?,presetIndex = -1
    var activeIndex = -1
    var controls=[NSControl]()
    let discovery=Discovery()
    let win=Window(contentRect:NSRect(x:0,y:0,width:530,height:522),styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
    let host=NSTextField(),code=NSTextField(),interval=NSPopUpButton(),status=NSTextField(wrappingLabelWithString:""),summary=NSTextField(labelWithString:"Drop photos and movies here")
    let action=NSButton(),choose=NSButton()
    var files=[URL](),stream:Stream?,activity:NSObjectProtocol?
    func applicationDidFinishLaunching(_ notification:Notification){
        let menu=NSMenu()
        let item=NSMenuItem()
        menu.addItem(item)
        let appMenu=NSMenu(title:"Castroom")
        item.submenu=appMenu
        appMenu.addItem(withTitle:"Quit Castroom",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let edit=NSMenu(title:"Edit")
        let editItem=NSMenuItem();menu.addItem(editItem);editItem.submenu=edit
        for (name,key,selector) in [("Cut","x","cut:"),("Copy","c","copy:"),("Paste","v","paste:"),("Select All","a","selectAll:")] {
            edit.addItem(withTitle:name,action:NSSelectorFromString(selector),keyEquivalent:key)
        }
        NSApp.mainMenu=menu
        let forget=NSMenuItem(title:"Forget TV",action:#selector(forgetTV),keyEquivalent:"")
        forget.target=self;appMenu.insertItem(forget,at:0)
        win.title="Castroom";win.appearance=NSAppearance(named:.darkAqua)
        win.backgroundColor=NSColor(srgbRed:0.06,green:0.09,blue:0.15,alpha:1)
        func place(_ view:NSView,_ x:Int,_ y:Int,_ w:Int,_ h:Int){
            view.frame=NSRect(x:x,y:y+(y>=148 ? 94:0),width:w,height:h);win.contentView?.addSubview(view)
        }
        func label(_ s:String,_ y:Int,_ size:CGFloat,_ x:Int=32){
            let l=NSTextField(labelWithString:s);l.font = .systemFont(ofSize:size,weight:.medium)
            l.textColor=size>20 ? .white:.secondaryLabelColor;place(l,x,y,500-x,28)
        }
        let logo=NSImageView()
        logo.image=NSApp.applicationIconImage
        place(logo,28,363,43,43)
        label("Castroom",369,24,78)
        mirrorButton.title="Mirror screen";mirrorButton.bezelStyle = .rounded
        mirrorButton.target=self;mirrorButton.action=#selector(mirrorScreen)
        place(mirrorButton,350,368,152,36)
        place(shareAudio,221,372,127,26)
        shareAudio.toolTip="Share captured app or display audio, including other sounds from that app. No microphone."
        if #unavailable(macOS 14.0){mirrorButton.isHidden=true;shareAudio.isHidden=true}
        subtitle.font = .systemFont(ofSize:14);subtitle.textColor = .secondaryLabelColor;place(subtitle,32,330,470,28)
        label("TV address",287,12);label("Pairing code",287,12,225);label("Photo duration",287,12,374)
        host.stringValue=UserDefaults.standard.string(forKey:"tv") ?? ""
        host.placeholderString="TV IP address"
        discovery.found={ [weak self] address in
            guard let self=self, self.host.isEnabled, self.host.currentEditor()==nil,
                  self.host.stringValue.isEmpty || self.host.stringValue==UserDefaults.standard.string(forKey:"tv"),
                  self.code.stringValue.isEmpty else {return}
            self.host.stringValue=address
            self.status.stringValue="Found a TV at "+address+". Confirm it matches the address on screen."
        }
        discovery.start()
        remember.state=UserDefaults.standard.bool(forKey:"rememberTV") ? .on:.off
        remember.toolTip="Pair with a code once. Leave it blank on your next connection. Only use trusted Wi-Fi."
        remember.target=self;remember.action=#selector(trustChanged)
        trustChanged()
        for field in [host,code] {field.font = .monospacedDigitSystemFont(ofSize:18,weight:.medium);field.bezelStyle = .roundedBezel}
        place(host,32,266,174,29);place(code,225,266,127,29)
        interval.addItems(withTitles:["3 seconds","6 seconds","10 seconds","20 seconds","Manual"]);interval.selectItem(at:1)
        place(interval,370,266,131,30)
        let panel=NSBox();panel.boxType = .custom;panel.cornerRadius=12;panel.fillColor = .init(white:1,alpha:0.06);panel.borderWidth=0
        place(panel,32,148,466,90)
        summary.font = .systemFont(ofSize:16,weight:.medium);summary.lineBreakMode = .byTruncatingMiddle
        place(summary,48,192,304,24);label("Videos play in order. Photos fit the screen.",155,12,48)
        for b in [action,choose]{b.bezelStyle = .rounded;b.target=self;b.controlSize = .large}
        choose.title="Choose files";choose.action=#selector(pick);place(choose,353,191,136,40)
        folderButton.title="Share folder";folderButton.target=self;folderButton.action=#selector(pickFolder)
        folderButton.bezelStyle = .rounded;place(folderButton,353,154,136,36)
        action.title="Play on TV";action.action=#selector(play);action.keyEquivalent="\r";place(action,26,80,478,46)
        status.stringValue="Only selected files are shared. Use a trusted Wi-Fi network."
        status.textColor = .secondaryLabelColor;place(status,32,16,466,49)
        quality.addItems(withTitles:["Adaptive · Wi-Fi","Original quality","Convert to 1080p","Convert to 720p","Compact video"])
        place(quality,28,98,215,32)
        quality.frame.origin.y=192
        place(remember,260,102,245,24);remember.frame.origin.y=196
        let note=NSTextField(labelWithString:"Adaptive adjusts video quality over Wi-Fi. Only selected media is shared.")
        note.textColor = .secondaryLabelColor;note.font = .systemFont(ofSize:12)
        place(note,32,140,480,32)
        player.frame=NSRect(x:0,y:136,width:530,height:296)
        player.wantsLayer=true;player.layer?.backgroundColor=win.backgroundColor.cgColor
        win.contentView?.addSubview(player);player.isHidden=true
        func add(_ c:NSControl,_ x:Int,_ y:Int,_ width:Int,_ height:Int=32){
            c.frame=NSRect(x:x,y:y,width:width,height:height);player.addSubview(c);controls.append(c)
        }
        func button(_ title:String,_ tag:Int,_ x:Int,_ y:Int,_ width:Int,_ b:NSButton=NSButton()){
            b.bezelStyle = .rounded;b.tag=tag;b.title=title;b.target=self;b.action=#selector(command(_:))
            add(b,x,y,width)
        }
        add(media,28,250,474);media.target=self;media.action=#selector(command(_:));media.tag=10
        add(clock,33,213,460,24);clock.font = .monospacedDigitSystemFont(ofSize:14,weight:.medium)
        add(timeline,30,186,470,22);timeline.isContinuous=false;timeline.target=self;timeline.action=#selector(command(_:));timeline.tag=11
        button("Previous",0,27,136,98);button("−10s",1,126,136,75)
        button("Pause",2,202,136,126,toggle);button("+10s",3,329,136,75);button("Next",4,405,136,98)
        button("Mute",5,27,88,84,mute)
        add(sound,117,88,135);sound.minValue=0;sound.maxValue=100;sound.isContinuous=false;sound.target=self;sound.action=#selector(command(_:));sound.tag=12
        button("Loop",6,260,88,90,loop)
        delay.addItems(withTitles:["Slides 3s","Slides 6s","Slides 10s","Slides 20s","Manual"])
        button("Speed 1×",7,353,88,150,speedButton);add(delay,353,88,150);delay.target=self;delay.action=#selector(command(_:));delay.tag=13
        add(details,32,8,466,64);details.textColor = .secondaryLabelColor
        for b in [addButton,browseButton]{b.bezelStyle = .rounded;b.target=self;b.isHidden=true}
        addButton.title="Add files";addButton.action=#selector(addMore);place(addButton,26,80,128,46)
        browseButton.title="TV library";browseButton.action=#selector(browseTV);place(browseButton,154,80,128,46)
        win.transportKey={ [weak self] key in
            guard let self=self,let s=self.stream,!self.player.isHidden,self.activeIndex>=0 else{return false}
            let photo=s.items[self.activeIndex].photo
            let shortcuts=[" ":"TOGGLE","m":"MUTE","2":"SPEED","\u{f702}":photo ? "PREV":"STEP -10000","\u{f703}":photo ? "NEXT":"STEP 10000"]
            guard let command=shortcuts[key] else{return false}
            if photo && (key=="m" || key=="2"){return false}
            s.command(command)
            return true
        }
        win.registerForDraggedTypes([.fileURL]);win.dropped={ [weak self] urls in self?.select(urls) }
        win.center();win.makeKeyAndOrderFront(nil);win.makeFirstResponder(code);NSApp.activate(ignoringOtherApps:true)
    }
    func select(_ urls:[URL]){
        if let s=stream {
            if s.relay != nil{return}
            if presetIndex>1 {status.stringValue="Start an Adaptive or Original session to add files.";return}
            add(urls,to:s);return
        }
        guard host.isEnabled,action.isEnabled else{return}
        folder=nil;action.title="Play on TV"
        var seen=Set<URL>()
        prepared=nil;preparation=nil
        files=urls.filter{seen.insert($0.standardizedFileURL).inserted}.sorted{$0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending}
        summary.stringValue=files.count==1 ? files[0].lastPathComponent : "\(files.count) files selected"
        summary.toolTip=files.prefix(20).map{$0.lastPathComponent}.joined(separator:"\n")
    }
    func endCapture(){
        if #available(macOS 14.0,*){(mirror as? Mirror)?.close()}
        mirror=nil;relay=nil
    }
    @objc func mirrorScreen(){
        guard #available(macOS 14.0,*),stream==nil,mirror==nil else{return}
        let pin=code.stringValue.filter{!$0.isWhitespace}
        var addr=in_addr()
        guard inet_pton(AF_INET,host.stringValue,&addr)==1,(remember.state == .on && pin.isEmpty)||(pin.count==6 && pin.allSatisfy({$0.isNumber})) else{
            status.stringValue="Confirm the TV address and pairing code first.";return
        }
        let share=Mirror();share.audio=shareAudio.state == .on;mirror=share
        enable(false);action.isEnabled=false
        share.started={ [weak self,weak share] in
            guard let self=self,let share=share else{return}
            self.enable(true);self.action.isEnabled=true
            self.relay=share.relay;self.play()
        }
        share.ended={ [weak self] reason in
            guard let self=self else{return}
            if self.relay==nil {self.reset(reason);return}
            self.preparation?.cancel()
            self.stream?.command("STOP");self.endCapture();self.status.stringValue=reason
        }
        share.present()
    }
    @objc func trustChanged(){code.placeholderString=remember.state == .on ? "Optional":"6 digits"}
    @objc func forgetTV(){
        Pairing.forget(host.stringValue);remember.state = .off;trustChanged()
        UserDefaults.standard.set(false,forKey:"rememberTV")
        status.stringValue="Saved pairing removed. Press Menu on the TV pairing screen to forget this Mac there too."
    }
    @objc func pickFolder(){
        let p=NSOpenPanel();p.canChooseDirectories=true;p.canChooseFiles=false;p.prompt="Select folder"
        p.message="Share photos, videos and matching SRT captions from this folder and its subfolders for this session."
        guard p.runModal() == .OK,let root=p.url else{return}
        enable(false);action.isEnabled=false;status.stringValue="Looking for media…"
        DispatchQueue.global().async {
            let result=Result{try Catalog.scan(root)}
            DispatchQueue.main.async {
                self.enable(true);self.action.isEnabled=true
                switch result{
                case .success(let files):
                    self.select(files);self.folder=root;self.files=files
                    self.action.title="Open library on TV"
                    self.summary.stringValue=root.lastPathComponent+"   •   "+String(files.count)+" files"
                    self.status.stringValue="Browse from the TV. Nothing plays until you select a title."
                case .failure(let e): self.status.stringValue=e.localizedDescription
                }
            }
        }
    }
    @objc func addMore(){pick()}
    @objc func browseTV(){stream?.command("BROWSE")}
    func add(_ urls:[URL],to s:Stream){
        let sorted=urls.sorted{$0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending}
        do{
            try s.append(sorted)
            if folder==nil {files+=sorted}
            let items=s.items
            for i in media.numberOfItems..<items.count{media.addItem(withTitle:"\(i+1)   "+items[i].name)}
            if folder==nil {summary.stringValue="\(files.count) files selected"}
        }catch{status.stringValue=error.localizedDescription}
    }
    @objc func pick(){let p=NSOpenPanel();p.allowsMultipleSelection=true;p.allowedContentTypes=[.movie,.image,.video,.mpeg4Movie]+["mkv","avi","webm"].compactMap{UTType(filenameExtension:$0)};if p.runModal() == .OK {select(p.urls)}}
    @objc func command(_ sender:NSControl){
        let commands=["PREV","STEP -10000","TOGGLE","STEP 10000","NEXT","MUTE","REPEAT","SPEED"]
        if sender.tag==7 {
            let menu=NSMenu()
            for percent in [50,75,100,125,150,200] {
                let item=menu.addItem(withTitle:String(format:"%g×",Double(percent)/100),action:#selector(rate(_:)),keyEquivalent:"")
                item.target=self;item.tag=percent
            }
            menu.popUp(positioning:nil,at:NSPoint(x:0,y:sender.bounds.height),in:sender)
            return
        }
        switch sender.tag{
        case 0...7:stream?.command(commands[sender.tag])
        case 10:stream?.command("ITEM "+String(media.indexOfSelectedItem))
        case 11:stream?.command("SEEK "+String(timeline.integerValue))
        case 12:stream?.command("VOLUME "+String(sound.integerValue))
        case 13:stream?.command("DELAY "+String([3,6,10,20,0][delay.indexOfSelectedItem]))
        default:break
        }
    }
    @objc func rate(_ item:NSMenuItem){stream?.command("RATE "+String(item.tag))}
    func time(_ ms:Int)->String {String(format:"%d:%02d",ms/60000,(ms/1000)%60)}
    func update(_ message:String){
        let f=message.split(separator:" ").map(String.init)
        if message.hasPrefix("SCREEN"){
            status.stringValue="Mirroring · Up to 1080p / 30 fps · "+(shareAudio.state == .on ? "Audio enabled":"Video only")
            action.title="Stop mirroring"
            return
        }
        if message=="RECONNECTING"{status.stringValue="Reconnecting to the TV…";return}
        if f.first=="LIBRARY" {
            player.isHidden=false;activeIndex = -1;clock.stringValue="Choose a title on your TV or from the list above"
            for c in controls{c.isEnabled=c===media}
            media.selectItem(at:0);timeline.integerValue=0
            details.stringValue="TV remote   •   OK to play, Right to queue, Left to remove."
            status.stringValue="Library open on TV. Keep the Mac awake."
            return
        }
        guard f.count>=9,f[0]=="STATE",let i=Int(f[1]),files.indices.contains(i),let stream=stream,stream.items.indices.contains(i) else{return}
        let photo=stream.items[i].photo,ready=["PAUSED","PLAYING","BUFFERING"].contains(f[2])
        player.isHidden=false
        subtitle.stringValue="Connected to "+host.stringValue+"   •   Local Wi-Fi"
        speedButton.isHidden=photo;delay.isHidden = !photo
        speedButton.title="Speed "+(f.count>9 ? f[9]:"1")+"×"
        if activeIndex != i {media.selectItem(at:i);activeIndex=i}
        let t=Int(f[3]) ?? 0,duration=max(0,Int(f[4]) ?? 0)
        timeline.maxValue=Double(max(1,duration));timeline.integerValue=t
        clock.stringValue="\(i+1) / \(files.count)     •     "+f[2].capitalized+(photo ? "     •     Slideshow":"     •     "+time(t)+" / "+time(duration))
        for c in controls {
            switch c.tag{
            case 0,4:c.isEnabled=files.count>1
            case 1,3,5,7,11,12:c.isEnabled=ready && !photo
            case 2:c.isEnabled=ready || f[2]=="ERROR"
            case 13:c.isEnabled=photo
            default:break
            }
        }
        toggle.title=f[2]=="ERROR" ? "Retry":["PLAYING","BUFFERING"].contains(f[2]) ? "Pause":"Play"
        sound.integerValue=Int(f[5]) ?? 0;mute.title=f[5]=="0" ? "Unmute":"Mute"
        loop.title=f[6]=="1" ? "Loop on":"Loop off"
        delay.selectItem(at:["3","6","10","20","0"].firstIndex(of:f[8]) ?? 1)
        status.stringValue="Streaming directly. Keep the lid open. The display can sleep."
        details.stringValue=photo ? "Use Left and Right to browse photos. Select a slide duration or Manual." : f[2]=="ERROR" ? "Try another file or stop and choose a compatible quality." : "TV   •   OK to pause. Down opens controls. Hold arrows to scan.\nMac   •   Space to pause, arrows to seek, M to mute, 2 for speed."

    }
    func enable(_ flag:Bool){for c:NSControl in [host,code,interval,choose,quality,folderButton,remember,mirrorButton,shareAudio]{c.isEnabled=flag}}
    func reset(_ message:String){
        endCapture();addButton.isHidden=true;browseButton.isHidden=true
        action.frame=NSRect(x:26,y:80,width:478,height:46)
        stream=nil;enable(true);action.isEnabled=true;action.title=folder==nil ? "Play on TV":"Open library on TV";action.keyEquivalent="\r";player.isHidden=true
        subtitle.stringValue="Open Castroom on your TV, then enter the details shown there."
        activeIndex = -1;status.stringValue=message
        if let a=activity{ProcessInfo.processInfo.endActivity(a);activity=nil}
    }
    @objc func play(){
        guard action.isEnabled else{return}
        if let s=stream {
            action.isEnabled=false
            s.command("STOP")
            DispatchQueue.main.asyncAfter(deadline:.now()+1){if self.stream===s{s.stop()}}
            return
        }
        if !host.isEnabled {preparation?.cancel();action.isEnabled=false;return}
        if files.isEmpty && relay==nil {pick();if files.isEmpty{return}}
        let ip=host.stringValue.trimmingCharacters(in:.whitespacesAndNewlines),pin=code.stringValue.filter{!$0.isWhitespace},urls=files,sec=[3,6,10,20,0][interval.indexOfSelectedItem]
        let trusted=remember.state == .on,root=folder
        var address=in_addr()
        guard inet_pton(AF_INET,ip,&address)==1,(trusted && pin.isEmpty)||(pin.count==6 && pin.allSatisfy({$0.isNumber})) else {status.stringValue="Check the TV address and enter the six digits.";return}
        let frames=relay
        let mode=frames==nil ? quality.indexOfSelectedItem:1
        if mode>1 && (urls.count>1 || root != nil) {
            status.stringValue="Choose Adaptive or Original for folders and playlists. Conversion is available for one movie at a time."
            return
        }
        if presetIndex != mode {preparation=nil;prepared=nil;presetIndex=mode}
        let prep=preparation ?? Preparation(),reuse=prepared
        preparation=prep
        enable(false);action.title="Cancel";action.keyEquivalent="";status.stringValue="Connecting…"
        activity=ProcessInfo.processInfo.beginActivity(options:.idleSystemSleepDisabled,reason:"Playing media on TV")
        DispatchQueue.global().async {
            do{
                let output:[URL]
                if frames != nil {output=[]}
                else if let existing=reuse {output=existing}
                else if mode<2 {output=urls}
                else {
                    let preset=[AVAssetExportPreset1920x1080,AVAssetExportPreset1280x720,AVAssetExportPresetMediumQuality][mode-2]
                    output=try prep.run(urls,preset:preset){msg in DispatchQueue.main.async{self.status.stringValue=msg+"   •   Keep the Mac open."}}
                    DispatchQueue.main.async{self.prepared=output}
                }
                try prep.check()
                let s=try Stream(output,ip,adaptive:mode==0,folder:root);s.relay=frames;try s.start(pin,sec,remember:trusted)
                DispatchQueue.main.async {
                    self.stream=s
                    UserDefaults.standard.set(trusted,forKey:"rememberTV")
                    self.addButton.isHidden=frames != nil;self.addButton.isEnabled=mode<2;self.browseButton.isHidden=frames != nil
                    if frames==nil {self.action.frame=NSRect(x:285,y:80,width:219,height:46)}
                    self.media.removeAllItems()
                    for (n,item) in s.items.enumerated(){self.media.addItem(withTitle:"\(n+1)   "+item.name)}
                    self.action.title="Stop playback";self.action.keyEquivalent="";self.action.isEnabled=true
                    s.monitor(status:{line in if self.stream===s{self.update(line)}}) {
                        if self.stream === s {
                            self.code.stringValue=""
                            self.prepared=nil;self.preparation=nil
                            self.reset("Disconnected. Enter the current TV code to start a new session.")
                        }
                    }
                    if (try? prep.check()) == nil {s.command("STOP")}
                    self.status.stringValue="Waiting for the TV…"
                    UserDefaults.standard.set(ip,forKey:"tv")
                }
            } catch {
                DispatchQueue.main.async {
                    if self.prepared==nil || (try? prep.check()) == nil {self.preparation=nil;self.prepared=nil}
                    self.reset(error.localizedDescription)
                }
            }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool{true}
    func applicationWillTerminate(_ notification:Notification){endCapture();preparation?.cancel();stream?.stop();preparation?.clean()}
}
let app=NSApplication.shared,delegate=App()
app.delegate=delegate;app.setActivationPolicy(.regular);app.run()
