import Foundation
import AVFoundation

// Session-owned temporary files. Never write next to the originals.
final class Preparation: @unchecked Sendable {
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent("Castroom-"+UUID().uuidString)
    private let lock=NSLock()
    private var cancelled=false
    func cancel(){lock.lock();cancelled=true;lock.unlock()}
    func check() throws {
        lock.lock();defer{lock.unlock()}
        if cancelled {throw Failure("Preparation cancelled.")}
    }
    func clean(){try? FileManager.default.removeItem(at:folder)}
    deinit{clean()}
    func run(_ files:[URL],preset:String,progress:(String)->Void)throws->[URL] {
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        var result=[URL]()
        for (i,url) in files.enumerated(){
            try check()
            if try Item(url).photo {result.append(url);continue}
            let asset=AVURLAsset(url:url)
            let dir=folder.appendingPathComponent(String(i))
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            guard let job=AVAssetExportSession(asset:asset,presetName:preset),job.supportedFileTypes.contains(.mp4) else {throw Failure("Cannot convert "+url.lastPathComponent)}
            let output=dir.appendingPathComponent(url.deletingPathExtension().lastPathComponent).appendingPathExtension("mp4")
            job.outputURL=output;job.outputFileType = .mp4;job.shouldOptimizeForNetworkUse=true
            let done=DispatchSemaphore(value:0)
            job.exportAsynchronously{done.signal()}
            while done.wait(timeout:.now()+0.5) == .timedOut {
                do{try check()}catch{job.cancelExport();done.wait();throw error}
                progress("Preparing \(i+1) of \(files.count)   •   \(Int(job.progress*100))%")
            }
            guard job.status == .completed else {throw Failure(job.error?.localizedDescription ?? "Could not prepare the movie.")}
            result.append(output)
        }
        return result
    }
}
