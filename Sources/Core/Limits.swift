// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// Every count the host enforces, each with what it protects.
public enum Limits {
    /// 60 × 40 points: a smaller window is a helper, not a window of the app's: the 52 × 20 point
    /// window-sharing button macOS adds to a window being captured, a caret indicator. It is the
    /// window's own size: Stage Manager's picture of a narrow window in its strip is smaller
    /// (Calculator's is about 50 × 107).
    public static let windowMinimumWidth = 60.0
    public static let windowMinimumHeight = 40.0

    /// After this many child failures inside `Timing.engineRestartWindow`, the host stops
    /// respawning and calls fail with `computer_not_running`: something is wrong that a restart
    /// will not fix, and a crash loop would only burn the Mac's CPU.
    public static let engineFailuresPerWindow = 5

    /// Recently keeps at most this many entries: more than a day of agent work, while the menu
    /// shows the newest three.
    public static let recentlyEntries = 200

    /// Each Recently row keeps its last this many steps: enough to retrace a task, few enough that a
    /// long session does not grow without end.
    public static let recentSteps = 100

    /// Typed and pasted text in Recently is cut to this many characters: enough to recognise it,
    /// short enough that the menu never becomes a copy of what the user wrote.
    public static let recentText = 40

    /// About 5,000 tokens of state text per output. Codex's shell keeps 10,000 tokens of a
    /// command's output and Claude Code moves output over about 30 KB to a file, so a larger tree
    /// is cut here and saved whole to a file instead.
    public static let outputCharacters = 20_000

    /// 64 MB: the most of the person's clipboard kept in memory around an input that copies, so it
    /// can be put back exactly. A larger clipboard (a big image) is not read at all, and the copy
    /// is reported as changing it.
    public static let clipboardKept = 64 << 20

    /// One value longer than this is cut, and saved whole to a file.
    public static let valueCharacters = 1_000

    /// Direct children shown for a long list in the default state.
    static let childPreview = 100

    /// `find` prints at most this many matches, with their parents and children.
    public static let findMatches = 50

    /// The most elements one read walks: well above the largest windows agents use (a full tree's
    /// 99th percentile is about 700 lines), so only pathological pages are cut.
    public static let readElements = 3_000

    /// Maximum parent-child depth retained from a single window read.
    public static let readDepth = 64

    /// Screenshots are at most this many pixels on their longest side and on their shortest side.
    public static let screenshotLongestSide = 2_048
    public static let screenshotShortestSide = 768

    /// Wheel notches for one page of `scroll`. A notch moves a few lines, so ten move about a
    /// window's height in a typical list. Initial; the latency and scrolling experiments set it.
    public static let scrollNotchesPerPage = 10

    /// 1 GiB of memory for one session's JavaScript. A page of state text is kilobytes, so code
    /// never needs this; a runaway `push` loop passes it in seconds. It protects the Mac's memory.
    public static let scriptMemoryBytes: UInt64 = 1 << 30
}
