#if os(macOS)
import AppKit
import ScreenCaptureKit
import CoreImage

@available(macOS 14.0,*)
final class Mirror: NSObject, SCContentSharingPickerObserver, SCStreamDelegate, SCStreamOutput {
    let relay=FrameRelay()
    private var capture:SCStream?
    private let work=DispatchQueue(label:"castroom.screen")
    private let context=CIContext(options:[.cacheIntermediates:false])
    var started:(()->Void)?
    var ended:((String)->Void)?
    private var active=false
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
        DispatchQueue.main.async{[weak self] in
            guard let self=self,self.active,self.capture==nil else{return}
            let config=SCStreamConfiguration()
            let size=filter.contentRect.size
            let ratio=min(1280/max(1,size.width),720/max(1,size.height))
            config.width=max(2,Int(size.width*ratio));config.height=max(2,Int(size.height*ratio))
            config.minimumFrameInterval=CMTime(value:1,timescale:15)
            config.queueDepth=3;config.showsCursor=true;config.capturesAudio=false
            let sc=SCStream(filter:filter,configuration:config,delegate:self)
            self.capture=sc
            do{
                try sc.addStreamOutput(self,type:.screen,sampleHandlerQueue:self.work)
                sc.startCapture{error in
                    if let error=error{self.finish(error.localizedDescription)}
                    else {DispatchQueue.main.async{if self.active{self.started?()}}}
                }
            }catch{self.finish(error.localizedDescription)}
        }
    }
    func stream(_ stream:SCStream,didOutputSampleBuffer buffer:CMSampleBuffer,of type:SCStreamOutputType){
        guard type == .screen,buffer.isValid,let pixels=buffer.imageBuffer,
            let attachments=CMSampleBufferGetSampleAttachmentsArray(buffer,createIfNecessary:false) as? [[SCStreamFrameInfo:Any]],
            let value=attachments.first?[.status] as? Int,SCFrameStatus(rawValue:value) == .complete else{return}
        autoreleasepool {
            let image=CIImage(cvPixelBuffer:pixels)
            if let data=context.jpegRepresentation(of:image,colorSpace:CGColorSpaceCreateDeviceRGB(),options:[CIImageRepresentationOption(rawValue:kCGImageDestinationLossyCompressionQuality as String):0.62]){
                relay.push(data)
            }
        }
    }
}
#endif
