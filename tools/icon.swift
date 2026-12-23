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
        // The macOS icon grid: an 80 % tile with a soft shadow.
        let tile = NSBezierPath(roundedRect:NSRect(x:10,y:10,width:80,height:80),xRadius:18,yRadius:18)
        let indigo = NSColor(srgbRed:0.27,green:0.20,blue:0.80,alpha:1)
        NSGraphicsContext.saveGraphicsState()
        // Shadows are measured in pixels, not in the scaled coordinates.
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width:0,height:-CGFloat(n)/100)
        shadow.shadowBlurRadius = CGFloat(n)/50
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
        shadow.set()
        indigo.setFill()
        tile.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(starting:indigo,ending:NSColor(srgbRed:0.16,green:0.62,blue:1,alpha:1))!.draw(in:tile,angle:90)
        // The same five bars as the menu bar icon.
        for (i,h) in [6.0,11,16,10,6].enumerated() {
            let bar = NSBezierPath(roundedRect:NSRect(x:23.5+Double(i)*11.5,y:50-h*3.1/2,width:7,height:h*3.1),xRadius:3.5,yRadius:3.5)
            NSGradient(starting:NSColor(srgbRed:0.9,green:0.95,blue:1,alpha:1),ending:.white)!.draw(in:bar,angle:90)
        }
        NSGraphicsContext.current = nil
        try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"\(folder)/icon_\(size)x\(size)\(scale==2 ? "@2x":"").png"))
    }
}
