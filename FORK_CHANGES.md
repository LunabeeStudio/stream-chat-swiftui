# Fork specificities — StreamChatSwiftUI (LunabeeStudio)

This fork tracks GetStream's `stream-chat-swiftui`. This document lists everything that differs
between this fork and the upstream release it is based on, **v5.18.0** (git tag `5.18.0`). Use it when
reconciling against future upstream bumps.

Scope of diff: `git diff 5.18.0..feature/merge-upstream-v5` — 23 SDK source files (+ demo + tests).
History: the fork was first based on 5.5.1 (`feature/v5-migration`). Later commits (composer look, composer height
animation, `MarkdownParser` crash fix — §9 to §11) were made on `fix/markdown-parser-rope-crash`, then 5.18.0 was
merged in on `feature/merge-upstream-v5` (see "Merge notes — 5.18.0" at the end).
Every forked SDK file carries an inline `- Note:` comment describing its divergence; grep for
`Fork` / `Changes from original implementation` to find them.

---

## 1. Platform — minimum iOS 14 → 16

- `Package.swift`: `.iOS(.v14)` → `.iOS(.v16)` (`.macOS(.v11)` unchanged); Xcode `IPHONEOS_DEPLOYMENT_TARGET = 16.0`
  on every build configuration (SDK, demo app, tests). Upstream 5.18.0: `.iOS(.v14)`, targets `15.0` / `15`.
- Every `#available` / `@available` / `#unavailable` check for iOS 16.0 or earlier is removed; only the iOS 16+ branch
  is kept and the fallback code is deleted. Checks for later versions (`#unavailable(iOS 16.3)` in
  `HideTabBarModifierForiOS16`, `#available(iOS 16.4, *)` in `Compatibility+ScrollBounceBehavior`, iOS 17+, 26+)
  stay as upstream.
  - iOS 15 (from the first v5 migration): `BouncedMessageActionsModifier` (keeps `.alert`, drops `actionSheet`),
    `ChatChannelListViewModel` (`checkTabBarAppearance`), `AlertBannerViewModifier`, `AttributedString+Extensions`,
    `ChatChannelView` (`FloatingComposerContainer` keeps only `.overlay(alignment: .bottom)` — commit `2dc36e58`
    "Fix crash").
  - iOS 15 / 16 (move to iOS 16): `ChannelInfoActionsView` (`ConfirmationAlertModifier`), `ChatChannelListView`
    (split view always available, `usesAdaptiveSplitView` reduced to its config checks),
    `ChatChannelNavigatableListItem`, `SendMessageButton` (preview), `ComposerTextInputView`
    (`InputTextView(usingTextLayoutManager: false)`), `CreatePollView` (focused form only: removed
    `CreatePollPlainForm` and the plain `CreatePollQuestion` / `CreatePollOptions` initializers), `MessageView`
    (`StreamTextView` always uses the attributed text, its `textContent` property is removed),
    `ReactionsOverlayView` (`PresentationDetentsModifier`, `SheetSize`), `NavigationBarThemeViewModifier`, `SearchBar`,
    `Styles` (`DefaultToolbarConfirmActionModifier` is always `.borderedProminent`, `solidStyle` removed),
    `AVURLAsset+Duration` (`load(.duration)` only), `AccessibilityFocusRestoration`, `ChatMessage+Extensions`,
    `HideTabBarModifier` (`.toolbar(.hidden, for: .tabBar)` only), `Modifiers` (`ChangeChannelBarsVisibilityModifier`),
    `NavigationContainerView`, `SwiftUI+UIAlertController` (SwiftUI alert only; the `UIAlertControllerView` fallback
    is removed), `UIImage+SwiftyGif`, `MarkdownFormatter`, `MarkdownParser` (fork copy, §11).
  - `Utils/Common/Compatibility+TaskViewModifier.swift` is deleted; its two callers (`AudioAttachmentContainerView`,
    `StreamAsyncImage`) use SwiftUI's `.task(id:)`.
  - Demo app: `AppConfigurationView`, `NewChatView` (`TabBarVisibilityModifier`), `DemoAppSwiftUIApp`
    (`setBadgeCount`).

Upstream 5.18.0 still supports iOS 14, so these edits conflict on each bump whenever upstream touches the same lines.
Resolve them by keeping the fork side. After each bump, look for new checks with
`git grep -nE 'available\([^)]*iOS,? *(1[0-5](\.[0-9]+)?|16(\.0)?)[,) ]' -- '*.swift'` and remove them.

## 2. Message rendering — composition layout (the core divergence)

`ChatMessageList/MessageView.swift`

- Upstream renders a message by picking **one** exclusive branch (`if / else if`). The fork
  **composes** a single `VStack` of every relevant piece, in a fixed order:
  `quoted → custom(.top) → image → emoji/text → giphy → video → voice → link → file → custom(.bottom) → poll`.
  A message can therefore show **multiple attachment types at once** (e.g. image + file, or several
  custom attachment views).
- `MessageView` **owns** the quoted-message view, the text, and the message bubble modifier +
  content padding. Its subviews no longer do.
- Added `showBubble: Bool = true`, `availableWidth` (= `contentWidth − 2·bubbleHorizontalPadding`
  when bubbled), `bubbleHorizontalPadding = 12`, `bubbleVerticalPadding = 8`.
- Subviews stripped to "dumb" (render only their own content, no quoted/text/bubble):
  `MessageTextView` (default paddings 0), `EmojiTextView`, `GiphyAttachmentView`,
  `PollAttachmentView`. (Upstream's image/file/video/voice/link views were already dumb.)

## 3. `showBubble` feature

Lets specific messages render without the bubble background **and** without the bubble's interior
padding (content sits flush).

- Threaded: `MessageItemView` → `MessageContainerView` → `MessageView` →
  `MessageBubbleModifier` (via `Styles.makeMessageViewModifier`, which now forwards `showBubble`).
- `MessageBubble.swift`: `MessageModifierInfo.showBubble` + `MessageBubbleModifier` `showBubble`
  gate (`if showBubble { bubble } else { content }`).
- The app sets `showBubble: false` per message via a custom `factory.makeMessageItemView(...)`.

## 4. Custom-attachment layout feature

Lets custom attachments render in **two independent slots** (before/after the rest of the content).

- `MessageTypeResolver.swift`: `public enum CustomAttachmentLayout { all, top, bottom }` +
  `hasCustomAttachment(message:layout:)` (upstream: `hasCustomAttachment(message:)`).
- `ViewFactory/Options/AttachmentViewFactoryOptions.swift`: `CustomAttachmentViewTypeOptions.layout`
  field (default `.all`).
- `MessageView` calls `hasCustomAttachment(..., layout: .top)` and `.bottom` around the other content.
- Upstream callers of the old `hasCustomAttachment(message:)` are changed to `layout: .all` (same meaning):
  `MessageViewModel.keepsBubbleAccessibilityChildrenFocusable` (added upstream in 5.18.0).
  ⚠️ The fork removed the old signature, so any new upstream caller fails to compile. On each bump, run
  `grep -rn "hasCustomAttachment(message: [a-zA-Z.]*)" Sources StreamChatSwiftUITests` and add `layout: .all`.
  Also fixed in `StreamChatSwiftUITests/Tests/ChatChannel/MessageTypeResolver_Tests.swift`.

## 5. Layout & padding

- `MessageItemView.swift`:
  - `hasHorizontalSpacer: Bool = true` — when `false`, `spacerWidth` returns `0` so the message can
    use the full width. Set per message via a custom `makeMessageItemView`.
    `contentWidth` then also subtracts `messagePaddings.horizontal` a second time (the row is padded on both
    sides and no spacer absorbs the opposite one), so fixed-width content such as link previews stays inside
    the row padding.
- `MessageListConfig.swift` — `MessagePaddings.avatarLeadingPadding: CGFloat? = nil` + `leading(showsLeadingAvatar:)`:
  leading padding of rows that show an avatar on their leading side (`nil` keeps `horizontal`). Used by
  `MessageContainerView` (row `.padding(.leading)`), `MessageItemView.contentWidth` (no-spacer case) and
  `ReactionsOverlayView.messageBubbleLeadingX`. The app sets it to `8` (`horizontal: 16`).
- `MessageContainerView.swift`: `extraBottomPadding = 8`; HStack spacing tweaks;
  `deliveryStatusView` phantom-padding fix (only builds the read-indicator + date `HStack` when the
  date is shown; it keeps upstream's `MessageViewModel.isDeliveryStatusShown(for:in:)` condition);
  `showBubble` passed to `MessageView` in `messageView`; the message-actions gesture
  (`MessageActionsGestureModifier` + `contentShape`) is applied in `messageBubbleContent` after the bubble's
  accessibility modifiers and **before** the reactions overlay, rather than on the whole row in `MessageItemView`,
  so it only triggers on the bubble and its named VoiceOver "actions" action (added upstream in 5.18.0) lands on
  the bubble element. The reactions view handles its own tap and long press. Upstream 5.18.0 split the bubble into
  `messageView` / `bubbleView` / `reactionsOverlay` / `messageBubbleContent` and dropped the
  `usesScrollView` wrapper (deprecated); the fork follows that structure.
- `ChatComposer/MessageComposerView.swift`: leading composer `HStack` alignment `.center`
  (upstream `.bottom`).
- **Grouped-message spacing**: upstream adds `messagePaddings.groupBottom` (default 4) between
  consecutive messages; the fork's v4 behaviour was `0`. This is **not** patched in the SDK —
  get parity app-side with `MessagePaddings(groupBottom: 0)` in `MessageListConfig`.
- `ChatChannel/ChatChannelView.swift` — **floating composer & bottom safe area**. Upstream only
  ignores the bottom safe area when a tab bar is present, so with a floating composer and **no** tab
  bar the message list stops above the safe area. Fork makes the list scroll **under** the floating
  composer into the bottom safe area while the composer stays **above** it:
  - `.ignoresSafeArea(.container, edges:)` ignores `.bottom` when `ignoresBottomSafeArea || (composerPlacement == .floating && !isInSplitView)` (upstream: `ignoresBottomSafeArea` only, which is `tabBarAvailable && !isInSplitView` since 5.18.0). Split view is excluded because `bottomPadding` is `0` there, so ignoring the safe area would put the floating composer under the home indicator; `MessageListView` also carries `.edgesIgnoringSafeArea(.bottom)`.
  - `needsBottomSafeAreaPadding` kept **tab-bar-only** (`!keyboardShown && ignoresBottomSafeArea`, as upstream) — it drives `contentBottomPadding`; a floating composer must be excluded or the content double-pads (shifts up **and** the composer pads).
  - `floatingComposerBottomPadding` uses its **own** condition (`floating && !keyboardShown`): composer owns the safe-area padding when there's no tab bar, `0` with a tab bar (content owns it), `bottomPadding` for thread/snapshot — matching the `+ bottomPadding` reserved in `floatingComposerHeight`.
  - Invariant: exactly one of {content, composer} owns the bottom safe-area padding per case.
  - **Min composer bottom inset** — the composer must not sit flush against its bottom boundary, in two cases: (a) while the **keyboard is shown** (gap between composer and keyboard top), and (b) on devices with **no bottom safe area** (iPhone SE / Touch-ID) at the physical bottom. The gap is owned by the **composer content**, not the channel slot, so each composer decides independently:
    - `ChatChannelView` reserves only the raw bottom safe area (`bottomPadding`). The docked branch adds no padding; the floating path uses `bottomPadding` for both `floatingComposerBottomPadding` and the `floatingComposerHeight` reserve. (Earlier fork revisions had a `composerBottomInset = max(bottomPadding, 8)` helper applied at the slot for **both** composer states — removed, since it forced the gap on every composer.)
    - `ChatComposer/MessageComposerView.swift` adds its own `minBottomInset` (`keyboardShown || bottomSafeArea == 0 ? 8 : 0`) as the outermost `.padding(.bottom, …)`. So the interactive composer keeps an 8pt gap above the keyboard and on SE, while a flush composer (e.g. the app's locked-chat composer returned from `makeMessageComposerViewType`) simply omits it and sits flush.
    - On a home-indicator device with the keyboard **down** this is a no-op (safe area handles it). The keyboard-up gap is not a v4 regression per se, but v5's floating-composer path dropped it (both `floatingComposerBottomPadding` and `minBottomInset` collapsed to 0 while the keyboard was shown) — this restores it.
  - The space the message list reserves for the floating composer (`floatingComposerHeight`) is measured by the
    channel's floating slot, not by `MessageComposerView` — see §12.

## 6. Reactions overlay

`ChatMessageList/Reactions/ReactionsOverlayContainer.swift`

- Made `public`; added `customHorizontalOffset: CGFloat?` and a manual
  `.offset(x: messageOffsetX, y: -20)` (upstream positions the overlay itself and has no offset).
  The app passes a negative `customHorizontalOffset` to nudge reactions on some messages.
- Re-added `ChatMessage.reactionOffsetX(for:availableWidth:reactionsSize:)` (fork helper, `@MainActor`).
- ⚠️ Verify visually against upstream's overlay layout on each bump.

## 7. Bubble styling — aligned to v5 (documented only)

`MessageBubble.swift` keeps only the `showBubble` gate (see §3). Border, corner radius (token),
and RTL corner mirroring all follow **upstream v5** — no visual fork divergence beyond the gate.
The previous fork look (clear border, fixed radius 12) is documented in an inline comment.

## 8. Misc

- `MessageListView.swift`: doc note about an old scrollTo-anchor experiment (behaviour = upstream). The spacing
  under the newest item is changed — see §12.
- `LinkAttachmentView.swift`: **no functional fork change** — full upstream v5; only inline
  `- Note:` comments recording the previous image-only fork design.

## 9. Composer look — pre-v5 appearance restored (Amata)

Commit `0bccab8b`. Reproduces the composer the app had before the v5 redesign.

- `ChatComposer/MessageComposerView.swift`:
  - Leading `HStack` spacing `spacingXs` → `spacingXxs`.
  - Composer outer padding: top `spacingMd` → `spacingXs`, horizontal `spacingMd` → `spacingSm` (with the 4pt
    `HStack` spacing, the input pill sits 16pt from the screen edge).
  - `composerDivider`: height `1` → `0.8`, color `borderCoreDefault` → `borderCoreSubtle`.
  - `ComposerInputView`: removed `.padding(.vertical, tokens.spacingXxs)` after `.frame(height: textFieldHeight)`,
    so the pill is not taller than its frame height.
- `Styles.swift` — `RegularInputViewModifier`: `BorderModifier(shape: .roundedRect(cornerRadius))` replaced by
  `.clipShape(RoundedRectangle)` + `.overlay(stroke(borderCoreSubtle, lineWidth: 0.8))` (lighter, thinner border).
- `Resources/en.lproj/Localizable.strings`: `composer.placeholder.message` `"Message"` → `"Send a message"`.

## 10. Composer input height — no animation

Commit `9b6900d9`. `ChatComposer/ComposerTextInputView.swift` — `Coordinator.updateHeight(_:shouldAnimate:)` always
sets `textInput.height = height` directly; upstream wraps it in `withAnimation` when `shouldAnimate` is true. The
animation made the message list flicker on iOS 27. `shouldAnimate` is still computed and passed, but no longer used.

## 11. `MarkdownParser` — local copy without in-place `AttributedString` mutations

Commits `37317a00`, `7051c4ad`, `08c34296`. Fixes a crash in Foundation ("Path out of bounds") while formatting
markdown messages.

- `Utils/MarkdownParser.swift` (new file): copy of `StreamChat.MarkdownParser` (StreamChat **5.5.1**,
  `Sources/StreamChat/Utils/MarkdownParser.swift`), declared **internal** so it shadows the StreamChat type inside
  this module only. `MarkdownFormatter` (`MarkdownParser()`, `MarkdownParser.ParsingOptions`) picks it up with no
  code change.
- Cause: mutating an `AttributedString` with many runs (`replaceSubrange`, `insert`, `mergeAttributes`,
  `transformingAttributes`) can trap when a run is coalesced with the next one (the internal rope is rebalanced and
  an index goes stale). A first fix (`7051c4ad`) rebuilt the string for each edit, but still crashed: offsets taken
  before the edits could point past the end of the rebuilt string.
- Final fix (`08c34296`): the parsed runs are copied into an array of `MarkdownSegment`, every edit is done on that
  array with integer positions, and the result is built once with `append` (which only coalesces with the
  preceding run).
- StreamChat's `MarkdownParser.swift` is unchanged between 5.5.1 and 5.18.0 (last upstream change: #4098 "Fix
  MarkdownParser crash on long markdown with many presentation intents", already in 5.5.1 — and the fork still
  crashed with it). So the copy is current for the `from: "5.18.0"` StreamChat dependency.
- ⚠️ On each StreamChat bump, check upstream commits to `Sources/StreamChat/Utils/MarkdownParser.swift` since 5.18.0
  and port them into the copy. Drop the copy if upstream fixes the crash.

## 12. Message list ↔ composer spacing

Removes extra space between the newest item of the message list (last message or inline typing indicator) and the
composer, and makes the floating composer reserve its real height.

- `ChatMessageList/MessageListView.swift` — **no phantom space under the newest item** (commit `c670c37b`). The scroll
  content is a `VStack` holding an offset-reading `GeometryReader`, then the messages. The list is flipped, so the
  reader sits **below** the newest item. Upstream zeroes the reader height and the stack spacing only when
  `shouldMessagesStartAtTheTop` is on; in the default mode the reader's 10pt ideal height plus the default ~8pt
  `VStack` spacing added ~18pt above the composer (docked and floating). The fork uses `VStack(spacing: 0)` and
  `.frame(height: 0)` in every mode. The reader's `minY` (the scroll offset) is unchanged.
- `ChatChannel/ChatChannelView.swift` — **the floating slot measures the composer**. The `composerView` inside
  `FloatingComposerContainer` gets a `.background(GeometryReader)` that sets `FloatingComposerHeightPreferenceKey`
  to its height. Upstream reports that height from inside `MessageComposerView`, which had two problems:
  - A composer returned from `makeMessageComposerViewType` that is not `MessageComposerView` (the app's locked-chat
    view) reported nothing, so the list kept the default reserve (`inputViewMinHeight + 60`) or the last height of
    the previous composer, and the composer covered the last message (seen on iPhone SE).
  - The measured height excluded `MessageComposerView`'s outer `minBottomInset` (§5), so with the keyboard shown or
    on SE the composer sat 8pt higher than the reserve and touched the last message.
- `ChatComposer/MessageComposerView.swift`: its `.preference(key: FloatingComposerHeightPreferenceKey.self, …)` is
  removed. The internal `composerHeight` is still measured and still positions the suggestions and the snack bar.
- `ChatChannel/Utils/ChatChannelHelpers.swift` — `FloatingComposerHeightPreferenceKey.reduce` ignores `0`
  (upstream: `value = nextValue()`). The wrapped composer reports nothing, so it contributes the default `0`, which
  is merged after the slot's `.background` value and overwrote it; `ChatChannelView` then dropped it
  (`guard value > 0`) and the reserve stayed at the default.
- Result (glass composer, keyboard down): reserve = composer height + bottom safe area, e.g. iPhone 17 `52 + 34 = 86`,
  iPhone SE `60 + 0` (52 + 8 `minBottomInset`); the locked view reserves its own height.
- ⚠️ On each bump, check that upstream did not add a new `FloatingComposerHeightPreferenceKey` reporter (two reporters
  would compete: the last non-zero one wins) and that the slot still wraps every composer.

## 13. Composer input trailing view — configurable vertical alignment

Lets the view returned by `makeComposerInputTrailingView` (inside the input pill, after the text) stay vertically
centered on the text input when it grows to several lines. Amata puts its speech-to-text button there.

- `ChatComposer/ComposerConfig.swift`: new `inputTrailingViewAlignment: VerticalAlignment` property and `init`
  parameter (last, default `.bottom`, so callers and upstream behaviour are unchanged).
- `ChatComposer/MessageComposerView.swift` — `ComposerInputView.inputView`:
  - The `HStack` holding the text input and the trailing view uses `utils.composerConfig.inputTrailingViewAlignment`
    (upstream: `.bottom`).
  - The trailing view's `.padding(.bottom, tokens.spacingXs)` is only applied with `.bottom`; with any other alignment
    the bottom padding is `0`, so `.center` centers the view exactly.
- With `.center`, the view is centered on the whole left column: the text input **and** the "send in channel" toggle
  when `sendInChannelShown` (threads).
- The app sets `ComposerConfig(..., inputTrailingViewAlignment: .center)`.

## 14. Voice recording — optional stop button

Lets the app hide the stop button of a locked voice recording. Stop (`previewRecording()`) only keeps the recording in
the recording bar for a listen before confirming, while confirm already adds it to the composer, unsent: Amata drops it.

- `ChatComposer/ComposerConfig.swift`: new `isVoiceRecordingStopButtonEnabled: Bool` property and `init` parameter
  (last, default `true`, so callers and upstream behaviour are unchanged).
- `ChatComposer/Attachments/VoiceRecording/ComposerVoiceRecordingInputView.swift` — `recordingControls`: the stop button
  and its trailing `Spacer` are only added when the flag is `true`, so the trash and confirm buttons stay on each side.
- The app sets `ComposerConfig(..., isVoiceRecordingStopButtonEnabled: false)`.

## 15. Voice recording gesture — release fixes (upstream bugs)

Hold-to-record bugs, the first three in `ChatComposer/Attachments/VoiceRecording/VoiceRecordingGestureOverlay.swift`:

- **Release between 0.7 s and 1 s left the hold layout on screen.** The recording starts 0.7 s after the press, but
  `onEnded` treated any release within 1 s as a short tap (tip snackbar + early `return`), so neither
  `onRecordingReleased` nor `onRecordingCancelled` ran: the state stayed `.recording` with no finger down ("slide to
  cancel" + lock shown). The short-tap branch now also requires `!recordingState.isRecording`.
- **A previous press could start the recording.** The 0.7 s `asyncAfter` was never cancelled and only checked
  `longPressed`, so tap, release, and press again within 0.7 s started recording early, from the first press's timer.
  A `pressID: UUID?` `@State` is set on press, cleared on release, and the delayed start checks it.

- **Gesture cancelled after sliding out of the button left the recording on screen.** A cancelled `DragGesture`
  (touch taken by another gesture or the system) doesn't call `onEnded`, so `longPressed` stayed `true`: the 0.7 s
  timer still started the recording, and no release ever came. An `isPressing` `@GestureState` (reset on cancel too)
  now gates the timer, and its reset calls `handleGestureEnd()` (upstream `onEnded` body, moved, guarded by
  `longPressed` so it runs once per press).
- **Release while the recorder was still starting left the hold layout on screen (and kept recording).**
  `StreamAudioRecorder.beginRecording` is asynchronous (audio session activation, record permission, `prepareToRecord`
  on `AudioSessionQueue`, then `record()` on main). A `stopRecording()` in that window stops nothing and no finish
  callback comes, then the recorder starts with no finger down. `ChatComposer/MessageComposerViewModel.swift`: new
  `isRecorderStarting` and `isStopPendingOnRecorderStart`. `ChatComposer/MessageComposerViewModel+Recording.swift`:
  - `startRecording()` sets `isRecorderStarting`; its completion clears it and, if a stop came in meanwhile, resets
    `audioRecordingInfo` to `.initial` and calls `stopRecording()` again.
  - `stopRecording()` only sets `isStopPendingOnRecorderStart` while the recorder is starting (stopping it then would
    deactivate the audio session in the middle of its start).
  - Only one start in flight: `startRecording()` while `isRecorderStarting` doesn't start the recorder again, it reuses
    the running start by dropping its pending stop. Before, press, release, press again started the recorder twice:
    the first start's completion cleared the flags of the second, which then recorded with no finger down.
  - `audioRecorder(_:didFinishRecordingAtURL:)`: the early return for an empty recording (`audioRecordingInfo ==
    .initial`) now also resets `recordingState` to `.initial` (upstream left it at `.recording`), unless a new
    recording is starting.
  - `audioRecorder(_:didFailWithError:)` clears both flags.

- **Snack bar never dismissed** (e.g. "Hold to record. Release to save." shown again right after it went away).
  `CommonViews/SnackBarView.swift` — `View.snackBar(text:duration:bottomOffset:)`: the timer only started in
  `SnackBarView.onAppear`, so a snack bar kept on screen without appearing again had none. The modifier now drives the
  dismissal with `.task(id: text.wrappedValue)` on the host view, and passes no `onDismiss` to `SnackBarView`.

Upstream has the same code: drop this section if a later upstream release fixes it.

## 16. Voice recording — microphone permission denied

Upstream only shows the generic "Recording stopped" snack bar when microphone access is denied, on every hold, with no
way to reach Settings. The fork exposes the case so the app can show its own alert.

- `ChatComposer/MessageComposerViewModel.swift`: new `@Published public var isRecordPermissionDenied = false`.
- `ChatComposer/MessageComposerViewModel+Recording.swift` — `didFailWithError`: when the microphone permission is
  denied (read again through the private `isMicrophoneAccessDenied`, since `AudioRecorderError.noRecordPermission()`
  can't be told apart from other recorder errors), sets the flag instead of the snack bar. Adds `import AVFoundation`.
- The app presents the alert (Open settings / Cancel) from `CustomTrailingComposerView`, bound to the flag.

## Demo & tests

- `DemoAppSwiftUI/`: `CustomAttachment`, `CustomComposerAttachmentView`, `ViewFactoryExamples`,
  `AppleMessageComposerView` — adopt the `layout` param / options form / iOS-15 cleanup.
- `StreamChatSwiftUITests/`: `MessageListView_Tests` keeps the fork's system-message snapshot tests
  (+78 lines); `ViewFactory_Tests` passes `layout: .all`.
- All message-render snapshots need re-recording (layout changed).

## Reconciling on the next upstream bump — risk order

1. **Custom-attachment `layout` API** — public protocol/options surface; conflicts hard. New upstream callers of
   `hasCustomAttachment(message:)` merge without a conflict but do not compile (see §4).
2. **`MessageView` composition** — upstream reworks message rendering frequently.
3. **`showBubble` plumbing** — spans `MessageItemView`/`MessageContainerView`/`MessageView`/`MessageBubble`/`Styles`.
4. **Padding/spacer** (`MessageItemView`, `MessageContainerView`), **reactions offset**.
5. **`MarkdownParser` copy** — no merge conflict, but it silently drifts from StreamChat's version (see §11).
6. **Composer look** (`MessageComposerView`, `RegularInputViewModifier`, placeholder string), composer height
   animation, list ↔ composer spacing (§12: `MessageListView`, floating slot measurement) and input trailing view
   alignment (§13: `ComposerConfig`, `ComposerInputView.inputView`), optional voice recording stop button (§14:
   `ComposerConfig`, `ComposerVoiceRecordingInputView.recordingControls`) and voice recording gesture release fixes
   (§15: `VoiceRecordingGestureOverlay`, `MessageComposerViewModel` recording, `View.snackBar`) and denied microphone
   flag (§16: `MessageComposerViewModel` recording) — small, local edits.
7. Platform availability (iOS 16 minimum, many small edits across ~25 files — keep the fork side), composer
   alignment, misc — usually trivial.

## Merge notes — 5.18.0

Merge of tag `5.18.0` into the fork (base before: 5.5.1). 8 files conflicted; everything else merged automatically,
and every section above was checked in the merged code afterwards.

| File | Resolution |
|---|---|
| `StreamChatSwiftUI.xcodeproj/project.pbxproj` | Fork: deployment target `15.6` (§1; raised to `16.0` afterwards). |
| `ChatChannel/ChatChannelView.swift` | Fork floating rule on top of upstream's new `ignoresBottomSafeArea`, excluding split view (§5); fork overlay without the iOS-14 branch (§1). |
| `ChatChannelList/ChatChannelListView.swift` | Upstream: `setupTabBarAppeareance()` and its caller were removed upstream (`c19b51f0`), so the fork no longer changes this file. |
| `ChatMessageList/MessageContainerView.swift` | Upstream structure + fork `showBubble`, bubble gesture and `deliveryStatusView` (§5). |
| `ChatMessageList/MessageView.swift` | Poll view: fork `availableWidth` + upstream `translationLanguage`. |
| `.github/workflows/release-*.yml` | Upstream. The differences came from an earlier `upstream/v4` merge, not from fork changes. |

Change without a conflict: `MessageViewModel.swift` — new upstream call to `hasCustomAttachment(message:)` changed to
`layout: .all` (§4).

Do not merge `upstream/v4` into this fork: it is based on v5, and v4 releases conflict on v4/v5 structure. Take v4
fixes from their v5 ports instead.
