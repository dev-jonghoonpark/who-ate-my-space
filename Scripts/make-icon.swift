// 앱 아이콘 원본(1024×1024 PNG)을 그린다.
// 사용법: swift Scripts/make-icon.swift <출력.png>
// 디자인: 트리맵 타일이 담긴 둥근 사각형을, 누군가 오른쪽 위를 한 입 베어 먹은 모양.
import AppKit
import CoreGraphics

let canvas: CGFloat = 1024
let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon-1024.png"

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(canvas), height: Int(canvas), bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

// macOS 아이콘 격자: 1024 캔버스 안의 824×824 둥근 사각형.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)

// 한 입 베어 문 자국: 오른쪽 위 모서리를 따라 겹친 원 세 개.
let bite = CGMutablePath()
for (x, y, r) in [(948.0, 742.0, 104.0), (872.0, 872.0, 112.0), (742.0, 948.0, 104.0)] {
    bite.addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
}
let shape = bodyPath.subtracting(bite, using: .winding)

// 그림자
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0, 0, 0, 0.35))
ctx.addPath(shape)
ctx.setFillColor(color(0.13, 0.14, 0.16))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(shape)
ctx.clip()

// 배경
let background = CGGradient(colorsSpace: space, colors: [color(0.20, 0.22, 0.26), color(0.10, 0.11, 0.13)] as CFArray,
                            locations: [0, 1])!
ctx.drawLinearGradient(background, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])

// 트리맵 타일 (앱의 파일 종류 색상). 좌표는 내용 영역 기준 0…1, y는 위에서 아래로.
let content = body.insetBy(dx: 64, dy: 64)
let gap: CGFloat = 14
let tiles: [(CGRect, CGColor)] = [
    (CGRect(x: 0.00, y: 0.00, width: 0.56, height: 0.62), color(0.30, 0.69, 0.49)), // 이미지
    (CGRect(x: 0.56, y: 0.00, width: 0.44, height: 0.40), color(0.85, 0.37, 0.34)), // 동영상
    (CGRect(x: 0.56, y: 0.40, width: 0.44, height: 0.22), color(0.95, 0.70, 0.27)), // 코드
    (CGRect(x: 0.00, y: 0.62, width: 0.34, height: 0.38), color(0.31, 0.55, 0.85)), // 문서
    (CGRect(x: 0.34, y: 0.62, width: 0.38, height: 0.38), color(0.55, 0.43, 0.78)), // 오디오
    (CGRect(x: 0.72, y: 0.62, width: 0.28, height: 0.20), color(0.40, 0.78, 0.82)), // 앱
    (CGRect(x: 0.72, y: 0.82, width: 0.28, height: 0.18), color(0.78, 0.55, 0.32)), // 압축
]
for (unit, fill) in tiles {
    let rect = CGRect(
        x: content.minX + unit.minX * content.width,
        y: content.maxY - unit.maxY * content.height,
        width: unit.width * content.width,
        height: unit.height * content.height
    ).insetBy(dx: gap / 2, dy: gap / 2)
    let path = CGPath(roundedRect: rect, cornerWidth: 26, cornerHeight: 26, transform: nil)

    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    ctx.setFillColor(fill)
    ctx.fill(rect)
    // 위쪽은 살짝 밝게, 아래쪽은 살짝 어둡게.
    let shade = CGGradient(colorsSpace: space, colors: [color(1, 1, 1, 0.16), color(0, 0, 0, 0.12)] as CFArray,
                           locations: [0, 1])!
    ctx.drawLinearGradient(shade, start: CGPoint(x: 0, y: rect.maxY), end: CGPoint(x: 0, y: rect.minY), options: [])
    ctx.restoreGState()
}
ctx.restoreGState()

// 테두리 하이라이트
ctx.addPath(shape)
ctx.setStrokeColor(color(1, 1, 1, 0.10))
ctx.setLineWidth(3)
ctx.strokePath()

let image = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
print("wrote \(output)")
