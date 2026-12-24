import AppKit
import ScreenCaptureKit

// Animate only this process's window. Never select another app or display.
final class TestView:NSView {
    var count=0
    override func draw(_ dirtyRect:NSRect){
        NSColor(srgbRed:0.05,green:0.09,blue:0.16,alpha:1).setFill();bounds.fill()
        NSColor.systemMint.setFill()
        NSRect(x:0,y:0,width:bounds.width*CGFloat(count%180)/180,height:16).fill()
        NSBezierPath(ovalIn:NSRect(x:bounds.width*(0.45+0.38*sin(CGFloat(count)/30)),y:90,width:68,height:68)).fill()
        ("Castroom   /   Live test" as NSString).draw(at:NSPoint(x:44,y:bounds.height-100),withAttributes:[.font:NSFont.systemFont(ofSize:35,weight:.bold),.foregroundColor:NSColor.white])
        ("Frame   \(count)" as NSString).draw(at:NSPoint(x:44,y:bounds.height-175),withAttributes:[.font:NSFont.monospacedDigitSystemFont(ofSize:40,weight:.medium),.foregroundColor:NSColor.systemMint])
    }
}
func log(_ text:String){print(String(format:"%.3f",ProcessInfo.processInfo.systemUptime),text);fflush(stdout)}
@available(macOS 14.4,*)
func test()throws{
    let app=NSApplication.shared
    app.setActivationPolicy(.regular)
    let args=CommandLine.arguments
    let rect=NSRect(x:0,y:0,width:960,height:540)
    let window=NSWindow(contentRect:rect,styleMask:[.borderless],backing:.buffered,defer:false)
    let view=TestView(frame:rect)
    window.title="Castroom Live Test";window.contentView=view
    window.center();window.makeKeyAndOrderFront(nil);app.activate(ignoringOtherApps:true)
    let mirror=Mirror()
    mirror.audio=true
    let sender=try Stream([],args[1])
    sender.relay=mirror.relay
    mirror.ended={message in log(message);sender.stop();exit(1)}
    mirror.started={
        log("Capture started")
        let sound=NSSound(named:"Pop")
        for delay in [5,12,19] {
            DispatchQueue.main.asyncAfter(deadline:.now()+Double(delay)){_ = sound?.play()}
        }
        DispatchQueue.global().async {
            do {try sender.start(args[2],6)}catch{log(error.localizedDescription);exit(1)}
            sender.monitor(status:log){mirror.close();exit(0)}
            DispatchQueue.main.asyncAfter(deadline:.now()+35){sender.command("STOP")}
        }
    }
    Timer.scheduledTimer(withTimeInterval:1/60,repeats:true){_ in view.count+=1;view.needsDisplay=true}
    Task { @MainActor in
        do {
            try await Task.sleep(nanoseconds:500000000)
            let content=try await SCShareableContent.currentProcess
            guard let own=content.windows.first(where:{$0.windowID==window.windowNumber}) else{log("Test window unavailable");exit(2)}
            mirror.testWindow(SCContentFilter(desktopIndependentWindow:own))
        }catch{log(error.localizedDescription);exit(1)}
    }
    DispatchQueue.main.asyncAfter(deadline:.now()+50){mirror.close();sender.stop();exit(2)}
    app.run()
}
if #available(macOS 14.4,*){try test()}
