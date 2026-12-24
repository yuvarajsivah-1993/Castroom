import Foundation
import UniformTypeIdentifiers

struct Catalog {
    var files:[URL]=[]
    var items:[Item]=[]
    var manifest=Data()
    let adaptive:Bool
    let folder:URL?
    init(_ urls:[URL],adaptive:Bool,folder:URL?)throws {
        self.adaptive=adaptive;self.folder=folder
        if urls.isEmpty {
            manifest=Data(#"[{"name":"Shared screen","photo":false,"screen":true}]"#.utf8)
        }else{try add(urls,initial:true)}
    }
    static func subtitle(_ file:URL)->URL?{
        let caption=file.deletingPathExtension().appendingPathExtension("srt")
        guard caption.resolvingSymlinksInPath().path==caption.path,
              let v=try? caption.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey]),
              v.isRegularFile==true,(v.fileSize ?? Int.max)<=2_000_000 else{return nil}
        return caption
    }
    static func scan(_ root:URL)throws->[URL] {
        let fm=FileManager.default
        let folder=root.resolvingSymlinksInPath().standardizedFileURL
        let keys:[URLResourceKey]=[.isDirectoryKey,.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey,.isReadableKey]
        guard let it=fm.enumerator(at:folder,includingPropertiesForKeys:keys,options:[.skipsPackageDescendants,.skipsHiddenFiles]) else{throw Failure("Cannot read the selected folder.")}
        var output=[URL]()
        for case let file as URL in it {
            guard let attr=try? file.resourceValues(forKeys:Set(keys)),attr.isSymbolicLink != true else{it.skipDescendants();continue}
            guard attr.isRegularFile==true,(try? Item(file)) != nil else{continue}
            output.append(file)
            if output.count>5000 {throw Failure("Choose a smaller folder (up to 5,000 media files).")}
        }
        if output.isEmpty {throw Failure("No readable media found in the selected folder.")}
        return output.sorted{$0.path.localizedStandardCompare($1.path) == .orderedAscending}
    }
    mutating func add(_ urls:[URL],initial:Bool=false)throws {
        guard !urls.isEmpty,files.count+urls.count<=5000 else{throw Failure("Select between 1 and 5,000 files.")}
        for url in urls {
            let canonical=url.standardizedFileURL.resolvingSymlinksInPath()
            var item=try Item(url)
            item.adaptive=adaptive && !item.photo && ["mov","mp4","m4v"].contains(url.pathExtension.lowercased())
            if let folder=folder,initial {
                let parent=folder.standardizedFileURL.resolvingSymlinksInPath()
                guard canonical.path.hasPrefix(parent.path+"/") else{throw Failure("Folder changed. Select it again.")}
                item.subtitles = !item.photo && Self.subtitle(canonical) != nil
                item.folder=parent.lastPathComponent+String(canonical.deletingLastPathComponent().path.dropFirst(parent.path.count))
            }
            files.append(canonical);items.append(item)
        }
        manifest=try JSONEncoder().encode(items)
    }
}
