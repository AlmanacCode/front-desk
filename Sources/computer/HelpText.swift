// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

/// The whole reference an agent needs, in one screen. Commands appear here only once they work.
enum HelpText {
    static let text = """
        computer: see and operate apps on this Mac. Part of \(Product.name), computer use for every agent.

        Usage
          computer <command> [arguments]     run one command
          computer <<'EOF'                   run several commands, one per line. Stops at the first
          <command>                          line that fails. What changed is printed once, at the end.
          EOF
          computer js <<'JS'                 run JavaScript (code mode, below)
          <code>
          JS

        Pick an app (prints its window)
          app <name|pid|title>     name, bundle ID, .app path, PID (e.g. pid:123), or a window title.
                                   A running instance with a window wins. Opens an app behind
                                   the user's app if needed. The user opens apps that come forward.
          apps                     running processes with PIDs and windows, and installed apps.
                                   Agents are kept out of apps marked (protected).
          window <title>           switch to a matching window across the app's processes

        Browser tabs (zero-flag multi-profile Chrome/Brave/Edge/Arc, runs in background)
          browsers                 list connected browser profiles and upload readiness
          tabs [--profile name]    list open tabs across connected browser profiles
          tab run '<json>'         run a multi-step semantic transaction in ONE call
          parallel '<json>'        open and run multiple background tabs concurrently in ONE call
          skill list|save|run|delete  save and replay local parameterized browser workflows
          jev status|enable|disable|choose|verify|locate  opt-in System-1 decisions (off by default)
          tab new <url> [--profile name] [--foreground | --prefer-downloads]
                                   open a background tab (grouped under Front Desk) and print state
          tab <id> [--profile name]
                                   select an open tab and print its state
          tab [id] state [--full] [--screenshot] · read [what|css] · ocr [query] · click-text <text>
          tab [id] click <id|x,y|label> · fill <label> <val> [--enter] · check/uncheck <label>
          tab [id] set <id> <text> · type <text> · paste <text> · key <keys> · wait <text>
          tab [id] scroll <id|x,y> <dir> [pages] · drag <x,y> <x,y> · upload <id|label> <file...>
          tab [id] goto <url> · back · forward · reload · eval <js> · network · fetch <url>
          tab [id] selection · webmcp [tool json] · focus · close · detach

        Read
          state                    what changed since your last output
          state --full             the whole tree again (IDs stay the same) and the app's
                                   instructions; run it after your context was summarised
          state --screenshot       what changed, plus a screenshot of the same moment
          find <words>             elements whose line has all the words (any order or case),
                                   with their parents and children; up to 50 matches
          screenshot [--out file]  save a picture of the window; --out copies it to a new file

        Act (each prints what changed)
          click <id|x,y>           options: --right  --middle  --double  --count <n>  --with super|shift|alt|ctrl
          set <id> <text>          write the value of a (settable) element directly
          type <text>              send keystrokes to the focused element. The app's own
                                   substitutions apply (smart quotes, autocorrect): for code,
                                   quotes and exact text, use paste or set
          paste <text>             insert the text exactly at the caret; best for long or
                                   multi-line text. Never uses the user's clipboard
          key <keys>               Return, Tab, Escape, Down, super+s, ctrl+shift+Tab
                                   (xdotool names; cmd and option also work; several keys,
                                   separated by spaces, are pressed in turn)
          scroll <id|x,y> <up|down|left|right> [pages]
          drag <x,y> <x,y>
          select <id> <text>       select text inside a text element
                                   options: --before  --after  --prefix <text>  --suffix <text>
          action <id> <name>       run one of the element's "Secondary Actions", e.g. action 7 Raise
          menu <item> > <item>     choose from the app's menu bar, e.g. menu File > Save As…
          menu <id> > <item>       open the pop-up, menu button or page menu <id> and choose
                                   its item in one call, e.g. menu 12 > Office supplies

        Arguments
          <id>     the number that starts an element line. IDs never repeat in a conversation, so
                   an ID also says which app it belongs to.
          x,y      pixels in the latest screenshot, from its top left
          <text>   everything after one space, exactly. \\n is a line break, \\\\ a backslash.
                   In a one-line command, quote it for your shell: computer set 4 'a\\nb'
          type, key, paste, menu and x,y go to the app you used last.

        When the user is using the app
          A command waits until they pause. If they keep going, it stops with [user_acting]:
          run it again, and don't end your turn. If they or the app changed the window since
          your last output, the command still runs when the change is not in its way, and the
          output first says what changed. If it is in the way (they typed in the field you
          write to, changed the element you named, moved the focus, opened another page, or
          the window changed under your point), it stops with [app_changed] and prints the
          state: decide again from it.

        When you need the person
          A step only they can do (a sign-in, a password field, an app that must be in front)
          ends with [waiting_for_person]: \(Product.name) has asked them on screen. Never type a
          password, card number or one-time code yourself.
          wait [ask] [--for 30m]   wait for their answer, then print what changed. Exits 75
                                   while they have not answered yet: run it again, and don't
                                   end your turn, unless it says the person is away: then do
                                   other work or tell your user. 77 [declined_by_person]: they
                                   said not now.
          ask <reason> [--until-gone <id>] <words>
                                   ask them yourself, then wait. Reasons: sign-in, captcha,
                                   payment, step. Done once element <id> is gone, if given

        Output limits
          A tree larger than about 5,000 tokens is cut short; the whole tree is saved to a file
          whose path is printed. Values longer than 1,000 characters are cut the same way.

        Code mode: JavaScript, variables kept for this conversation
          mcp                      serve the same code mode to an MCP client over stdio
          js <code>                run code: computer js 'computer.app("Notes").click(12)'
          js <<'JS' … JS           read the code from stdin
          js --pdf /path/file.pdf 'computer.pdf()'    read saved pages without opening Preview
          js --pdf /path/file.pdf 'computer.pdf({pages:[3,1],rotations:[90,0],export:true})'
                                   export a temporary session copy in that order, turning page 3 clockwise
          js --pdf /path/input.pdf --pdf-output /path/new.pdf 'computer.pdf({pages:[2,1],export:true})'
                                   save one new PDF in an existing folder without overwriting
          js --reset               forget your variables (apps and windows stay as they are)
          computer.app(name)       print the window like `app`; return an app
          computer.apps()          return [{name, bundleId, running, windows, protected}]
          computer.run(spec)       run a multi-step semantic browser transaction in one call
          computer.parallel(tasks) open and run multiple background tabs concurrently in one call
          computer.skill           list(), save(name, spec), run(name, params), delete(name)
          computer.jev             status(), enable(key?), disable(), choose(), verify(), locate()
          computer.browsers()      return connected browser profiles [{id, browser, profile, tabCount}]
          computer.tabs(profile)   return open browser tabs; computer.tab(idOrUrl, {profile, foreground})
                                   returns a tab with run, fill, check, uncheck, waitFor, read, ocr,
                                   clickText, network, fetch, state, find, screenshot, click, set,
                                   type, key, scroll, drag, upload, goto, eval, selection, webmcp, close
          app.state()              print what changed and return it ({full: true},
                                   {screenshot: true}; {emit: false} returns without printing)
          app.find(words)          return every matching element; app.elements(): all of them.
                                   Element: {id, role, title, description, value, placeholder,
                                   help, settable, states, actions, parent, depth, line}
          app.screenshot()         print the file path; return {path, width, height}
          app.click(target, {mouseButton: "right", clickCount: 2, key: "super"})
          app.set(target, text)    app.type(text)   app.paste(text)   app.key(keys)
          app.scroll(target, "down", pages)   app.drag([x, y], [x, y])   app.action(target, name)
          app.select(target, text, {prefix, suffix,
                     selectionType: "text" | "cursor_before" | "cursor_after"})
          app.menu("File > Save As…")         app.windows(): the app's window titles
          app.window(title)        switch to that window and print it
          app.tabStrip()           native tabs outside web content, with selected state and element IDs
          app.windowHandles()      [{id, title, app}] with a separate app handle for each window
                                   target: an ID or an element; click and scroll also [x, y]
          Calls are synchronous (await works, not needed); no timers, files or network.
          console.log prints. After your last action, what changed is printed for you.
          Failures are thrown with .type ("element_gone"); uncaught, the code stops and the
          output shows the state, the failed line and the actions that ran.
          Codex names: computer.getApp, computer.listApps; app.getAXState, getScreenshot,
          setValue, typeText, pressKey, selectText, performSecondaryAction

        Other
          end              release your apps when your task is done, so your cursor and
                           tile go at once (else after a minute). Windows stay open.
          setup            open the one-time setup for the user (only when they said yes)
          doctor           check setup and print what is wrong
          --json           print results and errors as JSON (put it before the command)
          --help           this text

        Exit status: 0 done · 64 fix the command · 69 not available now · 75 run it again ·
        77 the user must act or said not now · 80 read the printed state and decide · 81 the user stopped you;
        end the task · 82 it may have run; check before repeating.
        """
}
