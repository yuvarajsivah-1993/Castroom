import Foundation
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

struct Item: Codable {
    let name: String
    let photo: Bool
    let mime: String
    var adaptive=false
    var folder:String?
    var subtitles=false
    let identity:String
    init(_ url: URL) throws {
        name = url.lastPathComponent.precomposedStringWithCanonicalMapping
        guard url.isFileURL, let values=try? url.resourceValues(forKeys:[.isRegularFileKey,.isReadableKey,.fileSizeKey,.isSymbolicLinkKey]),
              values.isRegularFile==true,values.isReadable==true,values.isSymbolicLink != true,(values.fileSize ?? 0)>0
        else {throw Failure("Choose a readable, nonempty media file • "+name)}
        let signature=url.path+"|"+String(values.fileSize ?? 0)
        identity=Data(SHA256.hash(data:Data(signature.utf8))).base64EncodedString()
        let type = UTType(filenameExtension: url.pathExtension)
        photo = type?.conforms(to: .image) == true
        mime = photo ? "image/jpeg" : (type?.preferredMIMEType ?? "video/mp4")
        guard photo || type?.conforms(to: .movie) == true || ["mkv","webm","avi"].contains(url.pathExtension.lowercased()) else {throw Failure("Unsupported file • "+name)}
    }
}
struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ msg:String){ errorDescription = msg }
}
func addr(_ ip:String,_ port:UInt16)->sockaddr_in {
    var a = sockaddr_in()
    a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    a.sin_family = sa_family_t(AF_INET)
    a.sin_port = port.bigEndian
    a.sin_addr.s_addr = inet_addr(ip)
    return a
}
func withAddress(_ a:inout sockaddr_in,_ f:(UnsafeMutablePointer<sockaddr>,socklen_t)->Int32)->Int32 {
    withUnsafeMutablePointer(to:&a){ p in p.withMemoryRebound(to:sockaddr.self,capacity:1){ f($0,16) } }
}
func configure(_ fd:Int32) {
    var t = timeval(tv_sec:10,tv_usec:0)
    setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&t,16)
    setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&t,16)
    var one:Int32 = 1
    setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&one,4)
}
func sendData(_ fd:Int32,_ data:Data)->Bool {
    data.withUnsafeBytes { buf in
        var i=0
        while i<data.count {
            let n=send(fd,buf.baseAddress!.advanced(by:i),data.count-i,0)
            if n<=0 {return false}
            i+=n
        }
        return true
    }
}
func jpeg(_ url:URL)throws->Data {
    let opts:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:1920]
    let out=NSMutableData()
    guard let src=CGImageSourceCreateWithURL(url as CFURL,nil),
          let img=CGImageSourceCreateThumbnailAtIndex(src,0,opts as CFDictionary),
          let dst=CGImageDestinationCreateWithData(out,"public.jpeg" as CFString,1,nil) else {throw Failure("Unreadable photo")}
    CGImageDestinationAddImage(dst,img,[kCGImageDestinationLossyCompressionQuality:0.92] as CFDictionary)
    guard CGImageDestinationFinalize(dst) else {throw Failure("Photo conversion failed")}
    return out as Data
}
final class Stream: @unchecked Sendable {
    let ip:String
    var relay:FrameRelay?
    private var catalog:Catalog
    private let libraryLock=NSLock()
    private var snapshot:Catalog {libraryLock.lock();defer{libraryLock.unlock()};return catalog}
    var items:[Item]{snapshot.items}
    var files:[URL]{snapshot.files}
    func append(_ urls:[URL])throws {
        libraryLock.lock();defer{libraryLock.unlock()}
        var next=catalog
        try next.add(urls)
        catalog=next
        command("REFRESH")
    }
    let key=UUID().uuidString
    private let lock=NSLock()
    private let photos=NSCache<NSNumber,NSData>()
    private let convert=NSLock()
    private let preview=Preview()
    private var engines=[Int:Adaptive]()
    private var activeFilm:Int?
    private let mediaLock=NSLock()
    func engine(_ index:Int)->Adaptive {
        mediaLock.lock();defer{mediaLock.unlock()}
        if let current=engines[index] {return current}
        if let old=activeFilm {engines.removeValue(forKey:old)?.stop()}
        let engine=Adaptive(files[index]);engines[index]=engine;activeFilm=index
        return engine
    }
    private func photo(_ i:Int)throws->Data {
        convert.lock();defer{convert.unlock()}
        let id=NSNumber(value:i)
        if let data=photos.object(forKey:id){return data as Data}
        let data=try jpeg(files[i])
        photos.setObject(data as NSData,forKey:id,cost:data.count)
        return data
    }
    private var link:Int32 = -1
    private var replacement:Int32 = -1
    private let resumed=DispatchSemaphore(value:0)
    #if CASTROOM_TEST
    func dropControlForTest(){lock.lock();if link>=0 {shutdown(link,SHUT_RDWR)};lock.unlock()}
    #endif
    private var listener:Int32 = -1
    private var clients=Set<Int32>()
    init(_ urls:[URL],_ host:String,adaptive:Bool=false,folder:URL?=nil)throws {
        ip=host;catalog=try Catalog(urls,adaptive:adaptive,folder:folder)
        photos.totalCostLimit=24*1024*1024
        photos.countLimit=12
    }
    func start(_ pin:String,_ seconds:Int,remember:Bool=false)throws {
        var parsed=in_addr()
        guard inet_pton(AF_INET,ip,&parsed)==1, (1...223).contains(parsed.s_addr.bigEndian >> 24),
              ((remember && pin.isEmpty) || (pin.utf8.count==6 && pin.utf8.allSatisfy({(48...57).contains($0)}))),[0,3,6,10,20].contains(seconds) else {throw Failure("Enter the TV address and six digits.")}
        let control=socket(AF_INET,SOCK_STREAM,0)
        var accepted=false
        defer{if !accepted {close(control)}}
        configure(control)
        var deadline:Int32=6
        setsockopt(control,IPPROTO_TCP,TCP_CONNECTIONTIMEOUT,&deadline,4)
        var tv=addr(ip,49716)
        guard withAddress(&tv,{connect(control,$0,$1)})==0 else {throw Failure("Open Castroom on the TV and check its address.")}
        var local=sockaddr_in(),len:socklen_t=16
        guard withAddress(&local,{p,_ in getsockname(control,p,&len)})==0 else {throw Failure("No network")}
        local.sin_port=0
        let fd=socket(AF_INET,SOCK_STREAM,0)
        guard withAddress(&local,{bind(fd,$0,$1)})==0, listen(fd,8)==0,
              withAddress(&local,{p,_ in getsockname(fd,p,&len)})==0 else {close(fd);throw Failure("Cannot start stream")}
        lock.lock();listener=fd;lock.unlock()
        DispatchQueue.global().async {self.acceptLoop(fd)}
        let port=UInt16(bigEndian:local.sin_port)
        let request="CAST2 \(pin) \(port) \(key) \(seconds)"
        do {
            var credential:Data?
            if remember && pin.isEmpty {
                try Pairing.authenticate(control,host:ip,request:"KNOWN - \(port) \(key) \(seconds)")
            }else{
                var hello=request
                if remember {
                    let value=Data((UUID().uuidString+UUID().uuidString).utf8)
                    hello="SAVE \(pin) \(port) \(key) \(seconds) "+value.base64EncodedString()
                    credential=value
                }
                guard sendData(control,Data((hello+"\n").utf8)) else{throw Failure("Connection closed")}
            }
            var byte:UInt8=0
            guard recv(control,&byte,1,0)==1,byte==49 else{throw Failure("Check the TV code and try again.")}
            if let value=credential {try Pairing.store(ip,value)}
        }catch{stop();throw error}
        var grace=timeval(tv_sec:12,tv_usec:0)
        setsockopt(control,SOL_SOCKET,SO_RCVTIMEO,&grace,16)
        accepted=true
        link=control
    }
    private let writes=DispatchQueue(label:"castroom.commands")
    func command(_ text:String){
        writes.async {
            self.lock.lock()
            let fd=self.link<0 ? -1 : dup(self.link)
            self.lock.unlock()
            if fd>=0 {
                _=sendData(fd,Data((text+"\n").utf8))
                close(fd)
            }
        }
    }
    func monitor(status:@escaping (String)->Void={_ in},_ ended:@escaping ()->Void){
        DispatchQueue.global().async {
            var buffer=[UInt8](repeating:0,count:512)
            while true {
                self.lock.lock()
                let channel=self.link
                self.lock.unlock()
                if channel<0 {break}
                var line=[UInt8](), recoverable=false
                while true {
                    let n=recv(channel,&buffer,512,0)
                    if n<=0 {break}
                    for b in buffer.prefix(n) {
                        if b==10 {
                            let text=String(decoding:line,as:UTF8.self)
                            if text=="END" {recoverable=false}
                            else {
                                if text.hasPrefix("STATE ") || text.hasPrefix("LIBRARY ") {recoverable=true}
                                DispatchQueue.main.async {status(text)}
                            }
                            line.removeAll(keepingCapacity:true)
                        } else if line.count<200 {line.append(b)}
                    }
                }
                self.lock.lock()
                self.link = -1
                close(channel)
                let canRetry=recoverable && self.listener>=0
                self.lock.unlock()
                if !canRetry {break}
                DispatchQueue.main.async{status("RECONNECTING")}
                if self.resumed.wait(timeout:.now()+18) == .timedOut {break}
                self.lock.lock()
                self.link=self.replacement;self.replacement = -1
                self.lock.unlock()
                self.command("REFRESH")
            }
            self.stop()
            DispatchQueue.main.async {ended()}
        }
    }
    func stop(){
        relay?.finish()

        lock.lock();defer{lock.unlock()}
        if link>=0 {shutdown(link,SHUT_RDWR)}
        if replacement>=0 {close(replacement);replacement = -1}
        resumed.signal()
        if listener>=0 {shutdown(listener,SHUT_RDWR);close(listener);listener = -1}
        for c in clients {shutdown(c,SHUT_RDWR)}
        mediaLock.lock();engines.values.forEach{$0.stop()};mediaLock.unlock()
    }
    func acceptLoop(_ fd:Int32){
        var peer=sockaddr_in()
        while true {
            var n:socklen_t=16
            let c=withAddress(&peer,{p,_ in accept(fd,p,&n)})
            if c<0 {return}
            lock.lock()
            guard listener==fd,peer.sin_addr.s_addr==inet_addr(ip),clients.count<8 else {close(c);lock.unlock();continue}
            clients.insert(c);lock.unlock()
            DispatchQueue.global().async {
                configure(c)
                self.serve(c)
                self.lock.lock();self.clients.remove(c);close(c);self.lock.unlock()
            }
        }
    }
    func serve(_ c:Int32){
        func reply(_ s:String){_ = sendData(c,Data(("HTTP/1.1 "+s+"\r\nConnection: close\r\n\r\n").utf8))}
        var bytes=[UInt8](repeating:0,count:8192),n=0
        while n<bytes.count {
            let r=bytes.withUnsafeMutableBytes{recv(c,$0.baseAddress!.advanced(by:n),$0.count-n,0)}
            if r<=0{return};n+=r
            if bytes[..<n].suffix(4).elementsEqual([13,10,13,10]) {break}
        }
        guard bytes[..<n].suffix(4).elementsEqual([13,10,13,10]) else {reply("431 Request Header Fields Too Large");return}
        let lines=String(decoding:bytes.prefix(n),as:UTF8.self).components(separatedBy:"\r\n")
        let req=lines[0].split(separator:" ")
        let prefix="/"+key+"/"
        guard req.count==3,["GET","HEAD"].contains(req[0]),req[1].hasPrefix(prefix) else {reply("404 Not Found");return}
        let path=req[1].dropFirst(prefix.count)
        #if CASTROOM_TEST
        print("GET",path);fflush(stdout)
        #endif
        if let frames=relay, path != "reconnect" {
            if path=="screen"{
                reply("200 OK\r\nContent-Type: application/octet-stream\r\nCache-Control: no-store")
                frames.send(to:c)
                return
            }
            guard path=="list" else{reply("404 Not Found");return}
        }
        if path=="reconnect" && req[0]=="GET" {
            lock.lock();defer{lock.unlock()}
            guard listener>=0,replacement<0 else{return}
            let copy=dup(c)
            guard copy>=0 else{return}
            if !sendData(c,Data("HTTP/1.1 101 Switching Protocols\r\nUpgrade: castroom\r\nConnection: Upgrade\r\n\r\n".utf8)){close(copy);return}
            replacement=copy
            if link>=0 {shutdown(link,SHUT_RDWR)}
            resumed.signal()
            return
        }
        var data=Data(), mime="application/json", file:FileHandle?
        defer{try? file?.close()}
        do {
            let current=snapshot
            let files=current.files,items=current.items
            if path=="list" {
                if relay?.live==true {data=Data(#"[{"name":"Shared screen","photo":false,"screen":true,"avc":true}]"#.utf8)}
                else {data=current.manifest}
            }
            else if path.hasPrefix("frame/") {
                let parts=path.split(separator:"/")
                guard parts.count==3,let i=Int(parts[1]),let t=Int(parts[2]),files.indices.contains(i),!items[i].photo,
                      files[i].resolvingSymlinksInPath().path==files[i].path else{reply("404 Not Found");return}
                data=try preview.get(files[i],at:t);mime="image/jpeg"
            }
            else if path.hasPrefix("caption/") {
                guard let i=Int(path.dropFirst(8)),files.indices.contains(i),items[i].subtitles,
                      let caption=Catalog.subtitle(files[i]) else{reply("404 Not Found");return}
                data=try Data(contentsOf:caption);mime="application/x-subrip"
            }
            else if path.hasPrefix("hls/") {
                let parts=path.split(separator:"/")
                guard parts.count==3,let i=Int(parts[1]),files.indices.contains(i),items[i].adaptive else{reply("404 Not Found");return}
                guard files[i].resolvingSymlinksInPath().path==files[i].path else{reply("404 Not Found");return}
                let stream=engine(i)
                guard stream.supported else{reply("415 Unsupported Media Type");return}
                (data,mime)=try stream.response(String(parts[2]))
            }
            else if let i=Int(path),files.indices.contains(i) {
                guard files[i].resolvingSymlinksInPath().path==files[i].path else{reply("404 Not Found");return}
                mime=items[i].mime
                if items[i].photo {data=try photo(i)}
                else {file=try FileHandle(forReadingFrom:files[i])}
            } else {reply("404 Not Found");return}
            let size=try file?.seekToEnd() ?? UInt64(data.count)
            var lo:UInt64=0, hi=size, status="200 OK"
            if let range=lines.map({$0.lowercased().replacingOccurrences(of:" ",with:"")}).first(where:{$0.hasPrefix("range:bytes=")}) {
                let bounds=range.dropFirst(12).split(separator:"-",omittingEmptySubsequences:false)
                guard bounds.count==2, bounds.allSatisfy({$0.isEmpty || ($0.utf8.allSatisfy{(48...57).contains($0)} && UInt64($0) != nil)}) else {reply("400 Bad Request");return}
                lo=UInt64(bounds[0]) ?? size
                if bounds[0].isEmpty, let suffix=UInt64(bounds[1]) {lo=size-min(size,suffix)}
                else if let end=UInt64(bounds[1]),end<size {hi=end+1}
                guard lo<hi else {reply("416 Range Not Satisfiable\r\nContent-Range: bytes */\(size)");return}
                status="206 Partial Content\r\nContent-Range: bytes \(lo)-\(hi-1)/\(size)"
            }
            try file?.seek(toOffset:lo)
            reply(status+"\r\nContent-Type: \(mime)\r\nCache-Control: no-store\r\nAccept-Ranges: bytes\r\nContent-Length: \(hi-lo)")
            if req[0]=="HEAD"{return}
            while lo<hi {
                let count=Int(min(hi-lo,262144))
                let part:Data
                if let input=file {part=(try? input.read(upToCount:count)) ?? Data()}
                else {part=data.subdata(in:Int(lo)..<(Int(lo)+count))}
                if part.isEmpty || !sendData(c,part){return}
                lo+=UInt64(part.count)
            }
        } catch {reply("500 Read Error")}
    }
}
