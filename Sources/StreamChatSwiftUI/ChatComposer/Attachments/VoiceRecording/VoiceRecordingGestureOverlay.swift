//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import SwiftUI

/// Transparent overlay that handles voice recording gestures. Placed on MessageComposerView
/// so the drag can extend beyond the mic button bounds (e.g. drag up to lock).
public struct VoiceRecordingGestureOverlay: View {
    @Environment(\.layoutDirection) private var layoutDirection

    @Binding var recordingState: VoiceRecordingState
    @Binding var gestureLocation: CGPoint

    /// The long press was held long enough to begin recording.
    var onRecordingStarted: () -> Void
    /// The gesture ended outside the active recording flow.
    var onGestureCompleted: () -> Void
    /// The finger was lifted during an active recording (hold-and-release).
    var onRecordingReleased: () -> Void
    /// The drag exceeded the cancel threshold while recording.
    var onRecordingCancelled: () -> Void
    /// The tap was too brief to trigger recording.
    var onShortTapDetected: () -> Void

    @State private var longPressed = false
    @State private var longPressStarted: Date?
    /// Identifies the current press, so the delayed recording start of an earlier press can't start a recording.
    /// - Note: Fork change — see `FORK_CHANGES.md`.
    @State private var pressID: UUID?
    /// `true` while the drag gesture is active. Unlike `onEnded`, it is also reset when the gesture is cancelled (e.g.
    /// the touch is taken by another gesture or the system after sliding out of the button).
    /// - Note: Fork change — see `FORK_CHANGES.md`.
    @GestureState private var isPressing = false
    
    public init(
        recordingState: Binding<VoiceRecordingState>,
        gestureLocation: Binding<CGPoint>,
        onRecordingStarted: @escaping () -> Void,
        onGestureCompleted: @escaping () -> Void,
        onRecordingReleased: @escaping () -> Void,
        onRecordingCancelled: @escaping () -> Void,
        onShortTapDetected: @escaping () -> Void
    ) {
        _recordingState = recordingState
        _gestureLocation = gestureLocation
        self.onRecordingStarted = onRecordingStarted
        self.onGestureCompleted = onGestureCompleted
        self.onRecordingReleased = onRecordingReleased
        self.onRecordingCancelled = onRecordingCancelled
        self.onShortTapDetected = onShortTapDetected
    }

    public var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .frame(
                width: recordingState.isRecording ? nil : 48,
                height: 48
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isPressing) { _, isPressing, _ in
                        isPressing = true
                    }
                    .onChanged { value in
                        let translation = normalizedTranslation(for: value.translation)
                        if !longPressed {
                            let currentPressID = UUID()
                            pressID = currentPressID
                            longPressStarted = Date()
                            longPressed = true
                            triggerHapticFeedback(style: .medium)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                                if longPressed, isPressing, pressID == currentPressID {
                                    recordingState = .recording
                                    gestureLocation = translation
                                    onRecordingStarted()
                                }
                            }
                        } else if recordingState.isRecording {
                            gestureLocation = translation
                        }
                    }
                    .onEnded { _ in
                        handleGestureEnd()
                    }
            )
            // - Note: Fork change — a cancelled gesture doesn't call `onEnded`: without this, the recording started by
            //   the 0.7 s timer (or already running) stayed on screen with no finger down.
            .onChange(of: isPressing) { isPressing in
                guard !isPressing else { return }
                handleGestureEnd()
            }
    }

    /// Handles the end of the press: from `onEnded`, or from the `isPressing` reset when the gesture is cancelled.
    /// Runs once per press, whichever comes first.
    /// - Note: Fork change — upstream code of `onEnded`, moved here.
    private func handleGestureEnd() {
        guard longPressed else { return }
        longPressed = false
        pressID = nil
        // - Note: Fork change — the recording starts after 0.7 s, so a release between 0.7 s and 1 s
        //   is not a short tap: it must release the recording, or the hold layout stays on screen.
        if !recordingState.isRecording,
           let longPressStarted,
           Date().timeIntervalSince(longPressStarted) <= 1 {
            onShortTapDetected()
            self.longPressStarted = nil
            return
        }
        if recordingState.isRecording {
            if gestureLocation.x < VoiceRecordingConstants.cancelMinDistance {
                withAnimation(.composerVoiceRecordingSpring) {
                    onRecordingCancelled()
                }
            } else {
                withAnimation(.composerVoiceRecordingSpring) {
                    onRecordingReleased()
                }
            }
            gestureLocation = .zero
        } else if recordingState != .locked {
            onGestureCompleted()
        }
    }

    /// Returns the drag translation normalized so that the X axis always points
    /// away from the mic button toward the cancel direction (negative X).
    ///
    /// In LTR the mic button is on the trailing/right side and the user drags
    /// left to cancel — so we use the raw translation as-is. In RTL the mic
    /// button is on the left side and the user drags right to cancel — we flip
    /// the X so that downstream cancel/slide logic can operate in a single
    /// coordinate system regardless of layout direction.
    private func normalizedTranslation(for translation: CGSize) -> CGPoint {
        let normalizedX = layoutDirection == .rightToLeft ? -translation.width : translation.width
        return CGPoint(x: normalizedX, y: translation.height)
    }
}
