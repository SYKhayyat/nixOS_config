# packages/capy.nix
#
# Capy — a desktop app for coding agents that run in the cloud, from
# Scrapybara. The local process is an Electron shell: a workspace UI, a tray
# icon, a device tunnel, and two helper binaries (a camera/mic pipeline and a
# FUSE mount for the cloud drive).
#   upstream: https://capy.ai/download
#
# Not in nixpkgs and not in numtide's llm-agents overlay.
#
# ── Where the file comes from ───────────────────────────────────────────────
#
# The download page links Linux builds as
#
#   https://capy.ai/download/linux/x64/appimage
#
# which answers 302 to the versioned object
#
#   https://downloads.capy.ai/stable/capy-${version}-x86_64.AppImage
#
# That is the URL pinned below: the redirect is not part of the identity, and
# the object name carries the version. The same directory has an
# electron-builder manifest naming the current version and both artefacts
# (AppImage and .deb):
#
#   https://downloads.capy.ai/stable/latest-linux.yml
#
# The .deb is the same app for Debian derivatives and is not worth a second
# derivation.
#
# ── Why this is not appimageTools.wrapType2 ─────────────────────────────────
#
# The same reason as packages/deepai-code.nix, and the same mechanism: the app
# writes launch paths for itself at runtime from `process.execPath` (or
# `process.env.APPIMAGE` when it is set), and the path it writes has to mean
# something outside a sandbox.
#
# On Linux, out/main/main.js registers the `capy://` URL handler (jy / X4):
# it writes a launcher under
#
#   $XDG_DATA_HOME/capy/protocols/capy/capy        (default ~/.local/share/...)
#
# and a desktop entry in $XDG_DATA_HOME/applications that runs that launcher.
# The launcher path is `process.env.APPIMAGE || process.execPath`. Under
# bubblewrap, process.execPath is a sandbox-only path, so the URL handler breaks
# after the sign-in round trip — and the agent's terminals and helper binaries
# would see the sandbox's PATH instead of the user's.
#
# So: no FHS, no bubblewrap. The payload is unpacked into the store and every
# ELF gets the nix loader and an RPATH naming the store. process.execPath is
# then a path that works from any directory, with any environment.
#
# ── The updater ────────────────────────────────────────────────────────────
#
# The app ships electron-updater configured against
# https://d1lfowv2t69uz0.cloudfront.net/stable/. That must not run here: an
# updater that replaces files under /nix/store either fails or leaves the
# generation and the store out of step.
#
# The app already has a switch for that. W4 in out/main/main.js classifies a
# Linux packaged launch: APPIMAGE set or resources/package-type present means a
# normal install; otherwise an AppRun next to the executable means
# "extracted-appimage", and anything else "unpacked". Either of the last two
# makes `externallyManaged` true, and ZWe then logs "Desktop updater disabled:
# whatever unpacked this install owns it" and never calls setFeedURL.
#
# The launcher below deliberately does NOT export APPIMAGE — the app would read
# it, treat the install as a movable AppImage, and re-enable the updater against
# a read-only store path. With no APPIMAGE, this tree is "extracted-appimage"
# (AppRun stays in the payload) and updates come from nix.
#
# ── Native pieces ───────────────────────────────────────────────────────────
#
# * node-pty: resources/node_modules/@lydell/node-pty-linux-x64/.../pty.node.
#   It is dlopen'd out of a Node backend that is the Electron binary
#   re-executed with ELECTRON_RUN_AS_NODE=1. It needs libstdc++.so.6, which no
#   ELF in the AppImage references, so gcc.cc.lib is a runtime dependency for
#   that reason alone (gcc.cc.lib also carries libgcc_s.so.1).
# * sharp: resources/node_modules/@img/sharp-linux-x64/.../sharp-linux-x64.node
#   needs libvips-cpp.so.8.18.7, which ships next to it in
#   @img/sharp-libvips-linux-x64/lib and is found through the addon's original
#   $ORIGIN-relative RPATH. The install loop below appends that original RPATH
#   instead of replacing it, so the relative lookup survives.
# * kappu-linux: resources/kappu-linux/kappu-linux (camera/mic pipeline).
#   Its headers name libpulse-simple.so.0 and libpulse.so.0, which the AppImage
#   does NOT ship — the AppImage expects the host to provide them. NixOS does
#   not provide them in a way the binary can see, so libpulseaudio is in
#   runtimeDeps.
# * drive-fuse: resources/drive-fuse/drive-fuse is statically linked; the
#   patchelf loop skips it (no .dynamic section) and it runs as shipped.
# * resources/usr/lib carries libappindicator3, libindicator3, libnotify,
#   libgconf-2, libXss and libXtst. They are kept and patched like everything
#   else; the dependencies they name that the AppImage does not carry
#   (libdbusmenu-gtk3, libdbusmenu, dbus-glib, libgdk_pixbuf) are in
#   runtimeDeps.
#
# The AppImage's own Vulkan stack (libvulkan.so.1, libvk_swiftshader.so,
# vk_swiftshader_icd.json) is removed for the same reason as in deepai-code:
# with $ORIGIN first in RPATH it would shadow the system Vulkan loader, and the
# bundled software rasterizer would win over the real driver. nix vulkan-loader
# takes its place and finds the system ICDs through the session's
# XDG_DATA_DIRS.
#
# ── Bumping ────────────────────────────────────────────────────────────────
#
# Read `version` (and the AppImage's sha512) from
# https://downloads.capy.ai/stable/latest-linux.yml, update `version` below,
# and replace the hash with `nix-prefetch-url <url>`, or with the SRI form of
# the sha256.
{
  lib,
  pkgs,
  fetchurl,
  patchelf,
  stdenvNoCC,
}:

let
  pname = "capy";
  version = "0.12.1";

  src = fetchurl {
    url = "https://downloads.capy.ai/stable/capy-${version}-x86_64.AppImage";
    hash = "sha256-gKDxaNtLmxn6H7ufA8SKiCTtJbqAtQghhGaH1Bi4YKU=";
  };

  # Libraries needed by the Electron binary, its helpers, the native addons
  # under resources/node_modules and the two bundled helpers. This is the union
  # of `patchelf --print-needed` over every ELF in the payload, minus what the
  # payload ships itself (libffmpeg.so, resources/kappu-linux/lib*.so,
  # resources/kappu-linux's libvips, and the libs in usr/lib), plus libpulse
  # for kappu-linux. See the header.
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
    # libffi, if ffi-rs is dlopen'd at runtime.
    libffi
    # libpulse-simple.so.0 / libpulse.so.0, for resources/kappu-linux.
    libpulseaudio
    # Dependencies of the bundled usr/lib libraries (libappindicator3,
    # libnotify, libgconf-2), which are kept and patched but not complete.
    dbus-glib
    libdbusmenu
    libdbusmenu-gtk3
    # libstdc++.so.6 for node-pty and sharp, plus libgcc_s.so.1.
    gcc.cc.lib
  ];

  libPath = lib.makeLibraryPath runtimeDeps;

  # The nix glibc loader, so the binaries do not look for
  # /lib64/ld-linux-x86-64.so.2, which does not exist on NixOS.
  interp = "${pkgs.glibc}/lib/ld-linux-x86-64.so.2";

  # Shared objects and dlopen'd addons: $ORIGIN first so a bundled library
  # finds its siblings (usr/lib/libindicator3 next to libappindicator3, the
  # sharp addon's libvips next to it), then the nix glibc and the store.
  addonRpath = "$ORIGIN:${pkgs.glibc}/lib:${libPath}";

  # The main executable and the electron helpers additionally want the
  # AppImage's own usr/lib last. The bundled libffmpeg.so sits in $ORIGIN and
  # is resolved first.
  exeRpath = "$ORIGIN:${pkgs.glibc}/lib:${libPath}:$ORIGIN/usr/lib";
in
stdenvNoCC.mkDerivation {
  inherit pname version src;

  nativeBuildInputs = [
    patchelf
  ];

  dontUnpack = true;

  # The fixup phase's `patchelf --shrink-rpath` cannot see libraries that are
  # only dlopen'd (libnotify, libsecret, the addons' dependencies) and would
  # strip exactly the RPATH entries that keep them working. The RPATH is set
  # explicitly below instead.
  dontPatchELF = true;

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/libexec/capy"
    cd "$out/libexec/capy"

    # Unpack the AppImage's squashfs payload. --appimage-extract needs no FUSE
    # and no mount: the runtime unpacks into ./squashfs-root.
    cp ${src} ./capy.appimage
    chmod +x ./capy.appimage
    ./capy.appimage --appimage-extract > /dev/null
    rm ./capy.appimage
    mv squashfs-root/* .
    mv squashfs-root/.[!.]* . 2> /dev/null || true
    rm -rf squashfs-root

    # Drop the bundled Vulkan loader + software ICD so the nix vulkan-loader
    # (already in runtimeDeps) and the system Mesa ICDs are used instead.
    rm -f libvulkan.so.1 libvk_swiftshader.so vk_swiftshader_icd.json

    # Every ELF in the payload gets the nix loader (if it is an executable) and
    # an RPATH naming the store. Any RPATH the file already had is appended so
    # that $ORIGIN-relative lookups (the sharp addon's libvips path) survive.
    # Files that are not dynamic ELF (the statically linked drive-fuse, the
    # data files) fail --print-needed and are left alone.
    while IFS= read -r -d "" elf; do
      # patchelf corrupts sharp's libvips: growing its header table overwrites
      # .init, and capy segfaults on load. It is left as shipped; libstdc++
      # comes from the executable's RPATH.
      case "$elf" in */libvips-cpp.so*) continue ;; esac
      if patchelf --print-needed "$elf" > /dev/null 2>&1; then
        if patchelf --print-interpreter "$elf" 2> /dev/null | grep -q .; then
          patchelf --set-interpreter "${interp}" "$elf"
        fi
        oldrpath="$(patchelf --print-rpath "$elf" 2> /dev/null || true)"
        # Single quotes here too: the value starts with $ORIGIN, which the
        # shell must not expand into an empty string (an empty RPATH field
        # would mean the current directory).
        newrpath='${addonRpath}'
        if [ -n "$oldrpath" ]; then
          newrpath="$newrpath:$oldrpath"
        fi
        patchelf --force-rpath --set-rpath "$newrpath" "$elf"
      fi
    done < <(find . -type f -print0)

    # The main executable and the electron helpers get the AppImage's usr/lib
    # as a last resort alongside the store. Single quotes: $ORIGIN has to reach
    # patchelf literally.
    for exe in capy chrome_crashpad_handler chrome-sandbox; do
      if [ -f "$exe" ]; then
        patchelf --force-rpath --set-rpath '${exeRpath}' "$exe"
      fi
    done

    mkdir -p "$out/bin"

    # The launcher. A thin script rather than a symlink because Electron
    # locates resources (app.asar, locales, *.pak) relative to the directory
    # the binary lives in. No APPIMAGE is exported: see the header for why the
    # app must not think it is an AppImage (the updater, and the URL-handler
    # launcher's idea of where the app lives).
    cat > "$out/bin/capy" <<EOF
    #!/bin/sh
    # Chrome's setuid sandbox cannot be setuid here, and the store is
    # read-only. User namespaces are the fallback; AppRun probes for them the
    # same way.
    if ! unshare -Ur true 2> /dev/null; then
      exec "$out/libexec/capy/capy" --no-sandbox "\$@"
    fi
    exec "$out/libexec/capy/capy" "\$@"
    EOF
    chmod +x "$out/bin/capy"

    mkdir -p "$out/share/applications"
    cat > "$out/share/applications/capy.desktop" <<EOF
    [Desktop Entry]
    Name=Capy
    Exec=$out/bin/capy %U
    Terminal=false
    Type=Application
    Icon=capy
    StartupWMClass=capy
    Comment=Capy runs your coding agents in the cloud.
    MimeType=x-scheme-handler/capy;
    Categories=Development;
    EOF

    mkdir -p "$out/share/icons"
    cp -r usr/share/icons/hicolor "$out/share/icons/hicolor"

    runHook postInstall
  '';

  meta = {
    description = "Desktop app for coding agents that run in the cloud";
    homepage = "https://capy.ai";
    # No published source licence for the application itself — the payload
    # carries only Electron's and Chromium's. `allowUnfree` in
    # ../modules/system/core.nix is what lets this evaluate.
    license = lib.licenses.unfree;
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = pname;
  };
}
