import SwiftUI

/// The BitChord mark (ic_logo): three arcs, 730 × 484.
struct BitChordLogo: Shape {
    static let aspect: CGFloat = 730.0 / 484.0
    private static let viewport = CGSize(width: 730, height: 484)
    private static let data = "M6.73729,316.937C20.201,294.159 49.6986,286.649 72.4033,300.174H72.4277C237.603,398.282 510.121,407.302 667.823,359.439C693.147,351.759 719.927,366.055 727.602,391.378C735.276,416.715 720.992,443.477 695.649,451.176C514.618,506.132 213.674,495.514 23.5058,382.622C0.678772,369.103 -6.78757,339.685 6.73729,316.937ZM77.8135,154.865C89.38,136.046 113.982,130.11 132.77,141.676C270.528,226.369 480.519,250.891 643.46,201.43C664.592,195.047 686.911,206.957 693.324,228.052C699.689,249.184 687.774,271.46 666.679,277.886C480.555,334.36 249.169,307.004 90.9707,209.79C72.1827,198.224 66.247,173.628 77.8135,154.865ZM140.542,15.3012C149.722,0.246392 169.428,-4.52761 184.482,4.71335C304.811,78.2128 456.29,94.8593 634.684,54.101C651.874,50.1843 669.01,60.9551 672.927,78.1518C676.862,95.3486 666.134,112.484 648.9,116.401C453.677,161.021 286.219,141.799 151.129,59.2417C136.074,50.0006 131.301,30.3561 140.542,15.3012Z"
    private static let path: Path = SVGPath.parse(data)

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / Self.viewport.width, rect.height / Self.viewport.height)
        let x = rect.minX + (rect.width - Self.viewport.width * scale) / 2
        let y = rect.minY + (rect.height - Self.viewport.height * scale) / 2
        return Self.path.applying(CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: x, ty: y))
    }
}

/// Just enough of SVG path data for the vector drawables ported here:
/// absolute M, L, H, V, C and Z.
enum SVGPath {
    static func parse(_ data: String) -> Path {
        var path = Path()
        var tokens: [String] = []
        var number = ""
        func flush() { if !number.isEmpty { tokens.append(number); number = "" } }
        for char in data {
            if char.isLetter && char != "e" && char != "E" {
                flush(); tokens.append(String(char))
            } else if char == "," || char == " " {
                flush()
            } else if char == "-" && !number.isEmpty && !(number.last == "e" || number.last == "E") {
                flush(); number = "-"
            } else if char == "." && number.contains(".") {
                flush(); number = "."
            } else {
                number.append(char)
            }
        }
        flush()
        var index = 0
        var command = "M"
        var current = CGPoint.zero
        func next() -> CGFloat { defer { index += 1 }; return CGFloat(Double(tokens[index]) ?? 0) }
        func hasNumber() -> Bool { index < tokens.count && Double(tokens[index]) != nil }
        while index < tokens.count {
            if !hasNumber() { command = tokens[index]; index += 1 }
            switch command {
            case "M":
                current = CGPoint(x: next(), y: next()); path.move(to: current); command = "L"
            case "L":
                current = CGPoint(x: next(), y: next()); path.addLine(to: current)
            case "H":
                current.x = next(); path.addLine(to: current)
            case "V":
                current.y = next(); path.addLine(to: current)
            case "C":
                let c1 = CGPoint(x: next(), y: next()), c2 = CGPoint(x: next(), y: next())
                current = CGPoint(x: next(), y: next())
                path.addCurve(to: current, control1: c1, control2: c2)
            case "Z", "z":
                path.closeSubpath()
                if hasNumber() { command = "M" }
            default:
                index += 1
            }
            if command == "Z" || command == "z" { if !hasNumber() && index < tokens.count { continue } }
        }
        return path
    }
}
