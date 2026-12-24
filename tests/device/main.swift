import Foundation
let a=CommandLine.arguments
let ip=a[1],code=a[2],folder=URL(fileURLWithPath:a[3],isDirectory:true)
let mirroring=a[3]=="--mirror"
let urls=mirroring ? [] : try Catalog.scan(folder)
let stream=try Stream(urls,ip,adaptive:true,folder:folder)
if mirroring {
    let frames=FrameRelay()
    stream.relay=frames
    let slides=try ["library","player"].map {try jpeg(URL(fileURLWithPath:"docs/screenshots/"+$0+".png"))}
    DispatchQueue.global().async {
        for n in 0..<900 {frames.push(slides[(n/30)%2]);usleep(67000)}
        frames.finish()
    }
}
let started=Date()
func log(_ s:String){print(String(format:"%.2f",Date().timeIntervalSince(started)),s);fflush(stdout)}
let remember=code != "once"
do{
    try stream.start(code=="saved" ? "":code=="once" ? a[4]:code,6,remember:remember)
}catch{log(error.localizedDescription);exit(2)}
log("connected "+String(stream.items.count))
stream.monitor(status:{line in log(line)}){log("ended");exit(0)}
let source=DispatchSource.makeReadSource(fileDescriptor:STDIN_FILENO,queue:.main)
source.setEventHandler {
    guard let line=readLine() else{source.cancel();return}
    if line.hasPrefix("ADD "){
        do{try stream.append([URL(fileURLWithPath:String(line.dropFirst(4)))]);log("added")}
        catch{log(error.localizedDescription)}
    }else if line=="DROP"{stream.dropControlForTest()}else if line=="FORGET"{Pairing.forget(ip);log("removed")}
    else{stream.command(line)}
}
source.resume()
DispatchQueue.main.asyncAfter(deadline:.now()+480){stream.stop()}
dispatchMain()
