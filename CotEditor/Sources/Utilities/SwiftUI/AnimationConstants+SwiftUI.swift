//
//  AnimationConstants+SwiftUI.swift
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

import SwiftUI

extension Animation {

    /// Standard interruptible spring transition animation.
    static let cotStandard = CotMotion.snappy

    /// Micro-interaction interruptible spring animation.
    static let cotFast = CotMotion.micro

    /// Large layout interruptible spring transition animation.
    static let cotSlow = CotMotion.gentle

    /// Interruptible spring animation for drag, scrub, and reorder velocity handoff.
    static let cotReorder = CotMotion.interactive
}


private struct CotReducedMotionAnimationModifier<V: Equatable>: ViewModifier {

    let animation: Animation
    let value: V

    @Environment(\.accessibilityReduceMotion) private var envReduceMotion

    func body(content: Content) -> some View {
        let reduced = self.envReduceMotion || AnimationConstants.isReducedMotionEnabled
        content.animation(reduced ? nil : self.animation, value: self.value)
    }
}


extension View {

    /// Applies an interruptible animation that respects both SwiftUI and AppKit reduced-motion settings.
    ///
    /// - Parameters:
    ///   - animation: The animation to apply when motion is allowed.
    ///   - value: The value that triggers the animation when it changes.
    func cotAnimation<V: Equatable>(_ animation: Animation, value: V) -> some View {

        self.modifier(CotReducedMotionAnimationModifier(animation: animation, value: value))
    }
}
