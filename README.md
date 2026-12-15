# claude-minitoo

Show what your Claude Code sessions are doing on a Divoom MiniToo.

<img src="docs/screenshots/three-sessions.png" width="320" alt="Three Claude Code sessions on the MiniToo: one waiting for you, one working and one done">

## How it works

The MiniToo has a small 160×128 screen. It doesn't run apps: you send it an image and it keeps showing it.

Images go over **Bluetooth** (RFCOMM channel 1). As far as anyone knows, the USB port can't be used for this. The app does three things:

1. Draws a 160×128 image and encodes it as a JPEG (`Sources/TextRenderer.swift`).
2. Wraps it in the Divoom protocol, the same way the Divoom app does (`Sources/MiniTooProtocol.swift`).
3. Sends it to the MiniToo over Bluetooth (`Sources/BluetoothSender.swift`).

The protocol details come from [divoom-minitoo](https://github.com/bugzmanov/divoom-minitoo) (FINDINGS.md §8i) and [divoom-minitoo-osx](https://github.com/alvinunreal/divoom-minitoo-osx). No Python, Homebrew or `blueutil` needed: it's a single binary.

One thing to watch out for: the MiniToo also has a square 128×128 format. That one shows a border, and sending a 160×128 image in it makes the MiniToo reboot. So this app only uses JPEG.

## Download

Download `claude-minitoo-<version>.zip` from [Releases](https://github.com/joeykamsteeg/claude-minitoo-app/releases/latest) and unzip it. It's a universal app for Apple silicon and Intel Macs, and needs macOS 13 or later.

The app isn't notarized by Apple, so the first time macOS refuses to open it ("can't be opened" or "Apple could not verify"). Either:

- open it once, then go to **System Settings → Privacy & Security** and click **Open Anyway**; or
- remove the quarantine flag in Terminal:

  ```bash
  xattr -dr com.apple.quarantine ~/Applications/claude-minitoo.app
  ```

Then follow [Running it](#running-it). Prefer to build it yourself? See [Building](#building).

## Building

You need macOS 13 or later and the Xcode Command Line Tools (`xcode-select --install`).

```bash
./build.sh
```

This builds `build/claude-minitoo.app`, a universal app for Apple silicon and Intel Macs.

The app icon is drawn in code (`Tools/AppIcon/main.swift`). After changing it, run `./make-icon.sh` to save it again as `Support/AppIcon.icns`.

## Running it

1. Pair the MiniToo in **System Settings → Bluetooth**. If the Divoom app is open on your phone, disconnect your phone first.
2. Move the app to the Applications folder in your home folder (`~/Applications`) and open it. If you built it yourself: `cp -R build/claude-minitoo.app ~/Applications/ && open ~/Applications/claude-minitoo.app`
3. The first time, macOS asks whether claude-minitoo may use Bluetooth. Click **Allow**.
4. Click the claude-minitoo icon in the menu bar and turn on **Hooks** under "Claude Code". That installs the Claude Code hooks.

That's it: new Claude Code sessions now show up on the MiniToo. To start the app at login, see [Starting at login](#starting-at-login).

### The menu bar window

The app lives in the menu bar; it has no Dock icon. Its window looks like macOS's own Wi-Fi menu.

<img src="docs/screenshots/menu-bar-window.png" width="320" alt="The menu bar window: the connected MiniToo, three sessions, the Claude Code hooks switch, and the Refresh, Clear and Quit commands">

It shows:

- **MiniToo:** when connected, the battery level (the same number as in the Bluetooth menu; it turns red at 20% and below) and when the screen was last updated. Otherwise connecting or not connected, with the reason. The menu bar icon changes with it.
- **Sounds:** a short sound when a session is done ("Glass") or needs you ("Ping"). It plays on the MiniToo's own speaker, which macOS sees as a Bluetooth audio output, so your normal sound output stays the same. It plays just after the new screen is sent, because a sound and an image at the same time can break the transfer. If the MiniToo isn't an audio output, the sound plays on the Mac. The idle reminder Claude sends a while after it finished doesn't play a sound. Turn it off with the switch, or set how loud it plays with the slider below it; letting go of the slider plays the sound at the new volume.
- **Sessions:** the sessions on the screen, in the same order. Hover over a session and click ⓧ (or right-click it) to take it off the screen.
- **Claude Code → Hooks:** whether the Claude Code hooks are installed. Turning the switch on installs them (or updates them for this copy of the app); turning it off removes them.
- **Refresh Screen:** sends the screen again right away, and reconnects if needed. Handy when the MiniToo showed something else in between.
- **Clear All Sessions:** takes every session off the screen. A session that is still running comes back with its next event, for example when you send it a prompt.
- **Quit claude-minitoo:** stops the app. The screen then stays as it was.

Opening the app again while it runs shows this window too.

Why always go through the app instead of running `build/claude-minitoo` directly? macOS grants Bluetooth access per app. If you run the binary directly, macOS asks on behalf of Terminal or your editor instead. That fails, and macOS kills the process straight away. The `hook` command doesn't use Bluetooth, so the hooks can call the binary directly.

To pick a specific MiniToo instead of the first paired one, pass its address: `open ~/Applications/claude-minitoo.app --args watch --address B1:21:81:B1:F0:84`.

## Your Claude Code sessions on the screen

The MiniToo shows up to three sessions at once, each in its own bar. The bars are all the same height.

| One session | Three sessions |
| --- | --- |
| <img src="docs/screenshots/one-session.png" width="320" alt="One session waiting for you, with two empty bars below it"> | <img src="docs/screenshots/three-sessions.png" width="320" alt="Three sessions: one waiting for you, one working and one done"> |

Each bar shows:

- **On the left:** the repository name in bold, with the session name below it. In a worktree or a subfolder you still get the repository name.
- **The color:** what the session is doing (see the table below).
- **On the right:** a white icon.

| State | Color | Icon | When |
| --- | --- | --- | --- |
| Your turn | red | ⚠ | Claude is waiting for you, for example for a permission |
| Working | orange | ⟳ | Claude is busy |
| Done | green | ✓ | Claude has finished its reply |
| Ready | blue | none | the session has just started |
| Off | near-black | none | there are no sessions |

Sessions waiting for you come first, then the ones that are working, then the finished ones, then the new ones. Within the same state, the most recent one goes on top. With more than three sessions you see the first two, and the bottom bar tells you how many didn't fit, for example "+3 more sessions".

Good to know:

- The session name comes from the Claude Code transcript. If a session has no name yet, the bar only shows the repository name.
- A session disappears when you close it. It also disappears after 8 hours without activity, which covers the case where Claude Code crashed.
- A session only shows up once something happens in it. So a session that was already open appears the next time you do something in it.

The images above come from the design in Claude Design and are drawn at 3× the real screen size.

### Under the hood

- **Hooks:** Claude Code runs `claude-minitoo hook` on six events: SessionStart, UserPromptSubmit, PreToolUse, Notification, Stop and SessionEnd. The hook only writes a small file per session to `~/Library/Application Support/claude-minitoo/sessions/` and exits right away, so it doesn't slow Claude down.
- **Watcher:** the app keeps the Bluetooth connection open. When something changes, it waits 0.4 seconds for things to settle and then sends the new screen. Every 5 seconds it checks that the MiniToo is still there. If it's gone, the app retries every 10 seconds.

### What the hooks switch does

It adds this hook to each of the six events above in `~/.claude/settings.json`, with `"matcher": ".*"` for PreToolUse and Notification:

```json
{ "type": "command", "command": "/Users/<you>/Applications/claude-minitoo.app/Contents/MacOS/claude-minitoo hook", "timeout": 5 }
```

Your other settings and other tools' hooks stay as they are. Before writing, the app saves a copy of the old file as `settings.json.claude-minitoo-backup`. The file is written back with its keys sorted, so the order of the lines can change. Turning the switch off takes out only the claude-minitoo hooks. If you move the app, the window says the hooks are for an older copy; turn the switch on to update them.

### Starting at login

Use a LaunchAgent: `~/Library/LaunchAgents/io.github.joeykamsteeg.claude-minitoo.plist`. It runs `/usr/bin/open -W -g ~/Applications/claude-minitoo.app --args watch` with RunAtLoad on. Leave KeepAlive off, or the app comes back after you quit it. Load it with:

```bash
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/io.github.joeykamsteeg.claude-minitoo.plist
```

The app logs to `~/Library/Logs/claude-minitoo.log` when started this way (pass `--stdout` and `--stderr` to `open` in the LaunchAgent).

### Stopping

Click **Quit claude-minitoo** in the menu bar window. To stop it starting at login:

```bash
launchctl bootout gui/$(id -u)/io.github.joeykamsteeg.claude-minitoo
```

To turn it off completely, also turn off **Hooks** before you quit.

## Using it on another Mac

[Download](#download) the app there, or copy `claude-minitoo.app` over with AirDrop or a USB stick. Pair the MiniToo there and follow [Running it](#running-it) from step 2. No need to build anything.

If macOS blocks the app because it came from the internet or AirDrop, remove the quarantine flag:

```bash
xattr -dr com.apple.quarantine claude-minitoo.app
```

## Testing

```bash
./test.sh
```

Among other things, the tests check:

- that the packets for the MiniToo are built correctly, compared with captures from the Android app;
- that the JPEG is right (160×128, baseline);
- that hook events turn into the right state, with the right repository name;
- that sessions are stored correctly and end up on the screen in the right order;
- that installing and removing the hooks only touches claude-minitoo's own hooks.

You don't need a MiniToo to run them.

To render the screenshot of the menu bar window again, run `./screenshot.sh`.

## Making a release

1. Set the new version in `Support/Info.plist` (`CFBundleShortVersionString`) and commit it.
2. Run `./release.sh`. It runs the tests, builds the app and zips it as `build/claude-minitoo-<version>.zip`.
3. Tag the commit and publish the zip: `gh release create v<version> build/claude-minitoo-<version>.zip`

## Troubleshooting

- **"could not open the MiniToo's RFCOMM channel":** turn the MiniToo on, keep it close and disconnect your phone. The app drops the Mac's audio connection to the MiniToo once by itself and tries again.
- **"did not confirm":** check the screen. The image often arrives fine anyway.
- **Seeing what the MiniToo sends back:** start the app with `MINITOO_DEBUG=1`, for example `open -W --env MINITOO_DEBUG=1 --stdout /dev/tty --stderr /dev/tty build/claude-minitoo.app`.
- **The MiniToo reboots or the screen goes black:** the image was in the wrong format. If the MiniToo stops responding, turn it off and on again.
- **The app quits right away without a message (exit 134):** you ran `claude-minitoo watch` directly. Use the app instead (see [Running it](#running-it)).
