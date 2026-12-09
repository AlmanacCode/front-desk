# SPDX-License-Identifier: MIT
# The cask for the project's own tap. scripts/release fills in the version and sha256 from the
# notarized zip it builds; the url follows the release's tag.
cask "front-desk" do
  version "0.2.0"
  sha256 "43609d2567ffc6f56fdb9a1e342f851295e908131d842b54ab6c98a160d2d04e"

  url "https://github.com/AlmanacCode/front-desk/releases/download/v#{version}/Front-Desk-#{version}.zip"
  name "Front Desk"
  desc "Computer use for every agent"
  homepage "https://github.com/AlmanacCode/front-desk"

  livecheck do
    url "https://github.com/AlmanacCode/front-desk/releases/latest/download/appcast.xml"
    strategy :sparkle, &:short_version
  end

  # The app updates itself (Sparkle), so brew upgrade leaves it alone.
  auto_updates true
  depends_on macos: :sonoma

  app "Front Desk.app"
  binary "#{appdir}/Front Desk.app/Contents/Helpers/computer"

  caveats <<~EOS
    Open Front Desk from Applications to finish setup.
  EOS

  uninstall quit: "com.usealmanac.computeruse"

  # Everything the app's own Remove takes away. Remove is the better way: it deletes only the
  # skill files and links setup recorded writing, and clears the switches in System Settings while
  # macOS still knows the app. The script removes the `computer` link setup made (only while it
  # points into this app), the saved "Keep agents out of" choices, and both switches.
  zap script: {
        executable: "/bin/sh",
        args:       [
          "-c",
          "command=\"/Applications/Front Desk.app/Contents/Helpers/computer\"; " \
          "for link in \"$HOME/.local/bin/computer\" \"$HOME/bin/computer\" " \
          "/opt/homebrew/bin/computer /usr/local/bin/computer; do " \
          "[ \"$(readlink \"$link\")\" = \"$command\" ] && rm -f \"$link\"; done; " \
          "security delete-generic-password -s com.usealmanac.computeruse.keep-out >/dev/null 2>&1; " \
          "tccutil reset All com.usealmanac.computeruse >/dev/null 2>&1; exit 0",
        ],
      },
      trash:  [
        "~/.agents/skills/computer",
        "~/.claude/skills/computer",
        "~/.cursor/skills/computer",
        "~/.gemini/skills/computer",
        "~/Library/Application Support/com.usealmanac.computeruse",
        "~/Library/Caches/com.usealmanac.computeruse",
        "~/Library/HTTPStorages/com.usealmanac.computeruse",
        "~/Library/Preferences/com.usealmanac.computeruse.plist",
        "~/Library/Saved Application State/com.usealmanac.computeruse.savedState",
      ]
end
