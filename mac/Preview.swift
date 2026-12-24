import Foundation
import AVFoundation
import ImageIO

final class Preview {
    private let lock=NSLock()
    private let cache=NSCache<NSString,NSData>()
    init(){cache.countLimit=32;cache.totalCostLimit=4*1024*1024}
    func get(_ url:URL,at second:Int)throws->Data{
        guard (0...86400).contains(second) else{throw Failure("Invalid preview time")}
        lock.lock();defer{lock.unlock()}
        let id=(url.path+"#"+String(second)) as NSString
        if let image=cache.object(forKey:id){return image as Data}
        let source=AVAssetImageGenerator(asset:AVURLAsset(url:url))
        source.appliesPreferredTrackTransform=true
        source.maximumSize=CGSize(width:320,height:180)
        source.requestedTimeToleranceBefore=CMTime(seconds:2,preferredTimescale:600)
        source.requestedTimeToleranceAfter=CMTime(seconds:1,preferredTimescale:600)
        let image=try source.copyCGImage(at:CMTime(seconds:Double(second),preferredTimescale:600),actualTime:nil)
        let data=NSMutableData()
        guard let out=CGImageDestinationCreateWithData(data,"public.jpeg" as CFString,1,nil) else{throw Failure("Preview unavailable")}
        CGImageDestinationAddImage(out,image,[kCGImageDestinationLossyCompressionQuality:0.68] as CFDictionary)
        guard CGImageDestinationFinalize(out) else{throw Failure("Preview unavailable")}
        cache.setObject(data,forKey:id,cost:data.length)
        return data as Data
    }
}
