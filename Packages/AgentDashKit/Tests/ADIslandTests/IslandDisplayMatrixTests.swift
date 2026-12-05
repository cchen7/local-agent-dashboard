import ADIsland
import Foundation
import Testing

private struct Mode: Sendable {
    let name: String
    let x,y,width,height: Double
    let bottomReserve: Double
    let expectedOpenWidth,expectedLeftWidth,expectedOpenHeight,expectedBottomHeight: Double
    let notchOffset: Double?
}

// These are modeled work areas, not measurements of attached hardware. The
// deep bottom reservation intentionally exercises the visible-frame bound.
private let modes: [Mode] = [
    .init(name:"1024 × 640",x:0,y:0,width:1024,height:640,bottomReserve:128,
          expectedOpenWidth:992,expectedLeftWidth:952,expectedOpenHeight:512,expectedBottomHeight:500,notchOffset:nil),
    .init(name:"1280 × 800",x:0,y:0,width:1280,height:800,bottomReserve:160,
          expectedOpenWidth:1248,expectedLeftWidth:1208,expectedOpenHeight:640,expectedBottomHeight:628,notchOffset:nil),
    .init(name:"1512 × 982",x:0,y:0,width:1512,height:982,bottomReserve:196,
          expectedOpenWidth:1480,expectedLeftWidth:1440,expectedOpenHeight:785.6,expectedBottomHeight:774,notchOffset:4),
    .init(name:"1728 × 1117",x:0,y:0,width:1728,height:1117,bottomReserve:223,
          expectedOpenWidth:1696,expectedLeftWidth:1656,expectedOpenHeight:893.6,expectedBottomHeight:882,notchOffset:-7),
    .init(name:"2560 × 1440 external",x:-2560,y:105,width:2560,height:1440,bottomReserve:288,
          expectedOpenWidth:2528,expectedLeftWidth:2488,expectedOpenHeight:1152,expectedBottomHeight:1140,notchOffset:nil),
    .init(name:"external-only geometry",x:370,y:-210,width:2560,height:1440,bottomReserve:288,
          expectedOpenWidth:2528,expectedLeftWidth:2488,expectedOpenHeight:1152,expectedBottomHeight:1140,notchOffset:nil),
]

@Test("ISL-87: modeled work areas protect Dock clearance, notch anchor and screen bounds", arguments: modes)
private func modeledDisplayMatrix(_ mode: Mode) {
    let display=CGRect(x:mode.x,y:mode.y,width:mode.width,height:mode.height)
    let topReserve: CGFloat = mode.notchOffset == nil ? 24 : 38
    let center=display.midX + (mode.notchOffset ?? 0)
    let workAreas: [(label: Comment, visible: CGRect, maximum: CGSize)] = [
        ("hidden Dock",
         CGRect(x:display.minX,y:display.minY,width:display.width,height:display.height-topReserve),
         CGSize(width:mode.expectedOpenWidth,height:mode.expectedOpenHeight)),
        ("left Dock",
         CGRect(x:display.minX+72,y:display.minY,width:display.width-72,height:display.height-topReserve),
         CGSize(width:mode.expectedLeftWidth,height:mode.expectedOpenHeight)),
        ("bottom Dock",
         CGRect(x:display.minX,y:display.minY+mode.bottomReserve,width:display.width,height:display.height-topReserve-mode.bottomReserve),
         CGSize(width:mode.expectedOpenWidth,height:mode.expectedBottomHeight)),
    ]
    for (label,visible,maximum) in workAreas {
        let fit=IslandFit(display:display,visible:visible,center:center,desired:.init(width:4000,height:4000)).frame
        #expect(abs(fit.width-maximum.width)<0.001,label)
        #expect(abs(fit.height-maximum.height)<0.001,label)
        #expect(display.contains(fit),label)
        #expect(fit.maxY==display.maxY,label)
        #expect(fit.minY>=visible.minY+12,label)
        #expect(fit.minX>=visible.minX && fit.maxX<=visible.maxX,label)

        // Ordinary panel widths do not collide with these modeled side Docks.
        for width:CGFloat in [600,660,700] {
            let centered=IslandFit(display:display,visible:visible,center:center,desired:.init(width:width,height:460)).frame
            #expect(centered.size==CGSize(width:width,height:460),label)
            #expect(abs(centered.midX-center)<=2,label)
            #expect(centered.minX>=visible.minX && centered.maxX<=visible.maxX,label)
        }
    }
}
