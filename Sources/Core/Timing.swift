// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Wire

/// Every duration the host waits for, in one place, each with its reason. Values marked
/// "initial" are starting points that the hung-app and latency experiments will set.
public enum Timing {
    /// 10 s: a cold start of the reading-and-input child, its MCP handshake and first reply.
    /// It is a ~50 MB binary that loads AppKit and ScreenCaptureKit before it answers. Initial.
    public static let engineStart: Duration = .seconds(10)

    /// 5 s: one read or one action. Accessibility calls block inside the child, and the host
    /// cannot set the child's own accessibility timeout, so this deadline is the only guard
    /// against one hung app blocking every agent. Initial.
    public static let engineCall: Duration = .seconds(5)

    /// 1 s: after SIGTERM, how long a child generation gets to exit before SIGKILL.
    public static let engineExitGrace: Duration = .seconds(1)

    /// Waits before respawning after the 1st, 2nd and 3rd-or-later failure in a row, so a child
    /// that dies at once does not spin.
    public static let engineRestartDelays: [Duration] = [.seconds(1), .seconds(2), .seconds(4)]

    /// 5 min: failures older than this no longer count against `Limits.engineFailuresPerWindow`.
    public static let engineRestartWindow: Duration = .seconds(300)

    /// 20 s: how long an app Front Desk opened, or one that started this soon after an agent's input,
    /// is the agents' doing if it comes to the front. Most apps that do it ask as their first window
    /// appears (under 2 s); a chat app finishing its first sync was seen doing it about 10 s after a
    /// background open, and a game a launcher started on an agent's click about 5 s after it.
    public static let launchWatch: Duration = .seconds(20)

    /// 2 s: an app Front Desk brings forward because the person asked (a window raised for an ask)
    /// comes forward within this; a raise waits on the app's accessibility answer, about 1 s at most.
    public static let ownActivation: Duration = .seconds(2)

    /// 1 s: a click or a key press (⌘-Tab switches as ⌘ is released) this close before an app came
    /// to the front means the person may have brought it there.
    public static let personSwitch: Duration = .seconds(1)

    /// 60 s: with no call from a session for this long, its apps are released. Agents have no
    /// turn-end signal we can read without editing their settings, so this stands in for one.
    public static let idleRelease: Duration = .seconds(60)

    /// 15 s: a Stop clears once the stopped agent has made no call for this long. An agent that
    /// obeys goes quiet and can work again on the user's next request; one that keeps retrying
    /// stays stopped.
    public static let stopClear: Duration = .seconds(15)

    /// 30 min: with no call for this long, the session's record is dropped.
    public static let sessionRecord: Duration = .seconds(1_800)

    /// 5 s: the user counts as using an app until they have been quiet in it this long. Long
    /// enough to cover a pause between words, short enough that the agent is not held up.
    public static let userQuiet: Duration = .seconds(5)

    /// How long one call may wait for the user to pause, by the agent's shell. The whole call must
    /// still answer before the shell gives up on it.
    /// 2 min: a person who has not touched their Mac for this long is treated as away while an
    /// agent waits on an ask. Long enough that reading or thinking is not "away"; short enough
    /// that an agent at night stops after its first wait instead of polling until its limit.
    public static let personAway: Duration = .seconds(120)

    public static func userWaitCap(for shell: AgentShell) -> Duration {
        switch shell {
        // Codex's shell yields a command at 10 s; the call needs time left to answer.
        case .codex: .seconds(8)
        // Claude Code and Antigravity allow long-running commands (120 s+ / backgrounded).
        case .claudeCode, .antigravity: .seconds(100)
        // An unknown shell may impose a short command deadline.
        case .other: .seconds(8)
        }
    }

    /// 0.25 s: while an action waits for the user to pause, how often it looks again. The quiet
    /// rule is 5 s, so the action starts at most a twentieth of that late.
    public static let userPoll: Duration = .milliseconds(250)

    /// 0.1 s: how far apart the activity tap's time for an event and the window server's may be
    /// for the two to count as the same event. The tap's callback runs within milliseconds of the
    /// window server's stamp; the user cannot press two keys this close by hand.
    public static let sameEvent: Duration = .milliseconds(100)

    /// 24 h: how long a session's next element ID is kept after its last call, across host
    /// restarts. Far longer than the session record, because an agent may come back to a
    /// conversation after an hour still holding IDs, and none may ever name a different element.
    public static let savedElementIDs: Duration = .seconds(86_400)

    /// 0.1 s: the longest one Accessibility read of where the keyboard is may take. Two such reads
    /// go around every input; a person's app that is busy must not hold every agent up, and the
    /// window server's own answer, which never waits for an app, comes first anyway.
    public static let keyboardRead: Duration = .milliseconds(100)

    /// The system announces panel focus before the remote view is attached.
    /// Sample at most once per 120 Hz frame and abandon an unclaimed notification.
    public static let panelFocusPoll: Duration = .milliseconds(8)

    /// 1 s: the longest Front Desk spends giving the keyboard back, across all its ways.
    public static let keyboardGiveBack: Duration = .seconds(1)

    /// 50 ms: after asking for the keyboard back, how long to wait before reading where it is.
    /// The window server applies a focus change within a frame or two.
    public static let keyboardSettle: Duration = .milliseconds(50)

    /// 30 s: how long an app an agent sent input to stays watched. A person's key press that goes
    /// into it while it is not in front means their keyboard was taken, and it is given back.
    public static let keyboardWatch: Duration = .seconds(30)

    /// 5 s: after Front Desk gave the keyboard back because the person was using it, how long the
    /// agents that held those apps wait before their next input. The same quiet as `userQuiet`.
    public static let keyboardPause: Duration = .seconds(5)

    /// Check held apps for exited agents and the idle release deadline once a second.
    public static let sweep: Duration = .seconds(1)

    /// Reconcile permissions and perform lightweight bookkeeping every four seconds at rest.
    public static let idleSweep: Duration = .seconds(4)

    /// Clean up old runners and cache files once a minute. Both expire on the session record's
    /// half-hour timescale, so neither needs to wake the host every second.
    public static let maintenanceSweep: Duration = .seconds(60)

    /// 1 s: after the activity watcher starts, how long its own test key press may take to reach
    /// it. It arrives in milliseconds when macOS delivers key presses at all.
    public static let activitySelfTest: Duration = .seconds(1)

    /// 24 h: Recently forgets entries older than a day. It is the user's record of what agents did
    /// today, kept short so it never becomes a history of their work.
    public static let recentlyKept: Duration = .seconds(86_400)

    /// 2 s: how long an input waits for the person to let go of a held Shift, Control, Option,
    /// Command or mouse button. A shortcut or a Shift-click takes well under a second; holding longer is
    /// someone at work, and the agent is told to run its command again.
    public static let heldModifierWait: Duration = .seconds(2)

    /// A shared file panel can redirect keys for several frames before macOS identifies its
    /// owner. Leave a gap longer than the measured 36–113 ms transfers and a typical inter-key gap.
    public static let dialogTypingGap: Duration = .milliseconds(350)

    /// 1 s: after an input that copies, how long the app is given to write the clipboard before the
    /// person's is put back. Apps write it while handling the event, within milliseconds.
    public static let copyLands: Duration = .seconds(1)

    /// 10 ms: how often the clipboard is looked at meanwhile. The person's own paste in that moment
    /// would get the agent's copy, so their clipboard goes back within one look of the write.
    public static let copyPoll: Duration = .milliseconds(10)

    /// Keep the cursor visible over several frames without making every click wait for a long arc.
    public static let cursorGlideMilliseconds: Double = 90

    /// Keep all twenty drag samples. Shorten only the path between the initial
    /// press and the drop, leaving the native pickup and release waits intact.
    public static let dragPathMilliseconds: Double = 160

    /// Adjacent script operations may share a native button snapshot for one 60 Hz frame.
    /// A pause in the script or waiting for the person forces another read.
    static let adjacentRead: Duration = .milliseconds(16)

    /// Coalesce bursts of accessibility notifications. Quiet is a cue to read the result,
    /// never evidence that the operation succeeded.
    public static let settleQuiet: Duration = .milliseconds(60)

    /// 5 s: the longest an action waits for its app to settle. A spinner or a ticking clock never
    /// goes quiet; the state is read anyway.
    public static let settleCap: Duration = .seconds(5)

    /// 4 s: after `app` opened an app, how long it waits for the app's first window. Most apps draw
    /// one within a second or two of LaunchServices answering; a cold Electron app can take
    /// several. Initial.
    public static let launchWindow: Duration = .seconds(4)

    /// Give a native app up to two seconds to populate controls after showing its window.
    public static let controlWait: Duration = .seconds(2)

    /// Start at 30 ms so a window available on the next few frames can be read promptly.
    public static let launchInitialPoll: Duration = .milliseconds(30)

    /// Cap the interval at 250 ms while a slow app initializes.
    public static let launchPoll: Duration = .milliseconds(250)

    /// 2 s: after input to an app with no window open (File > New, ⌘N), how long the output waits
    /// for the window it opens. AppKit lists a new document's window within a few hundred
    /// milliseconds of the menu press; an app in the background can take longer.
    public static let newWindow: Duration = .seconds(2)

    /// 2 s: the wait for a first window stops with this much of the call left, so the window's read
    /// and the reply still fit before the shell gives up.
    public static let launchReserve: Duration = .seconds(2)

    /// 3 s: how long the engine may walk one window's elements. A huge window is cut short (the
    /// output says so) rather than holding the call past the engine call deadline.
    public static let readWalk: Duration = .seconds(3)

    /// Only on a failed post-input read. Cover the first few frames of a closing
    /// window, then allow two more observations during AppKit's animation.
    static let closureChecks: [Duration] = [.milliseconds(30), .milliseconds(60), .milliseconds(120)]

    /// A short exact-window read after an uncertain write. It must leave time to return the
    /// original Problem even if the same app still will not answer.
    public static let ambiguousObservation: Duration = .seconds(2)

    /// 1 s: a batch line does not start with less than this left before the call's deadline; it
    /// stops with `deadline_reached` so the agent still gets the state in time.
    public static let lineReserve: Duration = .seconds(1)

    /// 50 ms: how often the host checks whether a starting engine daemon takes connections. It is
    /// ready within a few hundred milliseconds; a short poll starts the first call sooner.
    public static let engineSocketPoll: Duration = .milliseconds(50)

    /// 1 s: the longest the host waits for an app to answer one of its own Accessibility reads
    /// (focus, selection, focused window). These are small reads; an app slower than this is busy,
    /// and the output goes without them.
    public static let accessibilityRead: Duration = .seconds(1)

    /// 0.5 s: code that is still running this close to its call's deadline, without calling
    /// `computer`, is ended, so the agent's shell still gets the output before it gives up.
    public static let scriptReplyMargin: Duration = .milliseconds(500)

    /// 1 s: code still running this long after the user pressed Stop (it caught the error, or loops
    /// without calls) is ended. Code that obeys stops at its next call, within milliseconds.
    public static let scriptStopGrace: Duration = .seconds(1)

    /// 0.25 s: how often the host looks at running code: its deadline, a Stop, its memory. Each look
    /// is one system call; a quarter second keeps a Stop's grace within a quarter of its length.
    public static let scriptWatch: Duration = .milliseconds(250)
}
