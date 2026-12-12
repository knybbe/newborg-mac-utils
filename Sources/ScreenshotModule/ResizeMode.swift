// Adapted from MacScreenshot (https://github.com/knybbe/MacScreenshot, commit cf35b00).
// Copyright (c) 2026 knybbe. MIT License — see THIRD_PARTY_NOTICES.md.
import Foundation

/// Defines which dimension should be locked/preserved when applying an aspect ratio resize.
public enum DimensionPreservation: String, CaseIterable, Identifiable, Codable, Sendable {
    case preserveWidth = "Preserve Width"
    case preserveHeight = "Preserve Height"

    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .preserveWidth:
            return "Keep Width (Adjust Height)"
        case .preserveHeight:
            return "Keep Height (Adjust Width)"
        }
    }

    public var systemImage: String {
        switch self {
        case .preserveWidth:
            return "arrow.up.and.down"
        case .preserveHeight:
            return "arrow.left.and.right"
        }
    }
}
