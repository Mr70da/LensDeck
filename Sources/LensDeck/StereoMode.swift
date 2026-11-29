import CoreGraphics

/// How the two eye views are packed inside the video file.
enum StereoMode: String, CaseIterable {
    case halfSBS = "Half SBS"
    case fullSBS = "Full SBS"
    case halfTB  = "Half Top-Bottom"
    case fullTB  = "Full Top-Bottom"
    case flat    = "2D"

    var next: StereoMode {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }

    /// Aspect ratio (width / height) of ONE eye's picture as it should be shown.
    func eyeAspect(for size: CGSize) -> CGFloat {
        guard size.width > 0, size.height > 0 else { return 16.0 / 9.0 }
        switch self {
        case .halfSBS: return size.width / size.height          // each half was squeezed 2x horizontally
        case .fullSBS: return (size.width / 2) / size.height
        case .halfTB:  return size.width / size.height          // each half was squeezed 2x vertically
        case .fullTB:  return size.width / (size.height / 2)
        case .flat:    return size.width / size.height
        }
    }

    /// Guess the format from the file name (HSBS, SBS, OU, TB...) and the frame size.
    static func guess(fileName: String, size: CGSize) -> StereoMode {
        let name = fileName.uppercased()
        let tokens = Set(name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
        let aspect = size.width / max(size.height, 1)

        if tokens.contains("HSBS") || name.contains("HALF-SBS") || name.contains("HALF SBS") || name.contains("HALF.SBS") {
            return .halfSBS
        }
        if tokens.contains("HOU") || tokens.contains("HTAB") || tokens.contains("HTB")
            || name.contains("HALF-OU") || name.contains("HALF OU") || name.contains("HALF.OU") {
            return .halfTB
        }
        if tokens.contains("FSBS") || tokens.contains("SBS") || tokens.contains("LR") {
            return aspect >= 3 ? .fullSBS : .halfSBS
        }
        if tokens.contains("OU") || tokens.contains("TB") || tokens.contains("TAB") || tokens.contains("FOU") {
            return aspect <= 1.2 ? .fullTB : .halfTB
        }
        if aspect >= 3 { return .fullSBS }
        if aspect <= 1.2 { return .fullTB }
        return .halfSBS
    }
}
