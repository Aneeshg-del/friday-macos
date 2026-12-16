import AppKit
import ImageIO
import UniformTypeIdentifiers
let input = URL(fileURLWithPath:CommandLine.arguments[1])
let out = URL(fileURLWithPath:CommandLine.arguments[2])
try FileManager.default.createDirectory(at:out,withIntermediateDirectories:true)
let frames = try FileManager.default.contentsOfDirectory(at:input,includingPropertiesForKeys:nil).filter{$0.pathExtension=="png"}.sorted{$0.path<$1.path}
let gif = CGImageDestinationCreateWithURL(out.appendingPathComponent("Lifecycle.gif") as CFURL,UTType.gif.identifier as CFString,144,nil)!
CGImageDestinationSetProperties(gif,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
let stamps = try String(contentsOf:input.appendingPathComponent("timestamps.txt"),encoding:.utf8).split(separator:"\n").compactMap { Double($0) }
precondition(stamps.count == 144)
var i = 0
for url in frames {
    try autoreleasepool {
        if url.lastPathComponent.hasPrefix("frame") {
            let src = CGImageSourceCreateWithURL(url as CFURL,nil)!
            let frame = CGImageSourceCreateThumbnailAtIndex(src,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:440] as CFDictionary)!
            let duration = stamps[min(i+1,143)] - stamps[min(i,142)]
            i += 1
            CGImageDestinationAddImage(gif,frame,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:duration]] as CFDictionary)
        } else {
            try Data(contentsOf:url).write(to:out.appendingPathComponent(url.lastPathComponent))
        }
    }
}
precondition(CGImageDestinationFinalize(gif))
