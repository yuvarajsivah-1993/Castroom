import Foundation

// Each packet has a big-endian signed length. Negative lengths carry PCM.
// Preserve H.264 dependencies. On congestion wait for the next sync frame.
final class FrameRelay: @unchecked Sendable {
    private let condition=NSCondition()
    private var packets=[Data]()
    private var closed=false,waiting=true
    private var header=Data()
    private var revision=0
    var needsSync:Bool {condition.lock();defer{condition.unlock()};return waiting && revision>0}
    var live:Bool {condition.lock();defer{condition.unlock()};return !header.isEmpty}
    func configure(width:Int,height:Int) {
        condition.lock();defer{condition.unlock()}
        header=[UInt32(width),UInt32(height)].reduce(into:Data()){result,value in
            var word=value.bigEndian
            result.append(Data(bytes:&word,count:4))
        }
    }
    func push(_ data:Data,sync:Bool=true,audio:Bool=false){
        condition.lock();defer{condition.unlock()}
        guard !closed,!data.isEmpty else{return}
        if header.isEmpty {packets.removeAll()}
        if packets.count>=32 || data.count>2_000_000 {packets.removeAll();waiting=true}
        if sync && !audio && data.count<=2_000_000 {
            waiting=false
            if revision==0 {packets.removeAll()}
        }
        guard !waiting,data.count<=2_000_000 else{return}
        var length=Int32(audio ? -data.count:data.count).bigEndian
        packets.append(Data(bytes:&length,count:4)+data)
        condition.signal()
    }
    func finish(){condition.lock();closed=true;packets.removeAll();condition.broadcast();condition.unlock()}
    func send(to fd:Int32){
        var one:Int32=1
        setsockopt(fd,IPPROTO_TCP,TCP_NODELAY,&one,4)
        condition.lock()
        if !header.isEmpty || revision>0 {packets.removeAll();waiting=true}
        revision+=1
        let id=revision, prefix=header
        condition.broadcast();condition.unlock()
        guard sendData(fd,prefix) else{return}
        while true {
            condition.lock()
            if !closed && packets.isEmpty && revision==id {_=condition.wait(until:Date(timeIntervalSinceNow:2))}
            let done=closed || revision != id
            let payload=done || packets.isEmpty ? Data(count:4):packets.removeFirst()
            condition.unlock()
            if done || !sendData(fd,payload){return}
        }
    }
}
