import Combine
import Foundation

/// Distinguishes physical gestures on the Command / press-and-hold modifier keys
/// while the completed transcript HUD is visible on screen:
/// 1. **Quick double-tap (`⌘⌘`, two bare taps with `<= 680 ms` gap, no other key pressed):**
///    Switches armed clipboard choice back and forth (`✦ Processed ↔ Raw`), or summons Stargate if idle.
/// 2. **Modifier chord (e.g. `⌘ + V` to paste):** Cancels tap tracking quietly with zero spurious mic start or swap.
/// 3. **Sustained hold (`>= 420 ms` on recording key, no other key pressed):** Starts a brand-new dictation smoothly.
///
/// When the HUD is NOT showing a completed/finalizing dictation, `isHUDReadyForBareTap` is `false`
/// and pressing Right ⌘ starts recording in `0.0 ms` with zero delay.
@MainActor
internal final class BareTapCoordinator: ObservableObject {
    static let shared = BareTapCoordinator()

    var isHUDReadyForBareTap: Bool = false
    @Published private(set) var firstTapPending: Bool = false
    private var firstTapResetTask: Task<Void, Never>?
    private(set) var isAwaitingDecision: Bool = false
    private var sawChordKey: Bool = false
    private var holdTimerTask: Task<Void, Never>?
    // Forgiving 420 ms hold threshold while the review HUD is open so normal human double-taps
    // on Right ⌘ never accidentally trigger a new mic session!
    private let defaultHoldThreshold: TimeInterval = 0.42

    // Double-tap tracking across both Left ⌘ and Right ⌘ (measured from tap-1 release to tap-2 release or down)
    private var lastBareTapUpTimestamp: TimeInterval = -10
    private var currentTapDownTimestamp: TimeInterval = -10
    let doubleTapGapWindow: TimeInterval = 0.68

    // Secondary Command key tracking (e.g. Left ⌘ when Right ⌘ is the recording hold key)
    private var secondaryCommandDownAt: TimeInterval?
    private var secondarySawChordKey: Bool = false

    init() {}

    /// Returns `true` if this key-down was intercepted to check for a bare tap while the HUD is up;
    /// returns `false` if the caller should start recording immediately (`0 ms` normal path).
    func handleModifierKeyDown(
        now: TimeInterval = ProcessInfo.processInfo.systemUptime,
        holdThreshold: TimeInterval? = nil,
        onHoldConfirmed: @escaping @MainActor () -> Void
    ) -> Bool {
        guard isHUDReadyForBareTap else {
            cancelPending()
            return false
        }

        holdTimerTask?.cancel()
        isAwaitingDecision = true
        sawChordKey = false
        currentTapDownTimestamp = now
        let threshold = holdThreshold ?? defaultHoldThreshold

        holdTimerTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(threshold))
            } catch {
                return
            }
            guard let self, self.isAwaitingDecision, !self.sawChordKey else { return }
            self.isAwaitingDecision = false
            self.lastBareTapUpTimestamp = -10
            self.holdTimerTask = nil
            onHoldConfirmed()
        }
        return true
    }

    /// Called whenever any non-modifier key goes down while the HUD is visible (e.g. `V` in `⌘V`).
    func recordChordKeyDown() {
        lastBareTapUpTimestamp = -10
        clearFirstTapIndicator()
        if secondaryCommandDownAt != nil {
            secondarySawChordKey = true
        }
        guard isAwaitingDecision else { return }
        sawChordKey = true
        holdTimerTask?.cancel()
        holdTimerTask = nil
    }

    enum KeyUpOutcome: Equatable {
        /// First quick bare tap — waiting for a second tap within `doubleTapGapWindow` to confirm double-tap.
        case firstBareTap
        /// Second quick bare tap within `doubleTapGapWindow` → fire swap (`Processed ↔ Raw`)!
        case doubleTapConfirmed
        /// Released after a chord key (e.g. `⌘ + V`) → ignore quietly.
        case chordIgnored
        /// No bare-tap window was active → caller should perform normal recording stop.
        case passThroughToNormalStop
    }

    /// Evaluates recording-key modifier key-up and checks if it completes a `⌘⌘` double-tap.
    func handleModifierKeyUp(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> KeyUpOutcome {
        guard isAwaitingDecision else {
            return .passThroughToNormalStop
        }
        isAwaitingDecision = false
        holdTimerTask?.cancel()
        holdTimerTask = nil

        if sawChordKey {
            sawChordKey = false
            lastBareTapUpTimestamp = -10
            return .chordIgnored
        }
        let downAt = currentTapDownTimestamp > 0 ? currentTapDownTimestamp : now
        return registerCompletedBareTap(downAt: downAt, upAt: now)
    }

    /// Tracks bare taps on the *other* Command key (e.g. Left ⌘ `keyCode == 55` when Right ⌘ `54` is the hold key)
    /// using physical edge deduplication so dual event monitors never double-count a single tap!
    func handleSecondaryCommandTransition(
        isDown: Bool,
        now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> KeyUpOutcome? {
        guard isHUDReadyForBareTap else {
            secondaryCommandDownAt = nil
            secondarySawChordKey = false
            return nil
        }

        if isDown {
            // Physical edge deduplication: ignore duplicate key-down reports if already down.
            guard secondaryCommandDownAt == nil else { return nil }
            secondaryCommandDownAt = now
            secondarySawChordKey = false
            return nil
        } else {
            // Physical edge deduplication: ignore duplicate key-up reports if already up.
            guard let downAt = secondaryCommandDownAt else { return nil }
            secondaryCommandDownAt = nil
            let held = now - downAt
            if secondarySawChordKey || held > 0.42 {
                secondarySawChordKey = false
                lastBareTapUpTimestamp = -10
                return .chordIgnored
            }
            return registerCompletedBareTap(downAt: downAt, upAt: now)
        }
    }

    private func registerCompletedBareTap(downAt: TimeInterval, upAt: TimeInterval) -> KeyUpOutcome {
        // Measure inter-tap gap from previous keyUp to this tap's keyDown (or upAt if synthetic in tests)
        let gap = max(0, min(upAt - lastBareTapUpTimestamp, downAt - lastBareTapUpTimestamp))
        if lastBareTapUpTimestamp > 0 && gap <= doubleTapGapWindow {
            lastBareTapUpTimestamp = -10
            clearFirstTapIndicator()
            return .doubleTapConfirmed
        } else {
            lastBareTapUpTimestamp = upAt
            armFirstTapIndicator()
            return .firstBareTap
        }
    }

    private func armFirstTapIndicator() {
        firstTapPending = true
        firstTapResetTask?.cancel()
        let window = doubleTapGapWindow
        firstTapResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(window))
            guard !Task.isCancelled else { return }
            self?.firstTapPending = false
        }
    }

    private func clearFirstTapIndicator() {
        firstTapPending = false
        firstTapResetTask?.cancel()
        firstTapResetTask = nil
    }

    func cancelPending() {
        isAwaitingDecision = false
        sawChordKey = false
        lastBareTapUpTimestamp = -10
        currentTapDownTimestamp = -10
        secondaryCommandDownAt = nil
        secondarySawChordKey = false
        clearFirstTapIndicator()
        holdTimerTask?.cancel()
        holdTimerTask = nil
    }
}
