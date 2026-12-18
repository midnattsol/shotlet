#!/usr/bin/env bash
# Package the two Linux builds from the repository root on x86_64.
set -euo pipefail
version=${1:?expected a release version}
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
out="$PWD/dist"
mkdir -p "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
id=io.github.midnattsol.Shotlet
native=zig-out/release/x86_64-linux-gnu.2.31/bin/shotlet
[[ $("$native" --version) == "shotlet $version" ]]

for cpu in x86_64 aarch64; do
    if [[ $cpu == x86_64 ]]; then deb=amd64; arch=x86_64; else deb=arm64; arch=arm64; fi
    bin="zig-out/release/$cpu-linux-gnu.2.31/bin/shotlet"
    name="shotlet-v$version-linux-$arch"
    tools/package.sh "$work/$name" "$bin"
    tar -C "$work" --owner=0 --group=0 -czf "$out/$name.tar.gz" "$name"

    root="$work/$cpu"
    share="$root/usr/share"
    install -Dm755 "$bin" "$root/usr/bin/shotlet"
    install -Dm644 LICENSE "$share/doc/shotlet/copyright"
    install -Dm644 "$id.desktop" "$share/applications/$id.desktop"
    sed -i 's|^Exec=shotlet|Exec=/usr/bin/shotlet|' "$share/applications/$id.desktop"
    install -Dm644 assets/icon.svg "$share/icons/hicolor/scalable/apps/$id.svg"
    install -Dm644 assets/icon-symbolic.svg "$share/icons/hicolor/symbolic/apps/$id-symbolic.svg"
    mkdir -p "$share"/{man/man1,bash-completion/completions,zsh/site-functions,fish/vendor_completions.d}
    "$native" man-page | gzip -n >"$share/man/man1/shotlet.1.gz"
    "$native" completions bash >"$share/bash-completion/completions/shotlet"
    "$native" completions zsh >"$share/zsh/site-functions/_shotlet"
    "$native" completions fish >"$share/fish/vendor_completions.d/shotlet.fish"

    rpmbuild -bb --target "$cpu" --define "_topdir $work/rpm-$cpu" \
        --define "payload $root" --define "shotlet_version $version" tools/release/shotlet.spec
    cp "$work/rpm-$cpu/RPMS/$cpu/shotlet-$version-1.$cpu.rpm" "$out/$name.rpm"
    mkdir "$root/DEBIAN"
    cat >"$root/DEBIAN/control" <<CONTROL
Package: shotlet
Version: $version
Architecture: $deb
Maintainer: Shotlet <midnattsol@users.noreply.github.com>
Section: graphics
Priority: optional
Depends: libc6 (>= 2.31)
Recommends: xdg-desktop-portal
Homepage: https://github.com/midnattsol/shotlet
Description: Wayland screenshot, annotation and recording utility
CONTROL
    dpkg-deb --root-owner-group --build "$root" "$out/$name.deb"
    [[ $(dpkg-deb -f "$out/$name.deb" Architecture) == "$deb" ]]
    [[ $(rpm -qp --qf '%{ARCH}' "$out/$name.rpm") == "$cpu" ]]
    rpm -qpl "$out/$name.rpm" | grep -Fx "/usr/share/applications/$id.desktop"
    dpkg-deb -x "$out/$name.deb" "$work/test-$cpu"
    cmp "$bin" "$work/test-$cpu/usr/bin/shotlet"
done
