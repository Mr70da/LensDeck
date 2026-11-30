import CoreGraphics

/// Where the smaller glasses screen goes (see GlassesScreenSize).
enum ScreenFit {
    /// Where the picture goes in one eye's area (`area` = the whole view in 2D, a half in 3D).
    static func pictureRect(in area: CGRect, scale: CGFloat, offset: CGPoint) -> CGRect {
        let s = min(max(scale, 0.3), 1)
        let size = CGSize(width: (area.width * s).rounded(), height: (area.height * s).rounded())
        let free = CGSize(width: area.width - size.width, height: area.height - size.height)
        let ox = min(max(offset.x, -1), 1), oy = min(max(offset.y, -1), 1)
        // Offset y is "down" (like the screen), the view's y goes up.
        return CGRect(x: (area.minX + free.width / 2 * (1 + ox)).rounded(),
                      y: (area.minY + free.height / 2 * (1 - oy)).rounded(), width: size.width, height: size.height)
    }
}
