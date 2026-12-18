#!/bin/sh
# Shared code reaches the desktop through the platform API. Linux e2e
# drivers alone use the backend directly. Run from the repository root.
set -eu

backend=src/platform/linux/
seam=src/platform/api.zig
tools_root=src/e2e_module.zig

# violations: "<file>: <what>" for every file outside the backend
violations() {
    find src -name '*.zig' -print0 | xargs -0 awk -v backend="$backend" -v seam="$seam" -v tools_root="$tools_root" '
        # the directory part of a path and a normalized join
        function dirname(p) { sub(/\/[^\/]*$/, "", p); return p }
        function join(dir, rel,    n, parts, out, i, k, stack) {
            n = split(dir "/" rel, parts, "/")
            k = 0
            for (i = 1; i <= n; i++) {
                if (parts[i] == "" || parts[i] == ".") continue
                if (parts[i] == "..") { if (k > 0) k--; continue }
                stack[++k] = parts[i]
            }
            out = stack[1]
            for (i = 2; i <= k; i++) out = out "/" stack[i]
            return out
        }
        {
            line = $0
            sub(/\/\/.*/, "", line)
            linux_file = index(FILENAME, backend) == 1
            if (!linux_file) {
                if (line ~ /std\.os\.linux/) print FILENAME ": std.os.linux"
                if (FILENAME != tools_root) {
                    low = tolower(line)
                    if (low ~ /wayland|dbus|d-bus/) print FILENAME ": names Wayland or D-Bus (the session is api.desktop.Addresses)"
                    if (low ~ /keysym|evdev/ || line ~ /(^|[^A-Za-z0-9_])(KEY|BTN)_[A-Z0-9]/) print FILENAME ": X keysyms or evdev codes (keys are api/keys.zig)"
                    if (low ~ /<(ctrl|control|shift|alt|super|primary|meta|hyper|mod[0-9])>/) print FILENAME ": a GTK accelerator (shortcuts are app/accel.zig)"
                }
                if (line ~ /(api\.zig"\)|api)\.backend([^A-Za-z_]|$)/ && FILENAME != tools_root && FILENAME != seam)
                    print FILENAME ": uses api.backend (the core goes through the seam)"
            }
            while (match(line, /@import\("[^"]+\.zig"\)/)) {
                rel = substr(line, RSTART + 9, RLENGTH - 11)
                line = substr(line, RSTART + RLENGTH)
                path = join(dirname(FILENAME), rel)
                if (path ~ /^src\/platform\/(windows|macos)\//) {
                    split(path, parts, "/")
                    local_dir = "src/platform/" parts[3] "/"
                    if (index(FILENAME, local_dir) != 1 && !(FILENAME == "src/platform/api/capture.zig" && path == local_dir "capture.zig"))
                        print FILENAME ": imports " path
                }
                if (!linux_file && index(path, backend) == 1 && !(FILENAME == seam && path == backend "backend.zig"))
                    print FILENAME ": imports " path
            }
        }'
}

found=$(violations)
if [ -n "$found" ]; then
    printf '%s\n' "$found" | sort -u >&2
    echo "check-layers: use the platform API (docs/PLATFORM.md)" >&2
    exit 1
fi
