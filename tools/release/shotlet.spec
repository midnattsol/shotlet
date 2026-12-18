Name: shotlet
Version: %{shotlet_version}
Release: 1
Summary: Wayland screenshot, annotation and recording utility
License: GPL-3.0-only
URL: https://github.com/midnattsol/shotlet
Requires: glibc >= 2.31
Recommends: xdg-desktop-portal

# Keep the cross-compiled binary intact on the packaging host.
%global debug_package %{nil}
%global __os_install_post %{nil}
%global _build_id_links none

%description
Take screenshots, annotate images and record the screen on Wayland.

%install
mkdir -p "%{buildroot}"
cp -a "%{payload}/usr" "%{buildroot}/"

%files
/usr/bin/shotlet
/usr/share/doc/shotlet
/usr/share/applications/io.github.midnattsol.Shotlet.desktop
/usr/share/icons/hicolor/*/apps/io.github.midnattsol.Shotlet*.svg
/usr/share/man/man1/shotlet.1.gz
/usr/share/bash-completion/completions/shotlet
/usr/share/fish/vendor_completions.d/shotlet.fish
/usr/share/zsh/site-functions/_shotlet
