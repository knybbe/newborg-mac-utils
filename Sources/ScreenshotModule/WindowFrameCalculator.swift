// Adapted from MacScreenshot (https://github.com/knybbe/MacScreenshot, commit cf35b00).
// Copyright (c) 2026 knybbe. MIT License — see THIRD_PARTY_NOTICES.md.
import Foundation
import CoreGraphics

/// Mathematical engine for calculating window position and dimension adjustments,
/// ensuring windows fit on-screen while preserving proportions and shifting left/up as needed.
public struct WindowFrameCalculator: Sendable {

    /// Calculates the optimal target frame (origin and size) on a screen.
    ///
    /// - If the resized window overflows the right or bottom of the screen, the origin is moved left and/or up.
    /// - If the desired dimension exceeds total screen dimensions, the window is scaled down proportionally.
    ///
    /// - Parameters:
    ///   - currentFrame: The current position and size of the window.
    ///   - targetSize: The desired width and height.
    ///   - aspectRatio: The target aspect ratio if proportional resizing; `nil` for exact resizing.
    ///   - screenVisibleRect: The visible bounding rect of the target screen.
    /// - Returns: The adjusted `CGRect` ready to be applied.
    public static func calculateAdjustedFrame(
        currentFrame: CGRect,
        targetSize: CGSize,
        aspectRatio: AspectRatio?,
        screenVisibleRect: CGRect
    ) -> CGRect {
        var desiredW = targetSize.width
        var desiredH = targetSize.height

        // 1. Constrain size to screen bounds (preserving aspect ratio if applicable)
        if let ratio = aspectRatio {
            let r = ratio.ratio
            if desiredW > screenVisibleRect.width {
                desiredW = screenVisibleRect.width
                desiredH = round(desiredW / r)
            }
            if desiredH > screenVisibleRect.height {
                desiredH = screenVisibleRect.height
                desiredW = round(desiredH * r)
            }
            if desiredW > screenVisibleRect.width {
                desiredW = screenVisibleRect.width
                desiredH = round(desiredW / r)
            }
        } else {
            desiredW = min(desiredW, screenVisibleRect.width)
            desiredH = min(desiredH, screenVisibleRect.height)
        }

        // 2. Position adjustment: Top-Left anchored, shifting left/up if needed
        var targetX = currentFrame.origin.x
        var targetY = currentFrame.origin.y

        // Horizontal accommodation (move left if overflowing right edge)
        if targetX + desiredW > screenVisibleRect.maxX {
            targetX = screenVisibleRect.maxX - desiredW
        }
        if targetX < screenVisibleRect.minX {
            targetX = screenVisibleRect.minX
        }

        // Vertical accommodation (move up if overflowing bottom edge)
        if targetY + desiredH > screenVisibleRect.maxY {
            targetY = screenVisibleRect.maxY - desiredH
        }
        if targetY < screenVisibleRect.minY {
            targetY = screenVisibleRect.minY
        }

        return CGRect(x: targetX, y: targetY, width: desiredW, height: desiredH)
    }
}
