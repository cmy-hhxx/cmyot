//
//  AnimationConstants.swift
//
//  CotEditor
//  https://coteditor.com
//
//  Created by 1024jp on 2026-11-05.
//
//  ---------------------------------------------------------------------------
//
//  © 2026 1024jp
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  https://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import AppKit
import QuartzCore
import SwiftUI

/// Centralized animation timing constants for consistent UI motion.
///
/// This is the single source of truth for animation durations and curves in
/// CotEditor. Both AppKit (`NSAnimationContext`) and SwiftUI (`.animation`)
/// sides read from here so that the two systems stay in sync.
///
/// See `docs/handoff/editor-ui-motion/DESIGN.md` §5 for the full motion table.
enum AnimationConstants {

    // MARK: - Durations

    /// Duration for immediate state changes that should not animate (0ms).
    static let instant: TimeInterval = 0.0

    /// Duration for micro-interactions such as hover states (150ms).
    static let fast: TimeInterval = 0.15

    /// Duration for standard transitions such as panel show/hide (250ms).
    ///
    /// - Note: This matches AppKit's `animator()` default duration, which is
    ///   the duration most existing call sites already rely on.
    static let standard: TimeInterval = 0.25

    /// Duration for larger layout transitions such as list reflow (350ms).
    ///
    /// - Note: This matches SwiftUI's default `.animation` duration, which is
    ///   what existing SwiftUI call sites already use.
    static let slow: TimeInterval = 0.35

    /// Duration for highlight flashes and other decaying effects (500ms).
    static let slower: TimeInterval = 0.5


    // MARK: - Timing Functions

    /// Standard easing for most transitions. Matches `CAMediaTimingFunctionName.easeInEaseOut`.
    static var easeInOut: CAMediaTimingFunction { CAMediaTimingFunction(name: .easeInEaseOut) }

    /// Decelerating easing for elements entering the screen.
    static var easeOut: CAMediaTimingFunction { CAMediaTimingFunction(name: .easeOut) }

    /// Accelerating easing for elements leaving the screen.
    static var easeIn: CAMediaTimingFunction { CAMediaTimingFunction(name: .easeIn) }

    /// Linear easing. Use only for continuous or looping animations.
    static var linear: CAMediaTimingFunction { CAMediaTimingFunction(name: .linear) }


    // MARK: - SwiftUI Animations (Unified Interruptible Springs)

    /// Standard SwiftUI interruptible spring for discrete transitions.
    static let standardAnimation = CotMotion.snappy

    /// SwiftUI interruptible spring for micro-interactions.
    static let fastAnimation = CotMotion.micro

    /// SwiftUI interruptible spring for larger layout transitions.
    static let slowAnimation = CotMotion.gentle

    /// Interruptible spring animation for drag and reorder interactions with velocity handoff.
    static let reorderAnimation = CotMotion.interactive


    // MARK: - Reduced Motion

    /// Whether the user has requested reduced motion.
    static var isReducedMotionEnabled: Bool {

        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
}


/// Unified interruptible spring motion tokens supporting velocity handoff and system Reduce Motion.
/// Replaces scattered `.easeOut` / `.easeInOut` curves across CotEditor.
nonisolated enum CotMotion {

    /// Fast, crisp micro-interaction spring (hover chrome, button press, indicator transitions).
    static let micro: Animation = .snappy(duration: 0.16, extraBounce: 0.0)

    /// Snappy spring for tab switches, filter pills, and compact UI disclosures.
    static let snappy: Animation = .snappy(duration: 0.24, extraBounce: 0.0)

    /// Smooth, critically-damped spring for sheets, drawers, and panel show/hide transitions.
    static let smooth: Animation = .smooth(duration: 0.30, extraBounce: 0.0)

    /// Gentle spring for larger layout reflows, hero reveals, and cross-pane transitions.
    static let gentle: Animation = .smooth(duration: 0.38, extraBounce: 0.0)

    /// Gesture-driven spring with blend duration for seamless velocity handoff on drag/scrub release.
    static let interactive: Animation = .interactiveSpring(response: 0.28, dampingFraction: 0.84, blendDuration: 0.12)

    /// Resolves `animation` against Reduce Motion so callers never animate when reduced motion is requested.
    static func resolve(_ animation: Animation, reduceMotion: Bool = AnimationConstants.isReducedMotionEnabled) -> Animation? {
        reduceMotion ? nil : animation
    }
}
