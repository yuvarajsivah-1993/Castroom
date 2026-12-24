import AVFoundation
let url=URL(fileURLWithPath:"build/3.mp4")
let writer=try AVAssetWriter(outputURL:url,fileType:.mp4)
let input=AVAssetWriterInput(mediaType:.video,outputSettings:[AVVideoCodecKey:AVVideoCodecType.h264,AVVideoWidthKey:640,AVVideoHeightKey:360])
let adapter=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,kCVPixelBufferWidthKey as String:640,kCVPixelBufferHeightKey as String:360])
writer.add(input)
guard writer.startWriting() else {fatalError(writer.error!.localizedDescription)}
writer.startSession(atSourceTime:.zero)
for i in 0..<900 {
 while !input.isReadyForMoreMediaData {if writer.status == .failed {fatalError(writer.error!.localizedDescription)};usleep(4000)}
 var p:CVPixelBuffer?
 CVPixelBufferPoolCreatePixelBuffer(nil,adapter.pixelBufferPool!,&p)
 let b=p!
 CVPixelBufferLockBaseAddress(b,[])
 let ctx=CGContext(data:CVPixelBufferGetBaseAddress(b),width:640,height:360,bitsPerComponent:8,bytesPerRow:CVPixelBufferGetBytesPerRow(b),space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue|CGBitmapInfo.byteOrder32Little.rawValue)!
 ctx.setFillColor(red:0.08,green:0.1,blue:0.18,alpha:1);ctx.fill(CGRect(x:0,y:0,width:640,height:360))
 ctx.setFillColor(red:0.2,green:0.9,blue:0.7,alpha:1);ctx.fill(CGRect(x:0,y:150,width:i*640/900,height:60))
 CVPixelBufferUnlockBaseAddress(b,[])
 if !adapter.append(b,withPresentationTime:CMTime(value:Int64(i),timescale:15)){fatalError("append")}
}
input.markAsFinished()
let done=DispatchSemaphore(value:0)
writer.finishWriting {done.signal()}
done.wait()
print(writer.status.rawValue)
