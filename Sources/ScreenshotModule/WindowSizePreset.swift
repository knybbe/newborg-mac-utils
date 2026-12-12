// Adapted from MacScreenshot (https://github.com/knybbe/MacScreenshot, commit cf35b00).
// Copyright (c) 2026 knybbe. MIT License — see THIRD_PARTY_NOTICES.md.
import Foundation
import CoreGraphics

/// Represents a fixed dimension preset (e.g. 1920x1080, 1280x720).
public struct WindowSizePreset: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public let width: CGFloat
    public let height: CGFloat
    public let category: String

    public init(id: String, name: String, width: CGFloat, height: CGFloat, category: String = "Standard") {
        self.id = id
        self.name = name
        self.width = width
        self.height = height
        self.category = category
    }

    public var sizeDescription: String {
        return "\(Int(width)) × \(Int(height))"
    }

    public var aspectRatioDescription: String {
        let gcdVal = gcd(Int(width), Int(height))
        let w = Int(width) / gcdVal
        let h = Int(height) / gcdVal
        return "\(w):\(h)"
    }

    public static let standardPresets: [WindowSizePreset] = [
        WindowSizePreset(id: "1080p", name: "1080p Full HD", width: 1920, height: 1080, category: "16:9"),
        WindowSizePreset(id: "720p", name: "720p HD", width: 1280, height: 720, category: "16:9"),
        WindowSizePreset(id: "1440p", name: "1440p 2K QHD", width: 2560, height: 1440, category: "16:9"),
        WindowSizePreset(id: "4k", name: "4K UHD", width: 3840, height: 2160, category: "16:9"),
        WindowSizePreset(id: "1080x1080", name: "Square 1:1 HD", width: 1080, height: 1080, category: "1:1"),
        WindowSizePreset(id: "1024x768", name: "XGA Presentation", width: 1024, height: 768, category: "4:3"),
        WindowSizePreset(id: "800x600", name: "SVGA Compact", width: 800, height: 600, category: "4:3"),
        WindowSizePreset(id: "1440x900", name: "MacBook Standard", width: 1440, height: 900, category: "16:10")
    ]
}

private func gcd(_ a: Int, _ b: Int) -> Int {
    var a = a
    var b = b
    while b != 0 {
        let t = b
        b = a % b
        a = t
    }
    return max(a, 1)
}
