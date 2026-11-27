# Front Desk scenarios

GUI acceptance for a dedicated macOS test account or VM. The suite starts its own signed,
throwaway AppKit and WebKit windows. It checks the fixture's state independently of the CLI
response. It never uses existing documents, personal accounts, or real credentials.

1. Start the disposable test account on the console. Install the Front Desk build you are
   verifying and finish setup. Give the terminal Accessibility if you want to run the two
   synthetic typing cases.
2. Inside that account, create `~/.front-desk-acceptance-account`. Make `computer` available
   on PATH, or set `FD_SCENARIO_COMPUTER` to the installed bundle's `Contents/Helpers/computer`.
3. Run `scripts/scenarios/run-all`, `scripts/scenarios/run-all --list`, or
   `scripts/scenarios/scenario remote-save` from this repository.

Each case acquires `lockf -t 7200 /tmp/front-desk-gui.lock` before setup and releases it after
cleanup. On Macs without `lockf`, the bundled wrapper takes the same BSD file lock on the
same inode. Other GUI work must also take that lock. The scripts never remove the lock file.

Run assisted cases individually with `FD_SCENARIO_ASSISTED=1 scripts/scenarios/scenario CASE`.
The verifier must be at the test console and perform the prompted Space, permission, display
or physical-input transition. Run `engine-crash` and `host-restart` with
`FD_SCENARIO_FAULTS=1` and `FD_SCENARIO_COMPUTER` set to the exact disposable bundle helper.
These cases interrupt that install's host or engine. The opt-in switches can be combined
with `run-all`. The second-display case needs a second display. The Chromium case uses
Chrome at its standard path or `FD_SCENARIO_CHROME_APP`, with a temporary profile. Set
`FD_SCENARIO_ELECTRON_APP` to a stock Electron bundle for the local workspace redraw case.

Every case prints PASS, FAIL or SKIP. Failures and skips retain evidence in a private temporary
directory. Successful cases remove their fixture directory. `run-all` exits 1 for any failure,
77 for skips alone, or 0 when every included case passes. `scenario smoke` only links the
fixture and checks CLI help under the lock. It does not open an app or count as GUI acceptance.
