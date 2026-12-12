// Adapted from MacScreenshot (https://github.com/knybbe/MacScreenshot, commit cf35b00).
// Copyright (c) 2026 knybbe. MIT License — see THIRD_PARTY_NOTICES.md.
import Foundation
import CoreGraphics

/// Represents an aspect ratio for proportional resizing (e.g. 16:9, 4:3, 1:1).
public struct AspectRatio: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public let widthRatio: CGFloat
    public let heightRatio: CGFloat

    public init(id: String, name: String, widthRatio: CGFloat, heightRatio: CGFloat) {
        self.id = id
        self.name = name
        self.widthRatio = max(widthRatio, 1)
        self.heightRatio = max(heightRatio, 1)
    }

    public var ratio: CGFloat {
        guard heightRatio > 0 else { return 1.0 }
        return widthRatio / heightRatio
    }

    public var displayLabel: String {
        return "\(Int(widthRatio)):\(Int(heightRatio))"
    }

    // :9 Modular & Ultrawide Series
    public static let ratio4x9 = AspectRatio(id: "4:9", name: "4:9 (Quarter 16:9)", widthRatio: 4, heightRatio: 9)
    public static let ratio8x9 = AspectRatio(id: "8:9", name: "8:9 (Half 16:9)", widthRatio: 8, heightRatio: 9)
    public static let ratio12x9 = AspectRatio(id: "12:9", name: "12:9 (4:3)", widthRatio: 12, heightRatio: 9)
    public static let ratio16x9 = AspectRatio(id: "16:9", name: "16:9 (Widescreen)", widthRatio: 16, heightRatio: 9)
    public static let ratio24x9 = AspectRatio(id: "24:9", name: "24:9 (Triple 8:9)", widthRatio: 24, heightRatio: 9)
    public static let ratio32x9 = AspectRatio(id: "32:9", name: "32:9 (Dual 16:9)", widthRatio: 32, heightRatio: 9)
    public static let ratio40x9 = AspectRatio(id: "40:9", name: "40:9 (Super Ultrawide)", widthRatio: 40, heightRatio: 9)

    // Other Standard Formats
    public static let ratio21x9 = AspectRatio(id: "21:9", name: "21:9 (Ultrawide)", widthRatio: 21, heightRatio: 9)
    public static let ratio16x10 = AspectRatio(id: "16:10", name: "16:10 (MacBook)", widthRatio: 16, heightRatio: 10)
    public static let ratio4x3 = AspectRatio(id: "4:3", name: "4:3 (Presentation)", widthRatio: 4, heightRatio: 3)
    public static let ratio1x1 = AspectRatio(id: "1:1", name: "1:1 (Square)", widthRatio: 1, heightRatio: 1)
    public static let ratio9x16 = AspectRatio(id: "9:16", name: "9:16 (Vertical / Mobile)", widthRatio: 9, heightRatio: 16)
    public static let ratio3x2 = AspectRatio(id: "3:2", name: "3:2 (Classic 35mm)", widthRatio: 3, heightRatio: 2)

    /// :9 Modular Series (Columns to Super Ultrawide)
    public static let modularNineSeries: [AspectRatio] = [
        .ratio4x9,
        .ratio8x9,
        .ratio12x9,
        .ratio16x9,
        .ratio24x9,
        .ratio32x9,
        .ratio40x9
    ]

    /// Other Standard Display Formats
    public static let otherStandardPresets: [AspectRatio] = [
        .ratio21x9,
        .ratio16x10,
        .ratio4x3,
        .ratio1x1,
        .ratio9x16,
        .ratio3x2
    ]

    public static let standardPresets: [AspectRatio] = modularNineSeries + otherStandardPresets
}
