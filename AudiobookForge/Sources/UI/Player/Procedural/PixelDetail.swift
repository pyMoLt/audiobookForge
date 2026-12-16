import Foundation

/// How fine the code-drawn pixel art is (v5.3): `low` — the coarse look
/// (default), `high` — twice the resolution with material detail.
enum PixelDetail: String, CaseIterable, Sendable {
    case low, high
    /// UserDefaults key (Settings → Appearance).
    static let key = "pixel.detail"

    static var current: PixelDetail {
        UserDefaults.standard.string(forKey: key).flatMap(PixelDetail.init(rawValue:)) ?? .low
    }
}
