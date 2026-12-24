import Foundation
import AVFoundation
import VideoToolbox

// A segment is independently decodable. All timestamps stay on the source clock.
private func byte(_ v:Int)->UInt8 { UInt8(truncatingIfNeeded:v) }
struct AccessUnit {
    let pts:Int
    let video:Bool
    let data:Data
}
private struct Transport {
    var output=Data()
    var counters=[Int:Int]()
    mutating func packets(pid:Int, payload:Data, clock:Int?=nil) {
        var offset=0
        while offset<payload.count {
            let first=offset==0
            let pcr=first ? clock:nil
            let count=min(payload.count-offset,pcr == nil ? 184:176)
            let pad=184-count
            let seq=counters[pid] ?? 0
            counters[pid]=(seq+1)&15
            output.append(contentsOf:[0x47,byte((first ? 64:0)|(pid>>8)),byte(pid),byte((pad==0 ? 16:48)|seq)])
            if pad>0 {output.append(byte(pad-1))}
            if pad>1 {
                output.append(pcr==nil ? 0:0x10)
                if let t=pcr {
                    output.append(contentsOf:[byte(t>>25),byte(t>>17),byte(t>>9),byte(t>>1),byte((t<<7)|126),0])
                }
                output.append(Data(repeating:255,count:pad-(pcr==nil ? 2:8)))
            }
            payload.withUnsafeBytes{ (b:UnsafeRawBufferPointer) in
                output.append(b.bindMemory(to:UInt8.self).baseAddress!+offset,count:count)
            }
            offset+=count
        }
    }
    mutating func table(_ pid:Int,_ body:[UInt8]){
        var crc=UInt32.max
        for b in body {
            crc ^= UInt32(b)<<24
            for _ in 0..<8 {crc=(crc<<1) ^ (crc>>31==0 ? 0:0x04c11db7)}
        }
        packets(pid:pid,payload:Data([0]+body+[byte(Int(crc>>24)),byte(Int(crc>>16)),byte(Int(crc>>8)),byte(Int(crc))]))
    }
    mutating func mux(_ samples:[AccessUnit],audio:Bool)->Data {
        output.reserveCapacity(2_000_000)
        var last = -90000
        for sample in samples.sorted(by:{$0.pts<$1.pts}) {
            let t=sample.pts+90000
            if t-last>=18000 {
                table(0,[0,0xb0,13,0,1,0xc1,0,0,0,1,0xf0,0])
                table(4096,[2,0xb0,audio ? 23:18,0,1,0xc1,0,0,0xe1,0,0xf0,0,27,0xe1,0,0xf0,0]+(audio ? [15,0xe1,1,0xf0,0]:[]))
                last=t
            }
            let n=sample.video ? 0:sample.data.count+8
            var pes=Data([0,0,1,sample.video ? 0xe0:0xc0,byte(n>>8),byte(n),128,128,5])
            pes.append(contentsOf:[byte(33|((t>>29)&14)),byte(t>>22),byte((t>>14)|1),byte(t>>7),byte((t<<1)|1)])
            pes.append(sample.data)
            packets(pid:sample.video ? 256:257,payload:pes,clock:sample.video ? t-45000:nil)
        }
        return output
    }
}
private func sampleBytes(_ sample:CMSampleBuffer)throws -> Data {
    guard let block=sample.dataBuffer else{throw Failure("No media samples")}
    let n=CMBlockBufferGetDataLength(block)
    var data=Data(count:n)
    guard n>0,data.withUnsafeMutableBytes({CMBlockBufferCopyDataBytes(block,atOffset:0,dataLength:n,destination:$0.baseAddress!)})==0 else {throw Failure("Bad sample")}
    return data
}
final class Encoder {
    var frames=[AccessUnit]()
    var failed=false
    let lock=NSLock()
    func accept(_ sample:CMSampleBuffer?, includeHeaders:Bool?=nil) {
        lock.lock();defer{lock.unlock()}
        guard let sample=sample,let fmt=sample.formatDescription,let bytes=try? sampleBytes(sample) else{failed=true;return}
        var annex=Data([0,0,0,1,9,240])
        if includeHeaders ?? frames.isEmpty {
            for index in 0...1 {
                var ptr:UnsafePointer<UInt8>?,size=0
                guard CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt,parameterSetIndex:index,parameterSetPointerOut:&ptr,parameterSetSizeOut:&size,parameterSetCountOut:nil,nalUnitHeaderLengthOut:nil)==0,let ptr=ptr else{failed=true;return}
                annex.append(contentsOf:[0,0,0,1]);annex.append(ptr,count:size)
            }
        }
        var i=0
        while i+4<=bytes.count {
            let n=bytes[i..<i+4].reduce(0){($0<<8)|Int($1)}
            i+=4
            guard n>0 && i+n<=bytes.count else {failed=true;return}
            annex.append(contentsOf:[0,0,0,1]);annex.append(bytes[i..<i+n]);i+=n
        }
        frames.append(AccessUnit(pts:Int((sample.presentationTimeStamp.seconds*90000).rounded()),video:true,data:annex))
    }
}
final class Film {
    let asset:AVURLAsset,video:AVAssetTrack
    let duration:Double
    static let length=3
    var count:Int {Int(ceil(duration/Double(Self.length)))}
    init?(_ url:URL) {
        let asset=AVURLAsset(url:url)
        guard asset.tracks(withMediaType:.audio).count<=1,asset.tracks(withMediaType:.subtitle).isEmpty,asset.tracks(withMediaType:.text).isEmpty,let video=asset.tracks(withMediaType:.video).first,video.preferredTransform.isIdentity,
              asset.duration.seconds>0,asset.duration.seconds<86400,
              video.naturalSize.width>0,video.naturalSize.height>0 else{return nil}
        if let a=asset.tracks(withMediaType:.audio).first {
            guard let fmt=a.formatDescriptions.first,CMFormatDescriptionGetMediaSubType(fmt as! CMFormatDescription)==kAudioFormatMPEG4AAC else{return nil}
        }
        self.asset=asset;self.video=video;duration=asset.duration.seconds
    }
    func encode(_ index:Int,level:Int,cancel:()->Bool)throws->Data {
        guard index>=0 && index<count else{throw Failure("Out of range")}
        let begin=index*Self.length,end=min(Double(begin+Self.length),duration)
        let reader=try AVAssetReader(asset:asset)
        reader.timeRange=CMTimeRange(start:CMTime(seconds:Double(begin),preferredTimescale:90000),end:CMTime(seconds:end,preferredTimescale:90000))
        let pix=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let images=AVAssetReaderTrackOutput(track:video,outputSettings:[kCVPixelBufferPixelFormatTypeKey as String:pix])
        images.alwaysCopiesSampleData=false
        guard reader.canAdd(images) else{throw Failure("Unsupported track")}
        reader.add(images)
        let audio=asset.tracks(withMediaType:.audio).first.map{AVAssetReaderTrackOutput(track:$0,outputSettings:nil)}
        if let audio=audio,reader.canAdd(audio){reader.add(audio)}
        let size=video.naturalSize,scale=min(1,CGFloat([480,720,1080][level])/max(size.height,size.width*9/16))
        let w=Int(size.width*scale/2)*2,h=Int(size.height*scale/2)*2
        let sink=Encoder()
        var session:VTCompressionSession?
        func check(_ code:OSStatus)throws{if code != 0 {throw Failure("Encoder error \(code)")}}
        try check(VTCompressionSessionCreate(allocator:nil,width:Int32(w),height:Int32(h),codecType:kCMVideoCodecType_H264,encoderSpecification:nil,imageBufferAttributes:[kCVPixelBufferPixelFormatTypeKey:pix,kCVPixelBufferIOSurfacePropertiesKey:[:] as NSDictionary] as CFDictionary,compressedDataAllocator:nil,outputCallback:{ctx,_,status,_,sample in
            if let ctx=ctx{Unmanaged<Encoder>.fromOpaque(ctx).takeUnretainedValue().accept(status==0 ? sample:nil)}
        },refcon:Unmanaged.passUnretained(sink).toOpaque(),compressionSessionOut:&session))
        guard let session=session else {throw Failure("No encoder")}
        defer{VTCompressionSessionInvalidate(session)}
        let rate=[950000,2450000,5200000][level]
        try check(VTSessionSetProperty(session,key:kVTCompressionPropertyKey_AllowFrameReordering,value:kCFBooleanFalse))
        try check(VTSessionSetProperty(session,key:kVTCompressionPropertyKey_AverageBitRate,value:rate as NSNumber))
        VTSessionSetProperty(session,key:kVTCompressionPropertyKey_DataRateLimits,value:[rate/6,1] as CFArray)
        VTSessionSetProperty(session,key:kVTCompressionPropertyKey_ExpectedFrameRate,value:max(1,video.nominalFrameRate) as NSNumber)
        VTSessionSetProperty(session,key:kVTCompressionPropertyKey_RealTime,value:kCFBooleanTrue)
        try check(VTCompressionSessionPrepareToEncodeFrames(session))
        var transfer:VTPixelTransferSession?
        try check(VTPixelTransferSessionCreate(allocator:nil,pixelTransferSessionOut:&transfer))
        guard let pool=VTCompressionSessionGetPixelBufferPool(session),let transfer=transfer,reader.startReading() else{throw Failure("Cannot read video")}
        defer{reader.cancelReading()}
        while let sample=images.copyNextSampleBuffer(){
            if cancel(){throw Failure("Moved to another section")}
            guard let src=sample.imageBuffer else{continue}
            var dest:CVPixelBuffer?
            try check(CVPixelBufferPoolCreatePixelBuffer(nil,pool,&dest))
            guard let dest=dest else{throw Failure("No video buffer")}
            try check(VTPixelTransferSessionTransferImage(transfer,from:src,to:dest))
            try check(VTCompressionSessionEncodeFrame(session,imageBuffer:dest,presentationTimeStamp:sample.presentationTimeStamp,duration:sample.duration,frameProperties:nil,sourceFrameRefcon:nil,infoFlagsOut:nil))
        }
        try check(VTCompressionSessionCompleteFrames(session,untilPresentationTimeStamp:.invalid))
        guard !sink.failed,!sink.frames.isEmpty else{throw Failure("No frames")}
        var units=sink.frames
        if let audio=audio {
            while let sample=audio.copyNextSampleBuffer(){
                if sample.dataBuffer==nil || CMSampleBufferGetNumSamples(sample)==0 {continue}
                guard let fmt=sample.formatDescription,let desc=CMAudioFormatDescriptionGetStreamBasicDescription(fmt),
                      let sr=[96000,88200,64000,48000,44100,32000,24000,22050,16000,12000,11025,8000,7350].firstIndex(of:Int(desc.pointee.mSampleRate)) else{throw Failure("Unsupported audio \(String(describing:sample.formatDescription))")}
                let channels=Int(desc.pointee.mChannelsPerFrame)
                let bytes=try sampleBytes(sample)
                var offset=0
                for i in 0..<CMSampleBufferGetNumSamples(sample){
                    let n=CMSampleBufferGetSampleSize(sample,at:i)+7
                    guard n<8192,offset+n-7<=bytes.count else{throw Failure("Invalid AAC packet")}
                    let ts=sample.presentationTimeStamp.seconds+Double(i*1024)/desc.pointee.mSampleRate
                    defer{offset+=n-7}
                    if ts<Double(begin)-0.00001 || ts>=end-0.00001 {continue}
                    var frame=Data([255,241,byte(64|(sr<<2)|(channels>>2)),byte((channels<<6)|(n>>11)),byte(n>>3),byte((n<<5)|31),252])
                    frame.append(bytes[offset..<offset+n-7])
                    units.append(AccessUnit(pts:Int((ts*90000).rounded()),video:false,data:frame))
                }
            }
        }
        if reader.status == .failed {throw reader.error ?? Failure("Read failed")}
        var mux=Transport()
        return mux.mux(units,audio:audio != nil)
    }
}
