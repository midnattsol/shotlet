<p align="center"><img src="assets/icon.svg" width="112" alt=""></p>

# Shotlet

A fast screenshot tool for **Linux on Wayland**: capture, annotate, copy.

- **Capture** an area, a window, a screen, everything, or a page that scrolls
- **Annotate**: arrows, shapes, text, blur, redaction, counters, a magnifier
- **Record** the screen to MP4 or GIF
- **Keep going**: a floating thumbnail, pinned captures, recent captures, text
  recognition, a colour picker

Built for GNOME first, and it works on KDE Plasma, Sway, Hyprland and any
compositor with the standard portals.

The experimental [Windows and macOS builds](docs/PLATFORM.md#capture-preview)
share the editor, settings pages, history grid, scroll stitching and video
timing with Linux. They include native capture menus and global shortcuts.
See the [platform table](docs/PLATFORM.md#desktop-features) for device
requirements and differences between desktops.

## Downloads

Choose a package from [GitHub Releases](https://github.com/midnattsol/shotlet/releases).
Each release includes SHA256SUMS for the installers and archives.

| Platform | Install | Remove |
| --- | --- | --- |
| Linux x86_64 or ARM64 | Install the matching DEB or RPM with your package manager, or extract the tarball and run `./install.sh` | Remove the package or run `./uninstall.sh` from the tarball |
| Windows x64 (preview) | Run Setup and open Shotlet in Start to show the tray icon | Uninstall Shotlet from Installed apps |
| macOS Intel or Apple Silicon (preview) | Open the DMG, drag Shotlet to Applications and launch it for the menu bar | Quit Shotlet and move the app to Trash |

Windows Setup and the first macOS launch offer an optional
[Print Screen shortcut](docs/PLATFORM.md#print-screen). For long pages,
choose **Scrolling capture** from the menu and select the area to preview.

The Windows installer has no publisher signature. The macOS application has
an ad hoc signature and is not notarized. The OS may block these preview
builds. Recording MP4 requires FFmpeg. For audio, permissions and device
selection, see [platform support](docs/PLATFORM.md#timed-capture).

## Build and install on Linux

Needs Zig 0.17 to build, and a Wayland session with xdg-desktop-portal.

```sh
zig build -Doptimize=safe
./install.sh --gnome-extension --autostart
```

Everything goes into `~/.local`; nothing needs root. Off GNOME, leave out
`--gnome-extension`; leave out `--autostart` for no tray icon. On GNOME, log
out and back in once. `./uninstall.sh` removes it all and keeps your settings.

Recording MP4 and reading text use `ffmpeg` and Tesseract when they are
installed ([the full list](docs/GUIDE.md#optional-programs)).

## Use

| | Command | Key (GNOME) |
| --- | --- | --- |
| Area | `shotlet` | `Print` |
| Window | `shotlet window` | `Super+Print` |
| Screen | `shotlet fullscreen` | `Ctrl+Print` |
| Scrolling page | `shotlet scroll` | `Ctrl+Super+Print` |
| Recording | `shotlet record` | `Shift+Super+R` |

In the editor: `Enter` copies and closes, `Ctrl+S` saves, `Esc` quits.
`shotlet --help` lists the rest.

## More

- [Guide](docs/GUIDE.md): every mode, tool, shortcut and setting
- [Contributing](docs/CONTRIBUTING.md): how the code is laid out, and the tests
- [Platform layer](docs/PLATFORM.md): what a port has to provide

What the GNOME extension may and may not do is in
[the guide](docs/GUIDE.md#gnome).

## License

GPL-3.0: see [LICENSE](LICENSE).
