import Foundation

// Android's HLS player selects a rendition based on measured throughput.
// Only the requested rendition and a short lookahead are encoded.
final class Adaptive: @unchecked Sendable {
    let url:URL
    private let serial=DispatchQueue(label:"castroom.encoder",qos:.userInitiated)
    private let state=NSLock()
    private var generation=0, stopped=false
    private var last=(-1,-1)
    private var cache=[Int:Data]()
    private var order=[Int]()
    private lazy var film=Film(url)
    init(_ url:URL){self.url=url}
    var supported:Bool {serial.sync{film != nil}}
    func stop(){state.lock();stopped=true;generation+=1;state.unlock()}
    private func valid(_ g:Int)->Bool {state.lock();defer{state.unlock()};return !stopped && generation==g}
    private func encode(_ n:Int,_ level:Int,_ g:Int)throws->Data {
        guard valid(g),let film=film else{throw Failure("Cancelled")}
        let key=n*3+level
        if let data=cache[key]{return data}
        let data=try autoreleasepool{try film.encode(n,level:level,cancel:{!self.valid(g)})}
        guard valid(g) else{throw Failure("Superseded")}
        cache[key]=data;order.append(key)
        if order.count>7 {cache.removeValue(forKey:order.removeFirst())}
        return data
    }
    func response(_ path:String)throws->(Data,String) {
        let playlist="application/vnd.apple.mpegurl"
        if path=="index.m3u8" {
            let master="""
            #EXTM3U
            #EXT-X-VERSION:3
            #EXT-X-INDEPENDENT-SEGMENTS
            #EXT-X-STREAM-INF:BANDWIDTH=3350000,RESOLUTION=1280x720
            1.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=1600000,RESOLUTION=854x480
            0.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=6800000,RESOLUTION=1920x1080
            2.m3u8

            """
            return (Data(master.utf8),playlist)
        }
        if path.hasSuffix(".m3u8"),let level=Int(path.dropLast(5)),(0...2).contains(level) {
            guard let f=serial.sync(execute:{film}) else{throw Failure("Unsupported stream")}
            var body="#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:3\n#EXT-X-MEDIA-SEQUENCE:0\n#EXT-X-PLAYLIST-TYPE:VOD\n"
            for i in 0..<f.count{
                let secs=min(Double(Film.length),f.duration-Double(i*Film.length))
                body+="#EXTINF:\(secs),\n\(level)-\(i).ts\n"
            }
            return (Data((body+"#EXT-X-ENDLIST\n").utf8),playlist)
        }
        let pair=path.dropLast(3).split(separator:"-",omittingEmptySubsequences:false)
        guard path.hasSuffix(".ts"),pair.count==2,let l=Int(pair[0]),let n=Int(pair[1]),(0...2).contains(l),(0..<28800).contains(n) else{throw Failure("Unknown segment")}
        state.lock()
        if last.0 != l || abs(last.1-n)>1 {generation+=1}
        last=(l,n)
        let g=generation
        state.unlock()
        let data=try serial.sync{try encode(n,l,g)}
        serial.async {
            for ahead in 1...2 where self.valid(g) {
                _=try? self.encode(n+ahead,l,g)
            }
        }
        if ProcessInfo.processInfo.environment["CASTROOM_TRACE"] != nil{print("segment",n,"level",l,data.count);fflush(stdout)}
        return (data,"video/mp2t")
    }
}
