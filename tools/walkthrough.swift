import AVFoundation
import AppKit
let url=URL(fileURLWithPath:"build/walkthrough.mp4")
let writer=try AVAssetWriter(outputURL:url,fileType:.mp4)
let input=AVAssetWriterInput(mediaType:.video,outputSettings:[AVVideoCodecKey:AVVideoCodecType.h264,AVVideoWidthKey:1280,AVVideoHeightKey:720])
let adapter=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,kCVPixelBufferWidthKey as String:1280,kCVPixelBufferHeightKey as String:720])
writer.add(input)
guard writer.startWriting() else {fatalError(writer.error!.localizedDescription)}
writer.startSession(atSourceTime:.zero)
let steps=[
 ("mac","Connect your TV","Open Castroom on Android TV. On your Mac, check the TV address and enter the six digits shown on the TV.",[32,105,320,70]),
 ("mac","Choose what to share","Drop videos or photos into Castroom and press Play on TV. Choose Share folder to browse from the couch.",[32,190,466,90]),
 ("library","Build a queue","Press OK to play. Press Right to queue a title or Left to remove it. Only the media you select is shared.",[]),
 ("player","Use your remote","OK pauses and resumes. Tap Left or Right to skip 10 seconds. Hold to scan. Press Down for controls.",[]),
 ("settings","Adjust playback","Press Menu or Down twice for speed, captions and available audio tracks. Watch Next is optional.",[]),
 ("mac","Mirror a window","With the TV code entered, click Mirror screen. Choose a window or display in macOS. Click Stop mirroring to end. Video only, macOS 14+.",[350,24,152,36])
]
let shots=steps.map{ NSImage(contentsOfFile:"docs/screenshots/"+$0.0+".png")! }
for i in 0..<540 {
 while !input.isReadyForMoreMediaData {if writer.status == .failed {fatalError(writer.error!.localizedDescription)};usleep(4000)}
 var p:CVPixelBuffer?
 CVPixelBufferPoolCreatePixelBuffer(nil,adapter.pixelBufferPool!,&p)
 let b=p!
 CVPixelBufferLockBaseAddress(b,[])
 let ctx=CGContext(data:CVPixelBufferGetBaseAddress(b),width:1280,height:720,bitsPerComponent:8,bytesPerRow:CVPixelBufferGetBytesPerRow(b),space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue|CGBitmapInfo.byteOrder32Little.rawValue)!
 autoreleasepool {
    NSGraphicsContext.current=NSGraphicsContext(cgContext:ctx,flipped:false)
    let n=i/90, t=CGFloat(i%90)/90
    let step=steps[n], shot=shots[n]
    let mint=NSColor(srgbRed:0.45,green:0.93,blue:0.83,alpha:1)
    NSColor(srgbRed:0.028,green:0.046,blue:0.095,alpha:1).setFill()
    NSRect(x:0,y:0,width:1280,height:720).fill()
    func label(_ text:String,_ y:CGFloat,_ size:CGFloat,_ color:NSColor,_ weight:NSFont.Weight){
        let p=NSMutableParagraphStyle()
        p.lineSpacing=7
        (text as NSString).draw(with:NSRect(x:52,y:y-300,width:420,height:300),options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:[.font:NSFont.systemFont(ofSize:size,weight:weight),.foregroundColor:color,.paragraphStyle:p])
    }
    label("CASTROOM     /     0"+String(n+1)+"   OF   06",602,19,mint,.bold)
    label(step.1,493,35,.white,.bold)
    label(step.2,410,25,NSColor(white:0.85,alpha:1),.regular)
    let scale=min(748/shot.size.width,600/shot.size.height)*(0.98+0.02*t)
    let w=shot.size.width*scale,h=shot.size.height*scale
    let r=NSRect(x:880-w/2,y:360-h/2,width:w,height:h)
    shot.draw(in:r)
    mint.set()
    if step.3.count==4 {
        let a=step.3.map{CGFloat($0)*w/530}
        let outline=NSBezierPath(roundedRect:NSRect(x:r.minX+a[0],y:r.maxY-a[1]-a[3],width:a[2],height:a[3]).insetBy(dx:-4,dy:-4),xRadius:12,yRadius:12)
        outline.lineWidth=3;outline.stroke()
    }
    NSRect(x:52,y:70,width:390*(CGFloat(n)+t)/6,height:5).fill()
    NSGraphicsContext.current=nil
 }
 CVPixelBufferUnlockBaseAddress(b,[])
 if !adapter.append(b,withPresentationTime:CMTime(value:Int64(i),timescale:15)){fatalError("append")}
}
input.markAsFinished()
let done=DispatchSemaphore(value:0)
writer.finishWriting {done.signal()}
done.wait()
guard writer.status == .completed else {fatalError("Encoding failed")}
