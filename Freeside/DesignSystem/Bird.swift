import SwiftUI

/// The Freeside swallow. One unbroken shape, always in a single flat color.
struct Bird: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 100
        return Self.outline.applying(
            CGAffineTransform(translationX: rect.midX - 50 * scale, y: rect.midY - 50 * scale).scaledBy(x: scale, y: scale)
        )
    }

    /// Drawn on a 100 by 100 square. Commands are M, L, C and Z with absolute points.
    private static let outline: Path = {
        let data = "M78.66 16.12C78.66 16.22 78.66 16.39 78.66 16.64C78.66 16.64 78.66 16.64 78.66 16.64C78.66 16.82 78.66 17.04 78.66 17.18C78.66 18.28 78.62 19.10 78.54 19.79C78.34 21.65 79.25 23.38 81.00 24.47C98.29 35.23 104.50 53.95 96.63 71.78C92.38 60.34 84.02 50.48 72.39 43.26C68.96 41.12 63.54 42.10 60.96 45.32C55.10 52.64 53.36 55.01 50.92 58.99C46.06 66.91 43.16 75.36 40.49 89.21C40.09 85.52 40.20 81.39 40.80 76.81C41.05 74.99 41.35 73.19 41.73 71.39C42.84 66.11 35.35 63.10 29.84 66.61C27.96 67.81 26.03 68.96 24.06 70.08C19.71 72.56 15.55 74.61 11.58 76.24L9.89 76.91C24.49 67.85 32.70 61.55 39.26 54.31C42.57 50.67 44.37 48.33 49.70 40.80C52.05 37.48 50.29 33.62 45.97 32.64C33.22 29.75 19.46 29.48 5.83 31.80L0.00 32.96C16.41 18.56 41.40 12.37 63.10 17.28C65.30 17.78 67.79 17.41 69.83 16.29C70.59 15.87 71.51 15.41 72.78 14.82C72.95 14.74 73.20 14.63 73.41 14.53C73.41 14.53 73.41 14.53 73.41 14.53C73.70 14.40 73.90 14.30 74.01 14.25C76.51 13.08 78.00 12.23 79.37 11.04L79.65 10.79C78.90 12.40 78.68 13.81 78.66 16.12Z"
        var path = Path()
        let scanner = Scanner(string: data)
        scanner.charactersToBeSkipped = .whitespaces
        func point() -> CGPoint {
            CGPoint(x: scanner.scanDouble() ?? 0, y: scanner.scanDouble() ?? 0)
        }
        while let command = scanner.scanCharacter() {
            switch command {
            case "M": path.move(to: point())
            case "L": path.addLine(to: point())
            case "C":
                let first = point(), second = point()
                path.addCurve(to: point(), control1: first, control2: second)
            default: path.closeSubpath()
            }
        }
        return path
    }()
}
