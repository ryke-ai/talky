import Cocoa
let folder = ".build.noindex/Talky.iconset"
try FileManager.default.createDirectory(atPath:folder,withIntermediateDirectories:true)
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let n = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        let context = NSGraphicsContext(bitmapImageRep:bitmap)!
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x:CGFloat(n)/100,y:CGFloat(n)/100)
        let tile = NSBezierPath(roundedRect:NSRect(x:8,y:8,width:84,height:84),xRadius:21,yRadius:21)
        NSGradient(colors:[NSColor(srgbRed:0.06,green:0.055,blue:0.17,alpha:1),NSColor(srgbRed:0.17,green:0.16,blue:0.39,alpha:1)])!.draw(in:tile,angle:75)
        NSColor.white.withAlphaComponent(0.18).setStroke()
        tile.lineWidth = 0.8
        tile.stroke()
        for (i,h) in [17,34,52,29,18].enumerated() {
            let bar = NSBezierPath(roundedRect:NSRect(x:22+i*12,y:50-h/2+(i==3 ? 5:0),width:8,height:h),xRadius:4,yRadius:4)
            NSGradient(starting:NSColor(srgbRed:0.24,green:0.58,blue:1,alpha:1),ending:NSColor(srgbRed:0.48,green:1,blue:0.83,alpha:1))!.draw(in:bar,angle:90)
        }
        NSGraphicsContext.current = nil
        try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"\(folder)/icon_\(size)x\(size)\(scale==2 ? "@2x":"").png"))
    }
}
