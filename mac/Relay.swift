import Foundation

// Keep just the latest screen frame. Backpressure drops stale frames, never queues them.
final class FrameRelay: @unchecked Sendable {
    private let condition=NSCondition()
    private var sequence=0
    private var frame=Data()
    private var closed=false
    func push(_ data:Data){
        condition.lock();defer{condition.unlock()}
        guard !closed,data.count<=2000000 else{return}
        frame=data;sequence+=1;condition.broadcast()
    }
    func finish(){condition.lock();closed=true;frame.removeAll();condition.broadcast();condition.unlock()}
    func send(to fd:Int32){
        var last=0
        while true{
            condition.lock()
            if !closed && last==sequence {_=condition.wait(until:Date(timeIntervalSinceNow:2))}
            let payload=last==sequence ? Data():frame
            let done=closed
            last=sequence;condition.unlock()
            if done{return}
            var size=UInt32(payload.count).bigEndian
            if !sendData(fd,Data(bytes:&size,count:4)) || !sendData(fd,payload){return}
        }
    }
}
