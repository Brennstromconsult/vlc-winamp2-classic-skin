# Winamp2 Classic skin for VLC on macOS

VLC for macOS has no skins module, so it cannot load this skin's `.vlt` file. This folder holds a small
macOS app that draws the skin from the same images and `theme.xml`, and controls the running VLC.

It opens with VLC, closes with VLC, and hides VLC's own window, so it behaves like VLC's skin.

## What works

- Main window: transport buttons, seek bar, volume, time, scrolling title, kbps and kHz, shuffle, repeat.
- Small-bar mode: double-click the title bar or use the switch button.
- Equalizer window: on/off, preamp and ten bands, sent to VLC's own equalizer. The range is VLC's -20 to +20 dB.
- Playlist window: VLC's queue, double-click to play, ADD, REM, SEL (select all), shift-click and
  cmd-click, Delete, cmd+A. Files and folders can be dropped on it. It resizes from the bottom-right corner.
- The Winamp logo button shows VLC's own window. A video file brings that window back by itself.
- Top-left menu button: size 1x / 2x / 3x, always on top, about, quit skin only.
- Keys: Z previous, X play, C pause, V stop, B next, arrows seek and volume.

The X button quits VLC, as in the original skin.

## What does not

- No equalizer presets, and the MISC and LIST OPTS playlist buttons do nothing (as in the original theme).
- The skin's separate video window is not built; video plays in VLC's own window.
- Window positions of the equalizer and playlist are not remembered; they dock under the main window.

## Build

Needs the Xcode command line tools (`swiftc`, `iconutil`, `codesign`).

```bash
./build.sh install
```

This compiles `main.swift`, copies the skin images from `../src`, makes the icon from the skin's logo,
signs the app for local use and copies `VLC Winamp Skin.app` to `/Applications`.

The first time it runs, macOS asks whether the app may control VLC. Allow it.

## VLC settings

Playback, seek, volume and title go over AppleScript and need nothing. Shuffle, repeat, the playlist,
the equalizer and kbps/kHz use VLC's web interface, which has to be switched on. Opening the skin with
VLC uses a start-up script.

1. Quit VLC. It rewrites its settings file when it quits, so edits made while it runs are lost.
2. Copy the start-up script:

   ```bash
   mkdir -p ~/Library/Application\ Support/org.videolan.vlc/lua/intf && cp winamp_skin.lua ~/Library/Application\ Support/org.videolan.vlc/lua/intf/
   ```

3. In `~/Library/Preferences/org.videolan.vlc/vlcrc`, set these lines (remove the leading `#`):

   ```
   extraintf=http:luaintf
   lua-intf=winamp_skin
   http-host=127.0.0.1
   http-port=8097
   http-password=<a password of your own>
   ```

   `http-host=127.0.0.1` keeps the web interface reachable from this Mac only. The app reads the port
   and password from this file; nothing has to be entered in the app.
4. Start VLC. The skin opens with it.

Without step 3 the skin still works as a remote for play, seek and volume; the other controls stay off
and the title shows "VLC WEB INTERFACE IS OFF" when they are pressed.

## Files

- `main.swift`: the whole app.
- `Info.plist`: the app bundle's settings.
- `winamp_skin.lua`: VLC start-up script that opens the app.
- `build.sh`: build and install.

## Credits and licence

Skin by Christopher Conley, original by Baegus. The skin and this adaptation are under CC BY-NC 3.0,
see `../LICENSE`.
