// Fast XPU 图标候选生成器
// 用法：swift Scripts/make-icon.swift <输出目录>
// 几何参数取自官方校徽位图实测（1024 基准，中心 512,511），再按 MediaKit 的设计语言重绘：
// 白底 + 单色相蓝渐变（#3995FD → #2B7BF0），扁平、无描边、无阴影、大留白。
import AppKit
import CoreGraphics

let S: CGFloat = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let c1 = CGColor(colorSpace: cs, components: [0x39 / 255.0, 0x95 / 255.0, 0xFD / 255.0, 1])!
let c2 = CGColor(colorSpace: cs, components: [0x2B / 255.0, 0x7B / 255.0, 0xF0 / 255.0, 1])!
let grad = CGGradient(colorsSpace: cs, colors: [c1, c2] as CFArray, locations: [0, 1])!
let white = CGColor(colorSpace: cs, components: [1, 1, 1, 1])!

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

func newCtx() -> CGContext {
    let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8,
                        bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.translateBy(x: 0, y: S)
    ctx.scaleBy(x: 1, y: -1)          // 左上原点，和实测坐标一致
    ctx.setFillColor(white)
    ctx.fill(CGRect(x: 0, y: 0, width: S, height: S))
    return ctx
}

func fillGrad(_ ctx: CGContext, _ path: CGPath) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: S, y: S), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
}

func R(_ dx0: CGFloat, _ dy0: CGFloat, _ dx1: CGFloat, _ dy1: CGFloat,
       s: CGFloat, cx: CGFloat, cy: CGFloat) -> CGRect {
    CGRect(x: cx + dx0 * s, y: cy + dy0 * s, width: (dx1 - dx0) * s, height: (dy1 - dy0) * s)
}

/// 校徽核心（「西」「工」变形 + 圆环 + 锯齿），坐标为官方位图实测值（相对中心）
func drawCore(_ ctx: CGContext, s: CGFloat, cx: CGFloat, cy: CGFloat,
              ring: Bool, bandOuter: CGFloat = 174, color: CGColor? = nil,
              skew: CGFloat = 0) {
    ctx.saveGState()
    var ox = cx, oy = cy
    if skew != 0 {
        // 斜切：顶部向右倾，视觉上像在往前冲
        ctx.translateBy(x: cx, y: cy)
        ctx.concatenate(CGAffineTransform(a: 1, b: 0, c: -tan(skew), d: 1, tx: 0, ty: 0))
        ox = 0; oy = 0
    }
    let p = CGMutablePath()
    // 两条竖条
    p.addRect(R(-65, -134, -20, 136, s: s, cx: ox, cy: oy))
    p.addRect(R(20, -134, 65, 136, s: s, cx: ox, cy: oy))
    // 上下两条横带（外端接圆环外缘）
    p.addRect(R(-bandOuter, -67, -20, -22, s: s, cx: ox, cy: oy))
    p.addRect(R(20, -67, bandOuter, -22, s: s, cx: ox, cy: oy))
    p.addRect(R(-bandOuter, 23, -20, 68, s: s, cx: ox, cy: oy))
    p.addRect(R(20, 23, bandOuter, 68, s: s, cx: ox, cy: oy))
    // 锯齿：每侧上下各两个
    for dy in [(-134.0, -112.0), (-100.0, -78.0), (79.0, 102.0), (113.0, 136.0)] {
        p.addRect(R(-88, dy.0, -65, dy.1, s: s, cx: ox, cy: oy))
        p.addRect(R(65, dy.0, 88, dy.1, s: s, cx: ox, cy: oy))
    }
    if let color {
        ctx.setFillColor(color)
        ctx.addPath(p)
        ctx.fillPath()
    } else {
        fillGrad(ctx, p)
    }

    guard ring else { ctx.restoreGState(); return }
    let ringP = CGMutablePath()
    ringP.addEllipse(in: R(-219, -219, 219, 219, s: s, cx: ox, cy: oy))
    ringP.addEllipse(in: R(-174, -174, 174, 174, s: s, cx: ox, cy: oy))
    for band in [(-235.0, -22.0), (23.0, 235.0)] {
        ctx.saveGState()
        ctx.clip(to: R(-235, band.0, 235, band.1, s: s, cx: ox, cy: oy))
        if let color {
            ctx.setFillColor(color)
            ctx.addPath(ringP)
            ctx.fillPath(using: .evenOdd)
        } else {
            ctx.addPath(ringP)
            ctx.clip(using: .evenOdd)
            ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: S, y: S), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        ctx.restoreGState()
    }
    ctx.restoreGState()
}

/// 速度线：圆角横条，同色渐变 + 透明度递减
func speedLines(_ ctx: CGContext, x: CGFloat, yCenter: CGFloat,
                lines: [(dy: CGFloat, len: CGFloat, alpha: CGFloat)], thick: CGFloat) {
    for l in lines {
        let p = CGPath(roundedRect: CGRect(x: x, y: yCenter + l.dy - thick / 2,
                                            width: l.len, height: thick),
                       cornerWidth: thick / 2, cornerHeight: thick / 2, transform: nil)
        ctx.saveGState()
        ctx.addPath(p)
        ctx.clip()
        ctx.setAlpha(l.alpha)
        ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: S, y: S), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }
}

/// 原版 1.7.0 的粗 X（viewport 108，中心 58,56）
func xPath(s: CGFloat, cx: CGFloat, cy: CGFloat) -> CGPath {
    let pts: [(CGFloat, CGFloat)] = [(35, 33), (49, 33), (58, 47), (67, 33), (81, 33),
                                     (65, 55), (83, 79), (69, 79), (58, 63),
                                     (47, 79), (33, 79), (51, 55)]
    let p = CGMutablePath()
    for (i, pt) in pts.enumerated() {
        let pt2 = CGPoint(x: cx + (pt.0 - 58) * s, y: cy + (pt.1 - 56) * s)
        if i == 0 { p.move(to: pt2) } else { p.addLine(to: pt2) }
    }
    p.closeSubpath()
    return p
}

func pixel(_ ctx: CGContext, x: CGFloat, y: CGFloat, size: CGFloat, r: CGFloat) {
    let p = CGPath(roundedRect: CGRect(x: x, y: y, width: size, height: size),
                   cornerWidth: r, cornerHeight: r, transform: nil)
    fillGrad(ctx, p)
}

func save(_ ctx: CGContext, _ name: String) {
    let img = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: img)
    let data = rep.representation(using: .png, properties: [:])!
    let url = URL(fileURLWithPath: "\(outDir)/\(name)")
    try! data.write(to: url)
    print("wrote \(url.path)")
}

// A：校徽核心 + 圆环
do {
    let ctx = newCtx()
    drawCore(ctx, s: 1.46, cx: 512, cy: 512, ring: true)
    save(ctx, "icon-A.png")
}

// B：核心 + 右上两颗像素方块（MediaKit 语言）
do {
    let ctx = newCtx()
    drawCore(ctx, s: 1.16, cx: 478, cy: 566, ring: true)
    pixel(ctx, x: 706, y: 196, size: 62, r: 16)
    pixel(ctx, x: 790, y: 292, size: 92, r: 24)
    save(ctx, "icon-B.png")
}

// C：原版粗 X + 右下角校徽小徽标
do {
    let ctx = newCtx()
    fillGrad(ctx, xPath(s: 9.6, cx: 426, cy: 438))
    let badge = CGMutablePath()
    badge.addEllipse(in: CGRect(x: 690, y: 690, width: 248, height: 248))
    fillGrad(ctx, badge)
    drawCore(ctx, s: 0.43, cx: 814, cy: 814, ring: true, color: white)
    save(ctx, "icon-C.png")
}

// D：只留「西/工」骨架，去掉圆环
do {
    let ctx = newCtx()
    drawCore(ctx, s: 2.05, cx: 512, cy: 512, ring: false, bandOuter: 152)
    save(ctx, "icon-D.png")
}

// A1：斜切 12° + 左侧三条速度线
do {
    let ctx = newCtx()
    drawCore(ctx, s: 1.22, cx: 600, cy: 512, ring: true, skew: 0.21)
    speedLines(ctx, x: 96, yCenter: 512,
               lines: [(-150, 110, 0.45), (0, 170, 1.0), (150, 110, 0.45)], thick: 44)
    save(ctx, "icon-A1.png")
}

// A2：斜切 + 速度线 + 右上两颗像素方块（MediaKit 语言）
do {
    let ctx = newCtx()
    drawCore(ctx, s: 1.12, cx: 566, cy: 556, ring: true, skew: 0.21)
    speedLines(ctx, x: 88, yCenter: 556,
               lines: [(-138, 100, 0.45), (0, 156, 1.0), (138, 100, 0.45)], thick: 40)
    pixel(ctx, x: 716, y: 168, size: 58, r: 15)
    pixel(ctx, x: 792, y: 262, size: 86, r: 22)
    save(ctx, "icon-A2.png")
}

// A3：不斜切 + 右侧三条渐隐拖尾
do {
    let ctx = newCtx()
    drawCore(ctx, s: 1.28, cx: 446, cy: 512, ring: true)
    speedLines(ctx, x: 768, yCenter: 512,
               lines: [(-140, 100, 0.45), (0, 160, 1.0), (140, 100, 0.45)], thick: 44)
    save(ctx, "icon-A3.png")
}

// 2×2 对比图
do {
    let names = ["icon-A.png", "icon-A1.png", "icon-A2.png", "icon-A3.png"]
    let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8,
                        bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(colorSpace: cs, components: [0.96, 0.96, 0.97, 1])!)
    ctx.fill(CGRect(x: 0, y: 0, width: S, height: S))
    for (i, n) in names.enumerated() {
        let img = NSImage(contentsOf: URL(fileURLWithPath: "\(outDir)/\(n)"))!
        let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let col = CGFloat(i % 2), row = CGFloat(i / 2)
        let side: CGFloat = 480
        let x = 16 + col * (side + 16), y = 16 + row * (side + 16)
        ctx.draw(cg, in: CGRect(x: x, y: S - y - side, width: side, height: side))
    }
    let img = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: img)
    let data = rep.representation(using: .png, properties: [:])!
    let url = URL(fileURLWithPath: "\(outDir)/icons-compare.png")
    try! data.write(to: url)
    print("wrote \(url.path)")
}
