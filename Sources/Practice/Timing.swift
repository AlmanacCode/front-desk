// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// The practice agent's waits and limits.
enum Timing {
    /// 1.2 s: setup's window takes 0.7 s to slide over the postcard; the rest lets the user see
    /// it covered before the writing resumes.
    static let coverSlide: Duration = .milliseconds(1_200)
    /// 1 s: the user is using the postcard; the command's help says run it again after a pause.
    static let runAgain: Duration = .seconds(1)
}

enum Limits {
    /// 240 steps of two characters: about two minutes of underline, long enough to find the keys.
    static let underlineSteps = 240
    /// 2 commands in a row that may or may not have run: one is a Stop or a hiccup landing mid-way,
    /// and running it again tells which; two means something is wrong, so the practice says so.
    static let unsureInARow = 2
}
