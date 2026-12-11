//
// Copyright © 2026 Stream.io Inc. All rights reserved.
//

import AVFoundation
import StreamChat
import SwiftUI

public struct AudioRecordingInfo: Equatable, Sendable {
    /// The waveform of the recording.
    public var waveform: [Float]
    /// The duration of the recording.
    public var duration: TimeInterval
    
    mutating func update(with entry: Float, duration: TimeInterval) {
        waveform.append(entry)
        self.duration = duration
    }
}

extension AudioRecordingInfo {
    static let initial = AudioRecordingInfo(waveform: [], duration: 0)
}

extension MessageComposerViewModel: AudioPlayingDelegate {
    public func audioPlayer(
        _ audioPlayer: AudioPlaying,
        didUpdateContext context: AudioPlaybackContext
    ) {
        currentPlaybackURL = context.assetLocation
    }
}

extension MessageComposerViewModel: AudioRecordingDelegate {
    public func audioRecorder(
        _ audioRecorder: AudioRecording,
        didUpdateContext: AudioRecordingContext
    ) {
        audioRecordingInfo.update(
            with: didUpdateContext.averagePower,
            duration: didUpdateContext.duration
        )
    }
    
    public func audioRecorder(
        _ audioRecorder: AudioRecording,
        didFinishRecordingAtURL location: URL
    ) {
        if audioRecordingInfo == .initial {
            shouldSendOnRecordingFinish = false
            // - Note: Fork change — a recording stopped before any update (released right after it started) left
            //   `recordingState` at `.recording`, so the hold layout stayed on screen. Skipped while a new recording
            //   is starting, so a late callback doesn't reset it.
            if !isRecorderStarting {
                recordingState = .initial
                recordingGestureLocation = .zero
            }
            return
        }
        audioAnalysisFactory?.waveformVisualisation(
            fromAudioURL: location,
            for: waveformTargetSamples,
            completionHandler: { [weak self] result in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    guard self.audioRecordingInfo != .initial else { return }
                    switch result {
                    case let .success(waveform):
                        let recording = AddedVoiceRecording(
                            url: location,
                            duration: self.audioRecordingInfo.duration,
                            waveform: waveform
                        )
                        if self.recordingState == .stopped {
                            self.pendingAudioRecording = recording
                            self.audioRecordingInfo.waveform = waveform
                        } else {
                            self.addedVoiceRecordings.append(recording)
                            self.recordingState = .initial
                            self.audioRecordingInfo = .initial
                            if self.shouldSendOnRecordingFinish {
                                self.shouldSendOnRecordingFinish = false
                                self.sendMessage()
                            }
                        }
                    case let .failure(error):
                        log.error(error)
                        self.shouldSendOnRecordingFinish = false
                        self.recordingState = .initial
                    }
                }
            }
        )
    }
    
    public func audioRecorder(
        _ audioRecorder: AudioRecording,
        didFailWithError error: Error
    ) {
        log.error(error)
        shouldSendOnRecordingFinish = false
        isRecorderStarting = false
        isStopPendingOnRecorderStart = false
        let wasRecording = recordingState != .initial
        recordingState = .initial
        audioRecordingInfo = .initial
        // - Note: Fork change — a denied microphone raises `isRecordPermissionDenied` instead of the generic snack bar.
        if isMicrophoneAccessDenied {
            isRecordPermissionDenied = true
        } else if wasRecording {
            snackBarText = L10n.Composer.Recording.recordingStopped
        }
    }

    /// Whether the user denied microphone access. The recorder reports it as a plain `AudioRecorderError`, which can't
    /// be told apart from other failures, so the permission is read again here.
    /// - Note: Fork change — see `FORK_CHANGES.md`.
    private var isMicrophoneAccessDenied: Bool {
        #if os(iOS)
        if #available(iOS 17.0, *) {
            return AVAudioApplication.shared.recordPermission == .denied
        } else {
            return AVAudioSession.sharedInstance().recordPermission == .denied
        }
        #else
        return false
        #endif
    }
}

extension MessageComposerViewModel {
    /// Displays a tip snackbar explaining how to use voice recording.
    /// The text adapts based on `isVoiceRecordingAutoSendEnabled`.
    public func showRecordingTip() {
        snackBarText = utils.composerConfig.isVoiceRecordingAutoSendEnabled
            ? L10n.Composer.Recording.tip
            : L10n.Composer.Recording.tipSave
    }

    /// Begins capturing audio from the microphone.
    public func startRecording() {
        utils.audioSessionFeedbackGenerator.feedbackForBeginRecording()
        // - Note: Fork change — a stop requested before the recorder records is applied once it does. Only one start is
        //   in flight: pressing again while the previous start (already released) is still running reuses it, by
        //   dropping its pending stop. Starting the recorder twice let the first start's completion clear the flags
        //   of the second, so the second recorder started with no finger down.
        guard !isRecorderStarting else {
            isStopPendingOnRecorderStart = false
            return
        }
        isRecorderStarting = true
        isStopPendingOnRecorderStart = false
        audioRecorder.beginRecording { [weak self] in
            log.debug("started recording")
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isRecorderStarting = false
                if self.isStopPendingOnRecorderStart {
                    self.isStopPendingOnRecorderStart = false
                    // Nothing worth keeping was recorded: `.initial` makes the finish callback drop it and reset the state.
                    self.audioRecordingInfo = .initial
                    self.stopRecording()
                }
            }
        }
    }

    /// Stops the audio recorder. The recording enters the locked or stopped
    /// state depending on the current gesture flow.
    public func stopRecording() {
        // - Note: Fork change — see `isRecorderStarting`. The recorder isn't stopped now: that would deactivate the audio
        //   session in the middle of its start.
        if isRecorderStarting {
            isStopPendingOnRecorderStart = true
            return
        }
        utils.audioSessionFeedbackGenerator.feedbackForStopRecording()
        audioRecorder.stopRecording()
    }

    /// Resumes a previously paused recording session.
    public func resumeRecording() {
        utils.audioSessionFeedbackGenerator.feedbackForBeginRecording()
        audioRecorder.resumeRecording()
    }

    /// Pauses the current recording without discarding it.
    public func pauseRecording() {
        utils.audioSessionFeedbackGenerator.feedbackForPause()
        audioRecorder.pauseRecording()
    }
}

extension MessageComposerViewModel {
    /// Stops recording and sends the voice message as soon as the file is ready.
    ///
    /// Called when the user lifts their finger during a hold-to-record gesture
    /// (as opposed to locking). Sets `shouldSendOnRecordingFinish` so that the
    /// `audioRecorder(_:didFinishRecordingAtURL:)` callback triggers `sendMessage()`
    /// automatically once the audio file has been processed.
    public func sendRecording() {
        guard recordingState == .recording else { return }
        shouldSendOnRecordingFinish = true
        stopRecording()
    }

    /// Stops recording and adds the voice message to the composer's attachment
    /// preview without sending it.
    ///
    /// Called when the user lifts their finger during a hold-to-record gesture
    /// and `isVoiceRecordingAutoSendEnabled` is `false`. The recording is
    /// appended to `addedVoiceRecordings` so the user can review or discard
    /// it before explicitly sending.
    public func saveRecording() {
        guard recordingState == .recording else { return }
        shouldSendOnRecordingFinish = false
        stopRecording()
    }

    /// Cancels the current recording and resets all recording state.
    /// Shows a snackbar confirming the voice message was deleted.
    public func discardRecording() {
        shouldSendOnRecordingFinish = false
        stopPreviewPlaybackIfNeeded()
        stopRecording()
        recordingState = .initial
        audioRecordingInfo = .initial
        recordingGestureLocation = .zero
        snackBarText = L10n.Composer.Recording.voiceMessageDeleted
    }

    /// Confirms a stopped recording and adds it to the composer's voice attachments.
    /// If the recording is still in progress (locked state), stops it first.
    public func confirmRecording() {
        if recordingState == .stopped {
            stopPreviewPlaybackIfNeeded()
            if let pending = pendingAudioRecording {
                addedVoiceRecordings.append(pending)
                pendingAudioRecording = nil
                audioRecordingInfo = .initial
                recordingState = .initial
            }
        } else {
            stopRecording()
        }
    }

    /// Stops the shared audio player if it currently has one of the composer's
    /// local voice recordings loaded (the preview, a pending, or an added one).
    ///
    /// This is important because the shared `AVPlayer` keeps its `currentItem`
    /// pointing at the local file URL. When the composer's flow transitions away
    /// (confirm / discard / send), that file may be uploaded and then removed by
    /// `AttachmentQueueUploader`, leaving the `AVPlayer` with a dangling asset
    /// reference — which then breaks playback of every voice message in the
    /// message list until the AVPlayer is re-created.
    ///
    /// `currentPlaybackURL` is kept in sync via `AudioPlayingDelegate` so we
    /// only stop the player when its loaded asset actually belongs to this
    /// composer, leaving unrelated playback (e.g. a voice message in the list)
    /// untouched.
    func stopPreviewPlaybackIfNeeded() {
        guard let currentPlaybackURL else { return }
        let localURLs: Set<URL> = Set(
            addedVoiceRecordings.map(\.url)
                + [pendingAudioRecording?.url].compactMap { $0 }
        )
        guard localURLs.contains(currentPlaybackURL) else { return }
        utils.audioPlayer.stop()
    }

    /// Transitions to the stopped/preview state so the user can listen
    /// to the recording before confirming or discarding it.
    public func previewRecording() {
        recordingState = .stopped
        stopRecording()
    }
}
