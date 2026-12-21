# packages/daex.nix
#
# DAEX (also "ADE" — Agent Desktop) — an Electron desktop app from Arul Sharma
# that drives coding agents (Claude Agent SDK, Cursor, Droid, Copilot, Codex,
# opencode) against local projects, with a terminal, a TUI brain service, voice
# input and a bundled CLI.
#   upstream: https://daex.dev
#   releases: https://github.com/arul28/DAEX/releases (public; v1.2.150)
#
# Not in nixpkgs and not in numtide's llm-agents overlay.
#
# ── Where the file comes from ───────────────────────────────────────────────
#
# The AppImage is a GitHub release asset, named straight after the tag:
#
#   https://github.com/arul28/DAEX/releases/download/v${version}/DAEX-${version}-linux-x64.AppImage
#
# The same release carries release-manifest.json, latest-linux.yml and
# SHA256SUMS; the AppImage's sha256 is the one in SHA256SUMS and in the GitHub
# asset digest, and it matched the copy in ~/Downloads when this was written.
#
# ── Why this is not appimageTools.wrapType2 ─────────────────────────────────
#
# The same reason as packages/deepai-code.nix and packages/capy.nix: the app
# records where it lives and writes launch paths from that record.
#
#   * On Linux the app writes a desktop-app record (userData "desktop app
#     record" JSON) holding process.execPath, resourcesPath and appPath, and
#     later launches itself from it (relaunch, CLI, runtime).
#   * Its own CLI installer (`install-path.sh`) symlinks ~/.local/bin/ade and
#     ~/.local/bin/daex into resources/ade-cli/bin/ade. That wrapper resolves
#     its own directory and execs `$RESOURCES_DIR/../ade-desktop` with
#     ELECTRON_RUN_AS_NODE=1 to run cli.cjs — a path that has to mean something
#     after the process that installed it is gone.
#   * The agents it runs spawn terminals and CLIs; they need the user's real
#     PATH, not a sandbox's.
#
# Under bubblewrap every one of those paths is sandbox-only. So the payload is
# unpacked into the store, every ELF gets the nix loader and an RPATH naming
# the store, and the original `ade-desktop` wrapper is kept beside the binary
# so the CLI wrapper still finds it. The launcher below is a thin wrapper that
# keeps process.execPath a real path with any environment.
#
# ── The updater ────────────────────────────────────────────────────────────
#
# main.cjs computes `manualInstallOnly = app.isPackaged && platform === "linux"
# && !runningAppImagePath()`, where runningAppImagePath() is process.env.APPIMAGE.
# With it set, electron-updater downloads and replaces an AppImage; with it
# unset the app only checks the release feed by hand and links to the GitHub
# release. Auto-apply (`autoApplyEnabled = !manualInstallOnly && ...`) and the
# signed fast-layer OTA download are gated on the same flag. The launcher
# therefore does NOT export APPIMAGE — exporting it would make the app try to
# replace files under /nix/store. The app also has a signed-layer boot shim
# (bootShim.cjs); with no APPIMAGE it keeps loading the builtin layer from
# app.asar rather than downloading a replacement into ~/.daex.
#
# ── Native pieces ───────────────────────────────────────────────────────────
#
# * node-pty: app.asar.unpacked/node_modules/node-pty/{build/Release/pty.node,
#   bin/linux-x64-149/node-pty.node}, dlopen'd by the Electron-as-Node backend.
#   Needs libstdc++.so.6 and libgcc_s.so.1 — nothing in the ELF headers names
#   libstdc++, so gcc.cc.lib is in runtimeDeps for that reason.
# * Other addons: crsqlite, koffi, sshcrypto, cpufeatures,
#   @cursor/sdk tree-sitter bindings — all need libstdc++.so.6 as well.
# * libsecret-1.so.0: for Electron's safeStorage / keyring backend.
# * libpulseaudio: libpulse.so.0 is dlopen'd by the voice/audio path.
# * resources/native/ade-desktop-driver and @cursor's rg are static-PIE
#   executables: they have a dynamic section but an EMPTY NEEDED list.
#   `patchelf --print-needed` succeeds on them with no output, and adding an
#   RPATH rewrites the image so it segfaults on start (seen on both). The
#   install loop therefore patches only ELFs that report at least one NEEDED
#   entry. transcribe-cli has no dynamic section and is skipped the same way.
#   All three run as shipped.
# * usr/lib carries libappindicator3, libindicator3, libnotify, libgconf-2,
#   libXss and libXtst. They are kept and patched like everything else; their
#   own dependencies (libdbusmenu-gtk3, libdbusmenu-glib, dbus-glib,
#   gdk-pixbuf) are in runtimeDeps.
# * The AppImage's Vulkan loader and software ICD are removed so the nix
#   vulkan-loader and the session's Mesa ICDs win, as in the two packages above.
#
# ── Bumping ────────────────────────────────────────────────────────────────
#
# Read the tag from https://github.com/arul28/DAEX/releases/latest, set
# `version`, and take the hash from SHA256SUMS / the release asset digest
# (`nix-prefetch-url` on the URL works too).
{
  lib,
  pkgs,
  fetchurl,
  patchelf,
  stdenvNoCC,
}:

let
  pname = "daex";
  version = "1.2.150";

  src = fetchurl {
    url = "https://github.com/arul28/DAEX/releases/download/v${version}/DAEX-${version}-linux-x64.AppImage";
    hash = "sha256-Vagl7Ogv1xjpztfGaBdzLNMHo9SD0XWUK+2WNCd9l6g=";
  };

  # Union of `readelf -d` NEEDED over every ELF in the payload, minus what the
  # payload ships itself (libffmpeg.so, usr/lib/*), plus the dlopen'd pieces
  # listed in the header (libsecret, libpulse, libffi, libstdc++). See there.
  runtimeDeps = with pkgs; [
    nss
    nspr
    cups
    dbus
    expat
    alsa-lib
    at-spi2-core
    at-spi2-atk
    atk
    gtk3
    gdk-pixbuf
    glib
    cairo
    pango
    fontconfig
    udev
    libx11
    libxcb
    libxcomposite
    libxdamage
    libxext
    libxfixes
    libxrandr
    libxrender
    libxcursor
    libxi
    libxkbcommon
    libxtst
    libnotify
    libGL
    libgbm
    libdrm
    vulkan-loader
    # libsecret-1.so.0, for Electron's safeStorage keyring backend.
    libsecret
    # libffi, if an addon dlopens it.
    libffi
    # libpulse.so.0, for the voice / audio path.
    libpulseaudio
    # Dependencies of the bundled usr/lib libraries (libappindicator3,
    # libnotify, libgconf-2): libdbusmenu-gtk3, libdbusmenu-glib, dbus-glib.
    dbus-glib
    libdbusmenu
    libdbusmenu-gtk3
    # libstdc++.so.6 for node-pty and the other native addons, plus libgcc_s.
    gcc.cc.lib
  ];

  libPath = lib.makeLibraryPath runtimeDeps;

  # The nix glibc loader, so binaries do not look for
  # /lib64/ld-linux-x86-64.so.2, which does not exist on NixOS.
  interp = "${pkgs.glibc}/lib/ld-linux-x86-64.so.2";

  # Shared objects and dlopen'd addons: $ORIGIN first so a bundled library
  # finds its siblings (libappindicator3 -> libindicator3, libXss -> libX11),
  # then the nix glibc and the store.
  addonRpath = "$ORIGIN:${pkgs.glibc}/lib:${libPath}";

  # The main executable and the electron helpers additionally want the
  # AppImage's own usr/lib as a last resort.
  exeRpath = "$ORIGIN:${pkgs.glibc}/lib:${libPath}:$ORIGIN/usr/lib";
in
stdenvNoCC.mkDerivation {
  inherit pname version src;

  nativeBuildInputs = [
    patchelf
  ];

  dontUnpack = true;

  # The fixup phase's `patchelf --shrink-rpath` cannot see libraries that are
  # only dlopen'd and would strip the RPATH entries that keep them working.
  # The RPATH is set explicitly below instead.
  dontPatchELF = true;

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/libexec/daex"
    cd "$out/libexec/daex"

    # Unpack the AppImage's squashfs payload. --appimage-extract needs no FUSE
    # and no mount: the runtime unpacks into ./squashfs-root.
    cp ${src} ./daex.appimage
    chmod +x ./daex.appimage
    ./daex.appimage --appimage-extract > /dev/null
    rm ./daex.appimage
    mv squashfs-root/* .
    mv squashfs-root/.[!.]* . 2> /dev/null || true
    rm -rf squashfs-root

    # Drop the bundled Vulkan loader + software ICD so the nix vulkan-loader
    # and the system Mesa ICDs are used instead.
    rm -f libvulkan.so.1 libvk_swiftshader.so vk_swiftshader_icd.json

    # Every ELF in the payload gets the nix loader (if it is an executable) and
    # an RPATH naming the store. Any RPATH the file already had is appended so
    # that $ORIGIN-relative lookups survive. Static binaries (transcribe-cli,
    # ade-desktop-driver) fail --print-needed and are left alone.
    while IFS= read -r -d "" elf; do
      needed="$(patchelf --print-needed "$elf" 2> /dev/null || true)"
      if [ -n "$needed" ]; then
        if patchelf --print-interpreter "$elf" 2> /dev/null | grep -q .; then
          patchelf --set-interpreter "${interp}" "$elf"
        fi
        oldrpath="$(patchelf --print-rpath "$elf" 2> /dev/null || true)"
        # Single quotes: the value starts with $ORIGIN, which the shell must
        # not expand into an empty string.
        newrpath='${addonRpath}'
        if [ -n "$oldrpath" ]; then
          newrpath="$newrpath:$oldrpath"
        fi
        patchelf --force-rpath --set-rpath "$newrpath" "$elf"
      fi
    done < <(find . -type f -print0)

    # The Electron binary is ade-desktop.bin; ade-desktop is upstream's shell
    # wrapper around it. The main executable and the helpers get the AppImage's
    # usr/lib as a last resort alongside the store.
    for exe in ade-desktop.bin chrome_crashpad_handler chrome-sandbox; do
      if [ -f "$exe" ]; then
        patchelf --force-rpath --set-rpath '${exeRpath}' "$exe"
      fi
    done

    # The upstream launcher and the bundled CLI wrappers start with
    # /usr/bin/env bash or sh, which does not exist on NixOS.
    patchShebangs ade-desktop AppRun resources/ade-cli

    mkdir -p "$out/bin"

    # The launcher. A thin script rather than a symlink because Electron
    # locates resources (app.asar, locales, *.pak) relative to the directory
    # the binary lives in. No APPIMAGE is exported: see the header for why the
    # app must not think it is an AppImage (the updater).
    # Named ade-desktop, not daex: upstream's own CLI installer puts `daex`
    # and `ade` in ~/.local/bin as the command-line entry point, and the GUI
    # entry point is ade-desktop everywhere else (the AppImage launcher, the
    # desktop class, /opt/ADE/ade-desktop in the .deb).
    cat > "$out/bin/ade-desktop" <<EOF
    #!/bin/sh
    # Chrome's setuid sandbox cannot be setuid here, and the store is
    # read-only. User namespaces are the fallback; upstream's AppRun probes for
    # them the same way.
    if ! unshare -Ur true 2> /dev/null; then
      exec "$out/libexec/daex/ade-desktop.bin" --no-sandbox "\$@"
    fi
    exec "$out/libexec/daex/ade-desktop.bin" "\$@"
    EOF
    chmod +x "$out/bin/ade-desktop"

    mkdir -p "$out/share/applications"
    cat > "$out/share/applications/ade-desktop.desktop" <<EOF
    [Desktop Entry]
    Name=DAEX
    Exec=$out/bin/ade-desktop %U
    Terminal=false
    Type=Application
    Icon=ade-desktop
    StartupWMClass=ade-desktop
    Comment=DAEX runs coding agents against your local projects.
    MimeType=text/plain;text/markdown;application/json;application/yaml;application/xml;text/html;text/css;text/javascript;text/x-python;text/x-rust;text/x-go;text/x-java;text/x-shellscript;text/csv;text/tab-separated-values;application/pdf;image/png;image/jpeg;image/gif;image/webp;image/svg+xml;audio/mpeg;audio/mp4;audio/wav;audio/flac;audio/ogg;video/mp4;video/quicktime;video/webm;application/msword;application/vnd.openxmlformats-officedocument.wordprocessingml.document;application/vnd.ms-powerpoint;application/vnd.openxmlformats-officedocument.presentationml.presentation;application/vnd.ms-excel;application/vnd.openxmlformats-officedocument.spreadsheetml.sheet;inode/directory;application/x-yaml;text/x-typescript;application/toml;x-scheme-handler/ade;x-scheme-handler/daex;
    Categories=Development;
    EOF

    mkdir -p "$out/share/icons"
    cp -r usr/share/icons/hicolor "$out/share/icons/hicolor"

    runHook postInstall
  '';

  meta = {
    description = "Desktop app that runs coding agents against local projects";
    homepage = "https://daex.dev";
    # Declared in the app's package.json; the release repository publishes no
    # source alongside the binaries. allowUnfree is set anyway in
    # ../modules/system/core.nix for the other binary packages.
    license = lib.licenses.agpl3Only;
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "ade-desktop";
  };
}
