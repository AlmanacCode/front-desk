# Security

## Reporting a vulnerability

Report it privately with GitHub's **Report a vulnerability** button on this repository's Security
tab. Please don't open a public issue. We answer within 7 days, and tell you when a fix ships. If
you want credit in the release notes, say how to name you.

Supported: the latest release. Updates install automatically, so fixes reach everyone through it.

## What Front Desk changes about your Mac

macOS asks before any app may read other apps' windows (Accessibility, Screen Recording) or send
them input. You give those two switches to Front Desk once. From then on:

**Any program running as you can ask Front Desk to use your Mac.** That includes agents, and
also any script, package install step or editor extension running under your account. Without
Front Desk, such a program could not read your Messages window or click in Mail, because macOS
asks per app; with it, one app's switches serve every program that runs as you. We accept this
because agents already run with your shell, which can do nearly anything you can, and because a
check on which program is calling cannot be made to hold: any program can run our signed `computer`
command.

What does hold:

| You can rely on | How |
|---|---|
| Other users on the Mac cannot connect | The socket is in a folder only you can open (`0700`, socket `0600`), and the host checks each connection's user ID |
| Nothing reaches the engine except the host | The engine runs as the host's child over a private pipe. Its socket sits in the same private folder and serves only the host's own processes, and the engine refuses to start at all unless Front Desk started it. No network port |
| You see every request | The menu bar shows who is working, and **Recently** lists what each agent did, reads and screenshots included |
| Names can't be faked | An agent's name comes from the code signature of the app it runs in, not from an environment variable. Anything else shows as "Unknown program" |
| Stop and Stop All | Stop refuses calls from the session and its identified process. ⌃⌘⎋ pauses all callers, including new ones, until 15 seconds pass without a call. Quit makes the installed CLI return a stopped error. A program running as you can still edit local files or start apps itself |
| Some apps are never used | Agents are always kept out of Front Desk itself, macOS security/authentication prompts, and the login window, so an agent can't approve its own OS prompts. Password managers, Keychain Access, System Settings, and iPhone Mirroring are kept out by default; you can add any app (including terminals or editors) in Settings |
| Agents can't loosen those rules from a shell | Your "Keep agents out of" choices are kept in the keychain, not in preferences a shell can rewrite |
| Code mode has no direct filesystem access | The sandboxed runner has no files, network, processes or timers. A caller can attach a local PDF to one evaluation. The host reads it under Front Desk’s permissions and checks the Preview block setting. The caller may also supply one exact output path. An explicit export can create a new local PDF there. JavaScript cannot choose either path through the PDF API or overwrite an existing file. Returned content can persist in variables. |
| App text stays private | It is redacted in the system log and never put in "Copy a report" |

## What it can't protect you from

**Agents can be tricked by what they read.** A web page or an email can contain instructions, and
an agent may follow them. Kept-out apps stop an agent from using those apps' windows, not from using
its own shell. Keep agents out of apps you can't afford to have misused, watch the name tag, and
press ⌃⌘⎋ when something looks wrong. The skill tells agents to treat app content as untrusted and
to hand passwords, payments and CAPTCHAs back to you; that is advice to the model, not a control.

## Network

The only automatic traffic is Sparkle's daily update check, to this project's GitHub releases. Updates are signed twice: with our Developer ID (notarized by Apple) and with an EdDSA key that never leaves the release signer's keychain. Zero telemetry, zero analytics, and no system profile are sent. The engine's usage reporting is left out of our build at compile time.

## Supply chain

The engine is built in CI from a pinned upstream commit with reviewed patches
(`vendor/cua-driver/`), and the app embeds only a build whose SHA-256 is committed. Sparkle is
pinned to an exact version. Every piece of code is signed with the hardened runtime and no
debugging entitlement. GitHub Actions are pinned by commit.

## What counts as a vulnerability

Yes: another user reaching your socket; any process reaching the engine directly; an agent
operating a built-in kept-out app; getting past Stop; a name tag showing a name the caller didn't
earn; code mode reaching files, the network or another process; app text in logs or reports; an
update installed without a valid signature.

No: a program running as you using Front Desk (that is the design, above); an agent following
instructions it read in an app; anything that needs your password or physical access.
