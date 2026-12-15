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

## Building

You need macOS 13 or later and the Xcode Command Line Tools (`xcode-select --install`).

```bash
./build.sh
```

This builds `build/claude-minitoo.app`, a universal app for Apple silicon and Intel Macs.

## Running it

1. Pair the MiniToo in **System Settings → Bluetooth**. If the Divoom app is open on your phone, disconnect your phone first.
2. Install the app, the hooks and the watcher (see [Installing](#installing)).

You can also just double-click **claude-minitoo.app**: without arguments it starts the watcher. The first time, macOS asks whether claude-minitoo may use Bluetooth. Click **Allow**.

Why always go through the app instead of running `build/claude-minitoo` directly? macOS grants Bluetooth access per app. If you run the binary directly, macOS asks on behalf of Terminal or your editor instead. That fails, and macOS kills the process straight away. The `hook` command doesn't use Bluetooth, so the hooks can call the binary directly.

To pick a specific MiniToo instead of the first paired one, pass its address: `--args watch --address B1:21:81:B1:F0:84`.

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
| Working | orange | hammer | Claude is busy |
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
- **Watcher:** `claude-minitoo watch` keeps the Bluetooth connection open. When something changes, it waits 0.4 seconds for things to settle and then sends the new screen. If the MiniToo goes away, it retries every 10 seconds.

### Installing

1. Copy the app: `cp -R build/claude-minitoo.app ~/Applications/`
2. In `~/.claude/settings.json`, add this hook to each of the six events above. For PreToolUse and Notification, also set `"matcher": ".*"`.

   ```json
   { "type": "command", "command": "/Users/<you>/Applications/claude-minitoo.app/Contents/MacOS/claude-minitoo hook", "timeout": 5 }
   ```

3. Start the watcher at login with a LaunchAgent: `~/Library/LaunchAgents/io.github.joeykamsteeg.claude-minitoo.plist`. It runs `open -W -g ~/Applications/claude-minitoo.app --args watch`, with RunAtLoad and KeepAlive on. Load it with:

   ```bash
   launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/io.github.joeykamsteeg.claude-minitoo.plist
   ```

The watcher logs to `~/Library/Logs/claude-minitoo.log`.

### Stopping

```bash
launchctl bootout gui/$(id -u)/io.github.joeykamsteeg.claude-minitoo
```

To turn it off completely, also remove the six `claude-minitoo hook` entries from `~/.claude/settings.json`.

## Using it on another Mac

Copy `claude-minitoo.app` to the other Mac, for example with AirDrop or a USB stick. Pair the MiniToo there and follow [Installing](#installing) from step 2. No need to build anything.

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
- that sessions are stored correctly and end up on the screen in the right order.

You don't need a MiniToo to run them.

## Troubleshooting

- **"could not open the MiniToo's RFCOMM channel":** turn the MiniToo on, keep it close and disconnect your phone. The app drops the Mac's audio connection to the MiniToo once by itself and tries again.
- **"did not confirm":** check the screen. The image often arrives fine anyway.
- **Seeing what the MiniToo sends back:** start the app with `MINITOO_DEBUG=1`, for example `open -W --env MINITOO_DEBUG=1 --stdout /dev/tty --stderr /dev/tty build/claude-minitoo.app`.
- **The MiniToo reboots or the screen goes black:** the image was in the wrong format. If the MiniToo stops responding, turn it off and on again.
- **The app quits right away without a message (exit 134):** you ran `claude-minitoo watch` directly. Use the app instead (see [Running it](#running-it)).
