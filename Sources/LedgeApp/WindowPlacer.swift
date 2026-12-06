import CoreGraphics
import LedgeCore

func clampFrame(_ frame: CGRect, to visibleFrames: [CGRect], minVisible: CGFloat = 80) -> CGRect {
    guard let main = visibleFrames.first else { return frame }
    let nearest = visibleFrames.max {
        let a = frame.intersection($0)
        let b = frame.intersection($1)
        return a.width * a.height < b.width * b.height
    } ?? main
    let overlap = frame.intersection(nearest)
    let screen = overlap.isNull ? main : nearest
    let width = min(frame.width, screen.width)
    let height = min(frame.height, screen.height)
    if overlap.isNull {
        return CGRect(x: screen.midX - width / 2, y: screen.midY - height / 2, width: width, height: height)
    }
    if width == frame.width, height == frame.height,
       overlap.width >= min(minVisible, width), overlap.height >= min(minVisible, height),
       visibleFrames.filter({ frame.intersects($0) }).count > 1 {
        return frame
    }
    return CGRect(x: min(max(frame.minX, screen.minX), screen.maxX - width),
                  y: min(max(frame.minY, screen.minY), screen.maxY - height), width: width, height: height)
}

struct WindowPlacer {
    static func target(_ name: String?, screens: [ScreenInfo]) -> ScreenInfo? {
        if let name, let match = DisplayChooser.pick(target: name, screens: screens), match.name == name {
            return match
        }
        return screens.first(where: \.isMain) ?? DisplayChooser.pick(target: nil, screens: screens)
    }
}
