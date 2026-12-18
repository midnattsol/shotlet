# Platform layer

The full desktop application runs on Linux. Windows and macOS have a
preview with native windows and the same editor, renderer and document model.

## Capture preview

With Zig 0.17, run `zig build -Doptimize=safe` on Windows or macOS.
The executable is `zig-out/bin/shotlet.exe` on Windows and
`zig-out/bin/shotlet` on macOS. Run it from that directory or put it
on your PATH.

```sh
shotlet
shotlet daemon
shotlet settings --open
shotlet history --browse
shotlet window --edit
shotlet screens --out desktop.png
shotlet area --out region.png
shotlet edit input.png --out annotated.png --history
shotlet history
shotlet pin annotated.png
shotlet text
shotlet scroll --region 20,30,640,480 --seconds 8 --edit
shotlet record --select --gif --seconds 5 --out demo.gif
shotlet record --region 20,30,640,480 --seconds 10 --out demo.mp4
shotlet shot --edit --out annotated-screen.png
shotlet shot --out screen.png
shotlet shot --sel 20,30,640,480 --out region.png
shotlet shot --from screen.png --sel 20,30,640,480 --out crop.png
```

Running without arguments captures the primary display and opens a window.
Use `edit FILE` to annotate a PNG without accessing the screen. The `shot`
command saves directly unless you pass `--edit`. With `--sel`, the initial
crop uses physical pixels from the top left. The rectangle must overlap the
image. Existing files are never replaced. Without `--out`, Shotlet uses
`shotlet.png`, then `shotlet-1.png` and so on in the current directory.

### Desktop features

| Feature | Linux | Windows | macOS |
| --- | --- | --- | --- |
| Capture a display or select an area | Wayland | GDI, primary display | System screenshot tool, primary display |
| Editor, annotation, undo and export | Shared | Shared | Shared |
| Clipboard, Save As, floating pin | Wayland and portals | Win32 | AppKit |
| Text recognition and sensitive data detection | Tesseract | Optional Tesseract | Optional Tesseract |
| Window picker | Compositor dependent | Native menu, visible rectangle | System window selector |
| All displays in one image | Desktop dependent | GDI virtual desktop | CoreGraphics |
| Scroll capture | Manual or automatic, desktop dependent | Manual or wheel events | Manual or wheel events with Accessibility |
| Recording | GIF and MP4, desktop controls | GIF and MP4, menu and CLI controls | GIF and MP4, menu and CLI controls |
| MP4 audio | Desktop audio sources | DirectShow devices | AVFoundation devices |
| History | Grid, OCR search and documents | Same grid, opt-in documents | Same grid, opt-in documents |
| Preferences | Full Linux settings | Shared editor, history, shortcuts and recording pages | Same as Windows |
| Menu and global shortcuts | Desktop dependent | Notification area, Ctrl+Shift | Menu bar, Command+Shift |

Run `shotlet daemon` to keep the menu available. A selects an area,
W chooses a window and F captures the primary display when pressed with
the modifiers above. Use `--no-shortcuts` for the menu alone. Check
`shotlet settings` for available preferences. For example, run
`shotlet settings --set default_thickness=6` to change the stroke width.

### Print Screen

On Windows, Setup asks whether Print Screen should select an area with
Shotlet. Accepting starts the tray app at sign-in and disables Windows
screen snipping on that key for the current user. Quit Shotlet before
reinstalling to change the choice. Uninstall restores the previous setting
if it is still off. If registration fails, release the competing binding in
Accessibility > Keyboard or in the app using it, then retry. Windows may
need a sign-out and sign-in.

On macOS, move Shotlet to Applications and open it. The first launch
offers Command-Shift-4 and F13 (on external keyboards that send F13 for
Print Screen) and login startup. Use **Screenshot shortcuts** in the menu
bar to change your choice. If macOS owns the shortcut, release it under
System Settings > Keyboard > Keyboard Shortcuts > Screenshots and reopen
Shotlet. Shotlet does not modify Apple's shortcuts. Re-enable them there
if you turn off Shotlet's binding. Login startup may require approval in
System Settings > General > Login Items.

The shortcuts are active while the tray or menu bar app runs. The CLI
command `shotlet daemon --print-screen` requests them for one session.

### Capture limits

On Windows keep the selected window visible. Other windows covering it
can appear in the capture. The two preview ports record and scroll on
the primary display. Their menu and CLI provide recording controls.
The Linux interactive recording overlay and shell integrations are
specific to the Linux desktop.

The table describes code paths. A cross-build does not verify permissions,
native input, screen contents or frame rate on a particular desktop.

### Window controls

Use the editor toolbar or its Help menu. Ctrl+S saves, Ctrl+Shift+S chooses
a new path, Enter copies, Ctrl+P pins the export and Esc cancels. On macOS
Command also works as Ctrl. A pin stays above other windows until closed.
The editor scales its preview and exports at the original resolution.

Add `--history` to a PNG save to keep the export and a thumbnail.
Enable history in Settings to also keep copied images. Run
`shotlet history` for IDs, then `shotlet history ID` to reopen a capture.
For editable annotations, use `shotlet edit input.png --editable-history`
or `shotlet area --editable-history`. **This option keeps original pixels,
including material hidden by redactions and a margin for image effects.**
Ordinary history stores the flattened export. Saving a reopened capture
creates a separate export. Enable editable history again to keep a new
editable version.
Files live under `%LOCALAPPDATA%/shotlet/history` or
`~/Library/Application Support/shotlet/history` with the shared retention
limits. Text capture needs Tesseract and language data. Library lookup
checks the standard Tesseract-OCR folder under Program Files on Windows
and Homebrew library directories on macOS.

### Timed capture

Scroll down gradually during `scroll`, keeping part of each view in the
next one. Use `--region X,Y,W,H` in physical pixels to avoid fixed panels.
For either scrolling or recording, use `--select` to choose a region in a
frozen preview. Drag to select and release to start, or press Escape to
cancel. The same actions are available from the desktop menu.

Choose **Scrolling capture** from the menu for automatic scrolling, or
**Scrolling capture (manual)** to use your own wheel or trackpad. Leave
room beside the selection for the preview. It shows the stitched image
and height. Choose Finish to edit the result or Cancel to discard it.
If you see a warning about overlap, scroll back a little to reconnect
the next frame. Continue switches to manual scrolling.

Use `scroll --select --auto --edit` for the same flow from a terminal, or
add `--preview` to a fixed `--region`. Keep the pointer inside the region
and release modifier keys. Automatic scrolling on macOS needs Accessibility
permission. Without it the preview switches to manual scrolling.

The interactive preview has no default timeout. Add `--seconds` to set one.
Timed scrolling without a preview and recording default to five seconds.
Scrolling defaults to 16 samples per second with the panel and 12 without. Recording uses the frame rate in
Settings. GIF uses the built-in encoder. MP4 requires FFmpeg with libx264
on PATH. Use a second terminal or the menu to control a recording.

```sh
shotlet record --mp4 --seconds 600 --out demo.mp4
shotlet record --pause
shotlet record --status
shotlet record --resume
shotlet record --stop
```

Use `record --discard` to cancel. Recording is silent unless you request
audio. Use `--mic-device NAME` with a DirectShow device name on Windows
or an AVFoundation audio index on macOS. On macOS, `--mic` selects the
default input. System audio requires a configured loopback input.
Pass its name or index with `--loopback-device`. Both inputs can be mixed.
FFmpeg must support the relevant input driver and AAC. Allow microphone
access for the recording process. With audio, temporary segments live
under the user's Shotlet state directory until completion or cancellation.

Windows reuses a GDI bitmap. macOS reads successive frames through
CoreGraphics. Check Screen Recording permission for the launching app
if macOS denies access. These commands require an interactive desktop.

Cross-build into separate directories to preserve the Linux executable.

```sh
zig build -Dtarget=x86_64-windows -Doptimize=safe -p zig-out/ports/x86_64-windows
zig build -Dtarget=aarch64-macos -Doptimize=safe -p zig-out/ports/aarch64-macos
zig build -Dtarget=x86_64-macos -Doptimize=safe -p zig-out/ports/x86_64-macos
```

## The rule

```
src/platform/api.zig    the seam: picks the backend at compile time,
                        checks it against the contract, re-exports it
src/platform/api/       the seams' platform-neutral types (input events,
                        keys and buttons, floating-surface placement,
                        appearance, capture paths, recording frames...):
                        plain data the core defines
src/platform/stub/      the contract: every declaration the core may use,
                        with its type and no behaviour; compiled by
                        `zig build check-portable`, never shipped
src/capture_main.zig    shared command for the two capture previews
src/ui/capture_editor.zig routes native events to ui/editor.zig
src/platform/host/      shared windows, menus, recording, preferences and history
src/platform/windows/   GDI capture and Win32 event loop
src/platform/macos/     screencapture, CoreGraphics and AppKit event loop
src/platform/linux/     the Linux backend: everything that speaks Wayland,
                        D-Bus, the portals, PipeWire, GNOME Shell, KWin,
                        wlroots or raw syscalls (the only place
                        std.os.linux may appear)
src/geom.zig, uri.zig   neutral (std only), shared by both sides: points,
                        rectangles, monitors and the logical/image pixel
                        conversions; file:// URIs
everything else         the portable core
```

The core imports `platform/api.zig` (and `platform/api/*.zig` for types),
never a file under `platform/linux/`, never `std.os.linux`, never the raw
`api.backend`. Two build steps hold the line, both run by `zig build test`:

- `zig build check-layers` (tools/check-layers.sh) fails on any of those
  outside `src/platform/linux`, and on code there (not comments) that
  names Wayland or D-Bus, X keysyms or evdev codes (`KEY_*`, `BTN_*`),
  or holds a GTK accelerator (`<Super>`). It also checks that only the capture
  API imports the Windows and macOS implementations from outside their directories. The e2e drivers' module root
  (`src/e2e_module.zig`, Linux tooling) is the one file that takes the Linux
  plumbing, through `api.backend.native`. The other direction is not
  checked: the backend still imports a few core files for their types
  and helpers (`app/env.zig`, `app/config.zig`, `app/capture.zig`,
  `cli/out.zig`...).
- `zig build check-portable` analyzes both capture ports and the complete
  desktop program against its stub contract on Windows x64 and macOS arm64.
  It runs the shared capture command on the host with a generated transparent
  PNG. Tests cover cropping, history privacy, settings persistence, conflicting
  controls, cleanup and overwrite protection.
- `zig build check-host` replays synthetic editor input and frames on the
  host without opening windows. It checks export, undo/redo, a 2x selection,
  editable documents, pins, manual and automatic stitching and GIF output.
  With FFmpeg and FFprobe it checks MP4 duration and, on Linux, H.264 and
  AAC tracks from a synthetic microphone.

CI builds the preview and runs the same file-based test on Windows and
macOS. It also runs `zig test src/portable_tests.zig` for geometry, scaling,
shortcuts, PNG encoding and decoding, recording timing and local file URIs.
Real screen access and permission prompts need interactive testing.

## Backend selection

- **Compile time, by OS.** The desktop program uses `src/platform/api.zig`
  to select the Linux backend. Only the portability check selects the stub.
  Windows and macOS builds use `src/capture_main.zig` and reach their
  capture implementation through `src/platform/api/capture.zig`. They
  reuse the desktop command parser, selection gestures, document history,
  shape painter, geometry and PNG codec. The platform window provides its
  available size, translates native events to shared keys and coordinates,
  and displays the editor buffer. Keep tool behaviour in the shared editor.
- **Plain declarations, no vtables.** A backend is a struct of
  declarations; the core calls them directly, so drawing, input and the
  event loop cost what they did when they called Wayland directly.
  Backend types (`Window`, `desktop.Bus`, `record.Stream`...) are
  used by value or pointer like any struct.
- **The contract is checked.** `api/contract.zig` asserts at compile time
  that the full desktop backend has every declaration the stub has, and every type
  there has the stub type's declarations and fields (a missing one is
  `platform contract: backend.window.Window.flush is missing from the
  backend`). Every function's signature is compared too: the same
  parameters and the same return payload (the error set may differ).
  The types the core shares with the backend (`api/`, `src/geom.zig`,
  `app/`...) must be the very same type; the backend's own types
  (`Window`, `desktop.Bus`...) are matched by name. The stub is the
  contract written down; check-portable proves the core uses nothing
  beyond it. The native window builds use `checkHosted` for the subset of
  services used by the shared editor.
- **Run time, among Linux desktops: inside the backend**, as before. The
  GNOME Shell extension when it runs, the compositor directly (KWin's
  ScreenShot2, wlroots screencopy), then the ScreenCast portal over
  PipeWire, then the Screenshot portal; libpipewire, libxkbcommon,
  fontconfig, Tesseract and the video libraries are opened when present.
  Ordinary `if`s on detected capabilities, in `linux/capture.zig`,
  `linux/record.zig`, `linux/shell.zig`.

## The seams

Each is `api.<name>`; the stub file of the same name lists it in full.

| Seam | The core gets | Linux |
| --- | --- | --- |
| `window` | `Window`: one surface or one per output (`open`, `openOutputs`, `openOnOutputAt`), back buffers and `present*`, events (`nextEvent*`, `pollTimeoutMs`, `pollFd`, `flush`), cursors (`setCursor` with a neutral `Cursor`: the compositor's own through cursor-shape-v1, else drawn lookalikes), input method (`setTextInput`, `preedit`), roles (move, maximize, minimize, the `maximized` and `tiled` states, input region and whether clicks pass outside it (`passesClicks`), geometry, title, floating-surface placement and keyboard), `parentHandle` for dialogs, `keyName`; clipboard (`setClipboard*`, `claimClipboardSource`, `serveClipboard`, `clipboardText`, `clipboardAccepted`) and drag and drop (`startDrag`, `accept_mimes`/`dropped`); `Surface`, `Output`. Types in `api/window.zig` and `api/keys.zig`: a key as `KeyCode` (the physical key) + the layout's character + UTF-8, `Button` | `linux/window/` on the raw Wayland client, `linux/keyboard/` (libxkbcommon; `evdev.zig` and `keysymChar` translate) |
| `desktop` | `Addresses` (where the session's services are, opaque: `Env.session`, `tag()`) and `addresses`, `Bus` (`connect`, `connectBrief`, `identify`), appearance (`readAppearance`, `watchAppearance`, `pump`), file dialogs (`askSavePath`, `chooseFolder`, `dialogChoice`), `notify`, `revealFile`, `pollFd`/`hasPending`, the tray `daemon` | D-Bus session bus, Settings/FileChooser portals, Notifications, FileManager1, StatusNotifierItem |
| `shell` | the shell integration: `applies`, `active`, `activeNow`, `state`, `words` (how Settings names it), `install`, `captureInfo`, `note`, `requestCapture`, `loadHanded`, `finishPendingSetup`, `runCli`, the capture modes' global shortcuts by name, in `app/accel.zig`'s notation (`shortcutStore`, `getShortcut`, `setShortcut`, `setTimerSeconds`) | the Shotlet GNOME Shell extension (`linux/gnome/`; GTK's accelerators in `gnome/gtk_accel.zig`) |
| `capture` | `screens` (every monitor frozen, asking where needed), `warmup`, `windows`/`canCaptureWindow`/`captureWindow`, `ScrollSource`/`openScroll`/`scrollSupport` (whether a scrolling capture can run, asked before the region is picked), the capture `Path` (`remember`, `lastPath`), `resetPermissions`/`resetSummary`, `permissionsCli` | `linux/capture/` (direct, ScreenCast + PipeWire, Screenshot portal, first-run window, permission store), `linux/kde/`, `linux/wlroots/` |
| `record` | `open` a `Source` for an area (its `Stream`: `addVideo`, `addAudio`, `failed`, `videoFrames`, `close`), `shellHasControls`, `pickInShell`, `watchStop`, `pollStop`; frame types in `api/record.zig` | the extension's recorder or a ScreenCast session, PipeWire streams |
| `sys` | clocks, sleep, futex, randomness, files, directories, descriptors, pipes, `poll`, local sockets, mapped files, `isTerminal`, `processId` (POSIX-shaped: a port maps handles onto small integers) | raw syscalls (`linux/sys/`) |
| `proc` | programs with pipes (`spawn`, `output`, `which`), Shotlet itself detached (`spawnSelf`), `processEnv`, `hwEncodeDevices` | fork/exec, `/proc/self/exe`, VA-API render nodes |
| `libs` | optional libraries by base name and version (`open`, `Lib.lookup`; the core binds them through `src/optlib.zig`) | `lib<name>.so.<v>` with `std.DynLib` |
| `fonts` | `Db`: the UI faces and a face for a codepoint | fontconfig, else the XDG font directories |
| `ocr` | `available`, `recognize`, `recognizeTsv` | Tesseract (`src/ocr/tesseract.zig`, portable code over `libs`) |
| `devtools` | `shotlet test-window` and friends | Wayland/portal/PipeWire probes |

The core keeps: the editor, the document model and annotations, gfx
(rendering, text shaping, codecs), the encoders (GIF; MP4 through libav
or the ffmpeg program, which go through `libs` and `proc`), OCR
post-processing and search, redaction, history, config, the command
table, the quick-access, history, pin, settings and recording UIs,
scroll stitching, the recording engine (timeline, frames, sound mixing),
and the capture flow around them (`app/shot.zig` asks the shell, then
`capture.screens`).

What the core says in its own terms, and each backend translates:

- **Keys.** `api/keys.zig`'s `KeyCode` names a physical key by its place
  on a US keyboard (`.q` is the key left of W on any layout); a key event
  also carries `char`, the character it stands for in the active layout
  (Shift and Caps Lock applied, not Ctrl), and the text it types. Letter
  shortcuts that follow the layout (Settings' Q, the scrolling capture's
  C, global shortcuts) use `char`; the editor's binds and the mode
  strip's letters use the physical key. Linux maps evdev codes in
  `linux/keyboard/evdev.zig` and keysyms in `keysymChar`.
- **Shortcuts.** `app/accel.zig`: "Shift+Super+S" (modifiers Ctrl, Shift,
  Alt, Super, then `KeyCode.name`). The shell seam takes and gives that
  notation; GNOME's settings keep GTK's ("<Shift><Super>s"), converted in
  `linux/gnome/gtk_accel.zig`. The editor's binds are written as
  `shortcut_<action>=Ctrl+F`.
- **The session.** `Env.session` is the backend's `desktop.Addresses`
  (Linux: the D-Bus session bus and the Wayland display), handed back
  through `Env` (`Window.init(gpa, env)`); per-session sockets use its
  `tag()`.
- **The integration's name.** `shell.words()`: what Settings calls the
  integration, what gets installed, the command that manages it, the
  desktop's screenshot key and where to bind a key to a command.

Still Linux-flavoured in the core: the `gnome-integration` command and
its help (`cli/cmds_more.zig`, dispatched to `shell.runCli`), and a few
messages outside the Settings window (the thumbnail's hint, the
recording picker's tooltips, log lines) that name GNOME.

## Where things moved

| Before | After |
| --- | --- |
| `platform/{wayland,dbus,portal,pw,pwstream,permstore,sys}*`, `portal_test.zig` | `platform/linux/` (same names) |
| `ui/window*`, `ui/keyboard*` | `platform/linux/window*`, `platform/linux/keyboard*` (types: `api/window.zig`) |
| `platform/ocr.zig` | `ocr/tesseract.zig` (+ `ocr/search.zig`; its loader is `src/optlib.zig`) |
| `ocr/spinlock.zig`, `record/sync.zig` | `src/sync.zig` |
| the Rect/Point copies in `record/region.zig`, `app/modes/geom.zig`, `ui/shapes/geometry.zig`, `gfx/effects/rect.zig`, `api/window.zig`; `app/capture.zig`'s `Monitor` | `src/geom.zig` |
| `gfx/fontdb.zig` | `platform/linux/fonts.zig` (types: `api/fonts.zig`) |
| `encode/proc.zig` | `platform/linux/proc.zig` |
| `app/gnome*`, `gnome_bundle.zig`, `gsettings.zig`, `shellcap.zig`, `modes/{shell_bus,gnome_keys}.zig`, `record/shellrec.zig` | `platform/linux/gnome/` |
| `app/direct_kwin.zig`, `app/winrects/kwin.zig` | `platform/linux/kde/{screenshot2,winrects}.zig` |
| `app/scroll/inject_wl.zig` | `platform/linux/wlroots/inject.zig` |
| `app/{direct*,first_run,winrects,capture_path,permissions}.zig`, `app/perms/`, `app/shot/screencast.zig`, `app/modes/window_direct.zig`, `app/scroll/source.zig` | `platform/linux/capture/` |
| `record/{portal_rec,source}.zig` | `platform/linux/record/` |
| `app/{tray*,daemon,filemanager}.zig`, `app/shot/dialog.zig`, the Settings portal half of `ui/theme.zig`, the bus address from `main.zig` | `platform/linux/desktop/` |
| `app/devtools.zig` | `platform/linux/devtools.zig` |

## Porting

Use `platform/host` for services shared by both native windows. Put system
calls in the corresponding platform directory. Keep editor commands and
rendering in the existing UI modules. Extend `checkHosted` as each service
lands and cover it in `check-host` or a native desktop test. The complete
desktop contract in `stub/backend.zig` also covers the daemon, shell,
multi-output capture, desktop settings and recording controls.
