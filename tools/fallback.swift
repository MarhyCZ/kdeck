import AppKit
let dir = URL(fileURLWithPath:".build/Kdeck.iconset")
try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
let layers = try ["back","front"].map { name -> String in
    let svg = try String(contentsOfFile:"Icon/AppIcon.icon/Assets/\(name).svg",encoding:.utf8)
    return String(svg.split(separator:"\n")[1])
}
let svg = """
<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024">
<defs><linearGradient id="ocean" x1="0" x2="0.35" y1="0" y2="1">
<stop offset="0" stop-color="#48bcff"/><stop offset="1" stop-color="#123ac7"/>
</linearGradient></defs>
<rect x="100" y="100" width="824" height="824" rx="188" fill="url(#ocean)"/>
<g opacity=".74">\(layers[0])</g>\(layers[1])
</svg>
"""
let image = NSImage(data:Data(svg.utf8))!
for n in [16,32,128,256,512] {
    for scale in [1,2] {
        let size = n*scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:size,pixelsHigh:size,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:bitmap)
        image.draw(in:NSRect(x:0,y:0,width:size,height:size))
        NSGraphicsContext.restoreGraphicsState()
        let file = "icon_\(n)x\(n)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using:.png,properties:[:])!.write(to:dir.appending(path:file))
    }
}
func chunk(_ type:String, _ bytes:Data) -> Data {
    var length = UInt32(bytes.count+8).bigEndian
    return Data(type.utf8) + withUnsafeBytes(of:&length) { Data($0) } + bytes
}
var icons = Data()
for (n, code, retina) in [(16,"icp4","ic11"),(32,"icp5","ic12"),(128,"ic07","ic13"),(256,"ic08","ic14"),(512,"ic09","ic10")] {
    for (suffix, tag) in [("",code),("@2x",retina)] {
        let bytes = try Data(contentsOf:dir.appending(path:"icon_\(n)x\(n)\(suffix).png"))
        icons += chunk(tag,bytes)
    }
}
try chunk("icns",icons).write(to:URL(fileURLWithPath:"Resources/AppIcon.icns"))
