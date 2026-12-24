#if os(macOS)
import AppKit
import ScreenCaptureKit
import VideoToolbox
import AVFoundation

@available(macOS 14.0,*)
final class Mirror: NSObject, SCContentSharingPickerObserver, SCStreamDelegate, SCStreamOutput {
    let relay=FrameRelay()
    private var capture:SCStream?
    private let work=DispatchQueue(label:"castroom.screen")
    var audio=false
    private var encoder:VTCompressionSession?
    private let audioQueue=DispatchQueue(label:"castroom.audio")
    var started:(()->Void)?
    var ended:((String)->Void)?
    private var active=false
    private var timer:DispatchSourceTimer?
    private var latest:CVPixelBuffer?
    private var lastChange=0.0
    private var lastSent=0.0
    func present(){
        let picker=SCContentSharingPicker.shared
        var choices=SCContentSharingPickerConfiguration()
        choices.allowedPickerModes=[.singleWindow,.singleDisplay]
        choices.allowsChangingSelectedContent=false
        picker.defaultConfiguration=choices;picker.add(self);picker.isActive=true
        active=true;picker.present()
    }
    func close(){
        guard active else{return}
        active=false;relay.finish()
        work.async { [self] in
            timer?.cancel();timer=nil;latest=nil
            if let encoder {VTCompressionSessionInvalidate(encoder)}
            encoder=nil
        }
        SCContentSharingPicker.shared.remove(self)
        SCContentSharingPicker.shared.isActive=false
        capture?.stopCapture(completionHandler:nil);capture=nil
    }
    private func finish(_ reason:String){
        DispatchQueue.main.async{[weak self] in
            guard let self=self,self.active else{return}
            self.close();self.ended?(reason)
        }
    }
    func contentSharingPicker(_ picker:SCContentSharingPicker,didCancelFor stream:SCStream?){finish("Screen selection cancelled.")}
    func contentSharingPickerStartDidFailWithError(_ error:Error){finish(error.localizedDescription)}
    func stream(_ stream:SCStream,didStopWithError error:Error){finish("Screen sharing ended.")}
    func contentSharingPicker(_ picker:SCContentSharingPicker,didUpdateWith filter:SCContentFilter,for stream:SCStream?){
        start(filter)
    }
    #if CASTROOM_TEST
    func testWindow(_ filter:SCContentFilter){active=true;start(filter)}
    #endif
    private func start(_ filter:SCContentFilter){
        DispatchQueue.main.async{[weak self] in
            guard let self=self,self.active,self.capture==nil else{return}
            let config=SCStreamConfiguration()
            let size=filter.contentRect.size
            let ratio=min(1920/max(1,size.width),1080/max(1,size.height))
            config.width=max(2,Int((size.width*ratio/2).rounded())*2);config.height=max(2,Int((size.height*ratio/2).rounded())*2)
            config.minimumFrameInterval=CMTime(value:1,timescale:60)
            config.queueDepth=3;config.showsCursor=true;config.capturesAudio=self.audio
            config.sampleRate=48000;config.channelCount=2
            config.pixelFormat=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            self.relay.configure(width:config.width,height:config.height)
            var codec:VTCompressionSession?
            let result=VTCompressionSessionCreate(allocator:nil,width:Int32(config.width),height:Int32(config.height),codecType:kCMVideoCodecType_H264,encoderSpecification:nil,imageBufferAttributes:nil,compressedDataAllocator:nil,outputCallback:nil,refcon:nil,compressionSessionOut:&codec)
            guard result==0,let codec else{self.finish("Cannot create screen encoder");return}
            self.encoder=codec
            let properties:[CFString:Any]=[kVTCompressionPropertyKey_RealTime:true,kVTCompressionPropertyKey_AllowFrameReordering:false,kVTCompressionPropertyKey_AverageBitRate:5500000,kVTCompressionPropertyKey_ExpectedFrameRate:30,kVTCompressionPropertyKey_MaxKeyFrameInterval:30,kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration:1]
            guard VTSessionSetProperties(codec,propertyDictionary:properties as CFDictionary)==0 else{self.finish("Screen encoder unavailable");return}
            let timer=DispatchSource.makeTimerSource(queue:self.work)
            self.timer=timer
            timer.schedule(deadline:.now(),repeating:.nanoseconds(33_333_333),leeway:.milliseconds(1))
            timer.setEventHandler{[weak self] in self?.sendFrame()}
            timer.resume()
            let sc=SCStream(filter:filter,configuration:config,delegate:self)
            self.capture=sc
            do{
                if self.audio {try sc.addStreamOutput(self,type:.audio,sampleHandlerQueue:self.audioQueue)}
                try sc.addStreamOutput(self,type:.screen,sampleHandlerQueue:self.work)
                sc.startCapture{error in
                    if let error=error{self.finish(error.localizedDescription)}
                    else {DispatchQueue.main.async{if self.active{self.started?()}}}
                }
            }catch{self.finish(error.localizedDescription)}
        }
    }
    func stream(_ stream:SCStream,didOutputSampleBuffer buffer:CMSampleBuffer,of type:SCStreamOutputType){
        if type == .audio {sendAudio(buffer);return}
        guard type == .screen,buffer.isValid,let pixels=buffer.imageBuffer,
            let attachments=CMSampleBufferGetSampleAttachmentsArray(buffer,createIfNecessary:false) as? [[SCStreamFrameInfo:Any]],
            let value=attachments.first?[.status] as? Int,SCFrameStatus(rawValue:value) == .complete else{return}
        latest=pixels
        lastChange=ProcessInfo.processInfo.systemUptime
    }
    // Pace output independently of the display refresh rate. Refresh still
    // windows once per second so a reconnect can always see a sync frame.
    private func sendFrame(){
        guard let pixels=latest,let encoder else{return}
        let now=ProcessInfo.processInfo.systemUptime
        let sync=relay.needsSync
        guard sync || now-lastChange<0.1 || now-lastSent>=1 else{return}
        lastSent=now
        let result=VTCompressionSessionEncodeFrame(encoder,imageBuffer:pixels,presentationTimeStamp:CMTime(seconds:now,preferredTimescale:90000),duration:CMTime(value:1,timescale:30),frameProperties:sync ? [kVTEncodeFrameOptionKey_ForceKeyFrame:true] as CFDictionary:nil,infoFlagsOut:nil){[weak self] status,_,sample in
            guard status==0,let sample else{return}
            let flags=CMSampleBufferGetSampleAttachmentsArray(sample,createIfNecessary:false) as? [[CFString:Any]]
            let key=flags?.first?[kCMSampleAttachmentKey_NotSync] as? Bool != true
            let unit=Encoder()
            unit.accept(sample,includeHeaders:key)
            if let frame=unit.frames.first {self?.relay.push(frame.data,sync:key)}
        }
        if result != 0 {finish("Screen encoding failed")}
    }
    private func sendAudio(_ sample:CMSampleBuffer){
        guard sample.isValid,let desc=sample.formatDescription else{return}
        let fmt=AVAudioFormat(cmAudioFormatDescription:desc)
        guard fmt.commonFormat == .pcmFormatFloat32,
              fmt.channelCount==2,fmt.sampleRate==48000,sample.numSamples>0 else{return}
        try? sample.withAudioBufferList { list,_ in
            guard list.count==(fmt.isInterleaved ? 1:2) else{return}
            var pcm=[Int16](repeating:0,count:sample.numSamples*2)
            for channel in 0..<2 {
                let b=list[fmt.isInterleaved ? 0:channel]
                guard let data=b.mData,Int(b.mDataByteSize)>=sample.numSamples*(fmt.isInterleaved ? 8:4) else{return}
                let values=data.assumingMemoryBound(to:Float.self)
                for i in 0..<sample.numSamples {
                    let f=values[fmt.isInterleaved ? i*2+channel:i]
                    pcm[2*i+channel]=Int16(max(-1,min(1,f))*32767)
                }
            }
            relay.push(pcm.withUnsafeBytes{Data($0)},sync:false,audio:true)
        }
    }
}
#endif
