{
  config,
  lib,
  pkgs,
  self,
  dotfiles,
  fetch-src,
  tgtFixed,
  timer,
  mocktail,
  opencode-nix,
  ...
}:

let
  # areofyl/fetch: animated 3D fetch tool (not yet in stable nixpkgs).
  # Source is pinned via the `fetch-src` flake input (see flake.nix). The
  # Makefile compiles fetch.c -> fetch and installs to PREFIX/bin/fetch, so we
  # just drive `make` (default build/install phases) like upstream's nix/package.nix.
  fetchPackage = pkgs.stdenv.mkDerivation {
    pname = "fetch";
    version = "2.3.0";
    src = fetch-src;
    nativeBuildInputs = [ pkgs.makeWrapper ];
    makeFlags = [ "PREFIX=${pkgs.lib.placeholder "out"}" ];
    postInstall = ''
      wrapProgram $out/bin/fetch --prefix PATH : ${
        pkgs.lib.makeBinPath [
          pkgs.fastfetch
          pkgs.pciutils
        ]
      }
    '';
    meta = {
      description = "Animated 3D fetch tool";
      homepage = "https://github.com/areofyl/fetch";
      license = pkgs.lib.licenses.isc;
      mainProgram = "fetch";
      platforms = pkgs.lib.platforms.unix;
    };
  };

  # timer: single-file C++ CLI timer (github.com/eon5942/timer). Compiled from
  # the `timer` flake input. Rings a siren at the end via `pw-play` (pipewire,
  # enabled below) or `paplay`.
  timerPackage = pkgs.stdenv.mkDerivation {
    pname = "timer";
    version = "unstable";
    src = timer;
    buildPhase = ''
      g++ -O2 -o timer timer.cpp
    '';
    installPhase = ''
      install -Dm755 timer $out/bin/timer
    '';
    meta = with pkgs.lib; {
      description = "CLI timer made in C++";
      homepage = "https://github.com/eon5942/timer";
      mainProgram = "timer";
      platforms = platforms.linux;
    };
  };

  # RPCS3 AppImage (newer than the nixpkgs 0.0.40 package). The AppImage's
  # zstd squashfs can't be unpacked by unsquashfs, so we extract with the
  # AppImage runtime's own --appimage-extract and wrap it in an FHS env.
  rpcs3AppImage =
    let
      rpcs3Extracted = pkgs.stdenvNoCC.mkDerivation {
        name = "rpcs3-appimage-extracted";
        src = pkgs.fetchurl {
          url = "https://github.com/RPCS3/rpcs3-binaries-linux/releases/download/build-1707d7fc883ef48ff21bdcbb0141a3211ae09cb2/rpcs3-v0.0.42-20076-1707d7fc_linux64.AppImage";
          sha256 = "sha256-4+KQY0EMpA/HtcZqqux8FMQRRBNfqgnyP1eXzxUZSlU=";
        };
        sourceRoot = ".";
        unpackPhase = ''
          cp "$src" rpcs3.AppImage
          chmod +x rpcs3.AppImage
        '';
        installPhase = ''
          ./rpcs3.AppImage --appimage-extract
          mkdir -p "$out"
          cp -a AppDir/. "$out/"
        '';
      };
    in
    pkgs.symlinkJoin {
      name = "rpcs3-appimage";
      paths = [
        (pkgs.appimageTools.wrapAppImage {
          name = "rpcs3";
          src = rpcs3Extracted;
        })
      ];
      postBuild = ''
        mkdir -p "$out/share"
        cp -a "${rpcs3Extracted}/usr/share/applications" "$out/share/"
        cp -a "${rpcs3Extracted}/usr/share/icons" "$out/share/"
      '';
    };

  # Mocktail: Roblox Player AppImage (github.com/komaruworld/mocktail).
  # Wrapped with --appimage-extract-and-run so it runs without FUSE, and ships
  # a .desktop entry + icon so it appears in launchers and handles roblox://
  # URLs.
  mocktailDesktopFile = pkgs.writeText "space.bigrat.mocktail.desktop" ''
    [Desktop Entry]
    Type=Application
    Name=Mocktail
    GenericName=Roblox Player
    Comment=Play Roblox on Linux
    Exec=mocktail %u
    Icon=space.bigrat.mocktail
    StartupWMClass=space.bigrat.mocktail
    Categories=Game;
    Terminal=false
    MimeType=x-scheme-handler/roblox;x-scheme-handler/roblox-player;
  '';
  mocktailIconFile = pkgs.writeText "space.bigrat.mocktail.svg" ''
    <svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="96 96 320 320" fill="none">
      <title>Mocktail</title>
      <path d="M346.019 412.535L98.7423 346.277L165 99L412.277 165.258L346.019 412.535ZM230.378 212L211.743 281.547L281.289 300.182L299.924 230.635L230.378 212Z" fill="white"/>
    </svg>
  '';
  mocktailPackage = pkgs.symlinkJoin {
    name = "mocktail";
    paths = [ mocktail.packages.x86_64-linux.default ];
    postBuild = ''
      install -Dm644 ${mocktailDesktopFile} $out/share/applications/space.bigrat.mocktail.desktop
      install -Dm644 ${mocktailIconFile} $out/share/icons/hicolor/scalable/apps/space.bigrat.mocktail.svg
    '';
  };

  # Steam wrapped to always run on the NVIDIA dGPU (same env as `nvidia-offload`).
  # The bundled Chromium (new Steam UI) otherwise probes the NVIDIA GPU through
  # Mesa GLX, segfaults ("failed to load driver: nvidia-drm"), and falls back to
  # software rendering, which makes the client feel sluggish. Wrapping the binary
  # means the app-launcher .desktop entry (`Exec=steam %U`) picks it up unchanged.
  #
  # STEAM_EXTRA_COMPAT_TOOLS_PATHS exposes GE-Proton (community Proton build,
  # pinned to GE-Proton11-1 in nixpkgs) to Steam as a selectable compatibility
  # tool. Its `steamcompattool` output is the directory Steam scans for
  # `compatibilitytool.vdf`, so it shows up in the game's Compatibility dropdown.
  steamNvidia = pkgs.symlinkJoin {
    name = "steam-nvidia";
    paths = [ pkgs.steam ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram "$out/bin/steam" \
        --set __NV_PRIME_RENDER_OFFLOAD 1 \
        --set __NV_PRIME_RENDER_OFFLOAD_PROVIDER NVIDIA-G0 \
        --set __GLX_VENDOR_LIBRARY_NAME nvidia \
        --set __VK_LAYER_NV_optimus NVIDIA_only \
        --set STEAM_EXTRA_COMPAT_TOOLS_PATHS ${pkgs.proton-ge-bin.steamcompattool}
    '';
  };

  # LibreWolf re-wrapped with locked dark-mode prefs so the browser is always
  # dark (chrome + web content). The prefs are lockPref'd in mozilla.cfg, so
  # they can't be flipped back to light from the UI. `wrapFirefox` is the same
  # wrapper nixpkgs uses for the stock `librewolf`, with the same pref/policy
  # files inherited from `librewolf-unwrapped`.
  librewolfDark = pkgs.wrapFirefox pkgs.librewolf-unwrapped {
    inherit (pkgs.librewolf-unwrapped) extraPrefsFiles extraPoliciesFiles;
    libName = "librewolf";
    extraPrefs = ''
      lockPref("ui.systemUsesDarkTheme", 1);
      lockPref("browser.theme.content-theme", 2);
      lockPref("layout.css.prefers-color-scheme.content", 0);
    '';
  };

  # chres: cycle a monitor through a list of resolutions using wlr-randr
  # (wlroots output-management protocol, supported by mango). Runs from a
  # keybind or the shell. Usage: chres [output-name] — defaults to the first
  # enabled non-laptop output.
  chres = pkgs.writeShellScriptBin "chres" ''
    set -euo pipefail

    MODES=(1920x1080 2560x1440 3840x2160 1280x720 1366x768)

    output="''${1:-}"
    state="$(wlr-randr --json)"

    if [[ -z "$output" ]]; then
      output="$(printf '%s' "$state" | jq -r '
        [.[] | select((.enabled // "") | tostring == "true")] as $en
        | (($en | map(select((.name // "") | startswith("eDP-") | not))[0]) // $en[0])
        | .name // empty
      ')"
    fi

    [[ -z "$output" ]] && { echo "chres: no enabled output found" >&2; exit 1; }

    cur="$(printf '%s' "$state" | jq -r --arg o "$output" '
      .[] | select(.name == $o)
      | (.modes // []) | map(select((.current // "") | tostring == "true"))[0]
      | "\(.width)x\(.height)"
    ')"

    idx=0
    for i in "''${!MODES[@]}"; do
      [[ "''${MODES[$i]}" == "$cur" ]] && idx=$(( (i + 1) % ''${#MODES[@]} ))
    done

    echo "chres: $output $cur -> ''${MODES[$idx]}"
    wlr-randr --output "$output" --mode "''${MODES[$idx]}"

    # Re-run the monitor layout so the laptop panel is re-placed edge-to-edge
    # with the new resolution (never overlapping).
    if command -v monitor-layout >/dev/null 2>&1; then
      monitor-layout
    fi
  '';

  # screenshot: interactive region capture (slurp -> grim), saved to
  # ~/Pictures/Screenshots and copied to the clipboard (wl-copy). Bound in the
  # mango config as SUPER+SHIFT+s. slurm cancelling (Escape) exits silently.
  screenshot = pkgs.writeShellScriptBin "screenshot" ''
    set -euo pipefail
    dir="''${SCREENSHOT_DIR:-$HOME/Pictures/Screenshots}"
    mkdir -p "$dir"
    file="$dir/$(date +%Y-%m-%d_%H-%M-%S).png"
    geometry="$(slurp || true)"
    [ -z "$geometry" ] && exit 0
    grim -g "$geometry" "$file"
    wl-copy < "$file"
  '';

  # powermenu: wofi-based power menu (Lock / Suspend / Logout / Reboot /
  # Shutdown). Bound in the mango config as SUPER+SHIFT+Escape.
  powermenu = pkgs.writeShellScriptBin "powermenu" ''
    set -euo pipefail
    choice="$(printf 'Lock\nSuspend\nLogout\nReboot\nShutdown\n' | wofi -d --prompt 'Power')"
    [ -z "$choice" ] && exit 0
    case "$choice" in
      Lock)     swaylock ;;
      Suspend)  systemctl suspend ;;
      Logout)   loginctl terminate-user "$USER" ;;
      Reboot)   systemctl reboot ;;
      Shutdown) systemctl poweroff ;;
    esac
  '';

  # monitor-layout: arrange enabled outputs so the external display sits at the
  # origin and the laptop (eDP-*) panel is placed edge-to-edge to its right, so
  # the outputs can never overlap. Re-run from the mango autostart and by chres
  # after a resolution change.
  monitor-layout = pkgs.writeShellScriptBin "monitor-layout" ''
    set -euo pipefail
    state="$(wlr-randr --json)"

    laptop="$(printf '%s' "$state" | jq -r '
      [.[] | select(((.enabled // "") | tostring) == "true" and ((.name // "") | startswith("eDP-")))][0].name // empty
    ')"
    external="$(printf '%s' "$state" | jq -r '
      [.[] | select(((.enabled // "") | tostring) == "true" and ((.name // "") | startswith("eDP-") | not))][0].name // empty
    ')"

    if [ -n "$external" ]; then
      width="$(printf '%s' "$state" | jq -r --arg o "$external" '
        .[] | select(.name == $o)
        | (.modes // []) | ((map(select((.current // "") | tostring == "true"))[0]) // .[0])
        | (.width // 0) | tostring
      ')"
      wlr-randr --output "$external" --pos 0,0
      if [ -n "$laptop" ]; then
        wlr-randr --output "$laptop" --pos "''${width:-0},0"
      fi
    elif [ -n "$laptop" ]; then
      wlr-randr --output "$laptop" --pos 0,0
    fi
  '';

  # Session entry for greetd/tuigreet. Mango is the only (default) compositor.
  mangoDesktop = pkgs.writeText "mango.desktop" ''
    [Desktop Entry]
    Name=Mango
    Comment=mango WM
    Exec=${config.programs.mango.package}/bin/mango
    Type=Application
  '';
  sessionsDir = pkgs.runCommand "greetd-wayland-sessions" { } ''
    mkdir -p "$out"
    cp ${mangoDesktop} "$out/mango.desktop"
  '';
in
{

  environment.systemPackages = with pkgs; [
    ayugram-desktop
    opencode-nix.packages.x86_64-linux.default
    tgtFixed
    steamNvidia
    wineWow64Packages.full
    tailscale
    # distrobox: run distro containers (Arch, etc.) on top of docker/podman
    distrobox
    #kdenlive video editor
    kdePackages.kdenlive
    # Lutris (FHS-wrapped) — runs the Battle.net / Blizzard launcher
    lutris
    # Prism Launcher (open-source Minecraft launcher)
    prismlauncher
    vesktop
    spotify
    # Proton Mail desktop app (official Electron client for Mail + Calendar)
    protonmail-desktop
    vlc
    ani-cli
    mpv
    fzf
    ffmpeg
    rpcs3AppImage
    mocktailPackage
    davinci-resolve
    neovim
    fish
    wget
    curl
    git
    # C compiler + tree-sitter CLI so nvim-treesitter can build parser grammars
    gcc
    tree-sitter
    # Rust toolchain
    cargo
    rustc
    clippy
    # Formatters for conform.nvim (format-on-save in neovim)
    stylua
    black
    rustfmt
    clang-tools
    shfmt
    nixfmt
    prettier
    # fd: fuzzy file search (telescope.nvim). lua: run lua via code_runner.
    # go: provides gofmt formatter + the go toolchain.
    fd
    lua
    go
    nodejs_22
    fastfetch
    hyfetch
    btop
    fetchPackage
    timerPackage
    foot
    wofi
    yambar
    librewolfDark
    grim
    slurp
    # Wayland color picker (hyprpicker alternative). Copies the picked hex to the
    # clipboard and works on wlroots compositors (mango), not just Hyprland.
    wl-color-picker
    wl-clipboard
    wf-recorder
    swaybg
    xdg-desktop-portal-wlr
    mako
    rofi
    waybar
    cava
    cmatrix
    lavat
    kitty
    tmux
    matugen
    # VSCodium: VS Code without Microsoft telemetry/tracking (same editor).
    vscodium
    libxcb-cursor
    unzip
    unrar
    p7zip
    audacity
    kdePackages.dolphin
    # Creative / office suite
    krita
    gimp
    libreoffice-fresh
    # OrcaSlicer: 3D printing slicer (Bambu Studio fork, supports Bambu printers)
    orca-slicer
    obs-studio
    wireplumber
    wlr-randr
    wdisplays
    brightnessctl
    efibootmgr
    jq
    socat
    playerctl
    # QEMU machine emulator + virtualizer (qemu-system-*, qemu-img).
    qemu
    # WoeUSB-ng: write a Windows ISO to a USB stick (handles Win11's >4GB
    # install.wim via NTFS). Ventoy is the alternative but nixpkgs flags it
    # insecure (untrusted binary blobs), so we use the open-source tool instead.
    woeusb-ng
    # woeusb-ng's runtime deps (mkntfs/mkfs.fat/wimlib). It doesn't declare them,
    # so without these on PATH it dies with "mkntfs command not found".
    ntfs3g
    dosfstools
    wimlib
    (python3.withPackages (
      ps: with ps; [
        flask
        pip
      ]
    ))
    swaylock
    pavucontrol
    # EasyEffects: virtual surround / HRTF spatializer + EQ for IEMs (PipeWire)
    easyeffects
    # Bluetooth GUI manager (GTK, pairs with the bluez backend already enabled).
    blueman
    # Transmission GTK client (GUI frontend for the transmission daemon below)
    transmission_4-gtk
    # tremc: curses TUI for the transmission daemon (transmission-remote)
    tremc
    # Flipper Zero updater (qFlipper GUI + qFlipper-cli)
    qFlipper
    chres
    screenshot
    powermenu
    monitor-layout
  ];

  # Iosevka Nerd Font (matches the kitty font from your dotfiles)
  fonts.packages = [ pkgs.nerd-fonts.iosevka ];
  # 1password
  programs._1password.enable = true;
  programs._1password-gui = {
    enable = true;
  };

  # Mullvad VPN (GUI + CLI + systemd daemon). The service module installs the
  # package, loads the `tun` module, and runs mullvad-daemon so `mullvad` CLI and
  # the GUI can actually connect.
  services.mullvad-vpn = {
    enable = true;
    package = pkgs.mullvad-vpn;
  };

  # bootvine: live systemd dependency tree on the boot console, replacing the
  # scrolling kernel/systemd log lines. Enabled via the flake module.
  services.bootvine.enable = true;

  # Tailscale: WireGuard-based mesh VPN for a working virtual LAN (replaces the
  # Wine-wrapped Radmin VPN, whose Windows TAP driver/service can't run under
  # Wine). Enables the tailscaled daemon; authenticate once with `tailscale up`,
  # then friends join your tailnet and reach your RPCS3 server at the 100.x IP.
  services.tailscale.enable = true;

  # Flatpak: sandboxed apps (Flathub) alongside the Nix store.
  services.flatpak.enable = true;

  # USB drive mounting: udisks2 runs the mount daemon (mounts to /run/media/$USER
  # via `udisksctl mount`), and gvfs exposes those mounts to Dolphin and other
  # file managers so plugged-in drives just show up.
  services.udisks2.enable = true;
  services.gvfs.enable = true;

  # Lets dynamically-linked binaries from outside nixpkgs (e.g. Mason-installed
  # LSP servers like lua-language-server, rust-analyzer, clangd) find the Linux
  # dynamic loader at /lib64/ld-linux-x86-64.so.2 and actually run on NixOS.
  programs.nix-ld.enable = true;

  # mango (full-featured Wayland compositor, dwl-based). Config lives at
  # ~/.config/mango/config.conf, deployed from the dotfiles repo (eonsdotfiles)
  # by selecting a profile there:
  #   dots config use mango   -> old mango rice (matugen/ore waybar)
  #   dots config use mono    -> new rice (dwl monochrome look ported onto mango)
  # This NixOS module only builds/installs the compositor; it does not manage
  # the rice, so nixos-rebuild is identical for both states.
  programs.mango.enable = true;

  # KDE Connect: phone <-> desktop bridge. System-managed here (not the ad-hoc
  # `nix profile` install) so kdeconnectd runs as a proper systemd user service.
  programs.kdeconnect.enable = true;

  # Fallback so mango can start even before the dotfiles are deployed: install
  # the package's default config to /etc/mango/config.conf. mango only reads it
  # when ~/.config/mango/config.conf (the dotfiles rice) is absent.
  environment.etc."mango/config.conf".source =
    "${config.programs.mango.package}/etc/mango/config.conf";

  # Night light (gammastep) is driven by systemd user timers in
  # ~/.config/systemd/user/gammastep-{night,day}.{timer,service} instead of this
  # module: the daemon only supports a single solar/sunset schedule, but the
  # schedule is per-weekday (21:00 Sun-Thu, 23:00 Fri-Sat, off at 07:00).
  services.redshift.enable = false;
  location = {
    latitude = 34.05;
    longitude = -118.24;
  };

  # WayDroid: Linux-native Android container — the Linux stand-in for MuMu Player
  # (which is Windows/macOS-only and has no Linux build). The NixOS module pulls
  # the `waydroid` package from the pinned nixpkgs and drives the in-kernel binder
  # (ANDROID_BINDER_IPC / ANDROID_BINDERFS / ANDROID_BINDER_DEVICES, already
  # built-in in the NixOS kernel), so no out-of-tree kernel module is needed.
  #
  # Networking must use nftables: the nixos-26.05 kernel has dropped the legacy
  # iptables tables (no ip_tables/iptable_filter/iptable_nat/iptable_mangle
  # modules), so the default iptables-backed waydroid-net.sh fails with "Table
  # does not exist". Enabling nftables makes the waydroid module build/use
  # pkgs.waydroid-nftables (LXC_USE_NFT=1) and switches the system firewall to the
  # working nftables backend too.
  #
  # After switch, initialise the Android image once with:
  #   waydroid init -s GAPPS
  # The ~1GB Android system/vendor images are fetched from WayDroid's mirrors at
  # runtime, not via nixpkgs, so they aren't part of flake.lock.
  virtualisation.waydroid.enable = true;
  networking.nftables.enable = true;

  # Device discovery (SSDP/mDNS, e.g. the Bambu printer seen by OrcaSlicer) is
  # broken by the default stateful firewall: the unicast reply to a multicast
  # M-SEARCH arrives as a brand-new UDP flow on an ephemeral port, which
  # conntrack can't tie to the outbound request, so it's dropped. Accept UDP
  # from the local subnet so printers/TVs/etc. can answer discovery.
  networking.firewall.extraInputRules = ''
    ip saddr 192.168.1.0/24 meta l4proto udp accept
  '';

  # KDE Connect pairs over TCP/UDP 1714-1764. Discovery (UDP) is already
  # accepted above, but the pairing handshake runs over TCP and is dropped by
  # the stateful firewall, which is why pairing starts then silently stops.
  networking.firewall.allowedTCPPortRanges = [ { from = 1714; to = 1764; } ];
  networking.firewall.allowedUDPPortRanges = [ { from = 1714; to = 1764; } ];

  # libvirt + virt-manager: GUI frontend for QEMU/KVM. libvirtd is the management
  # daemon; virt-manager connects to qemu:///system over it. The `eon` user is
  # added to the `libvirtd` group so it can manage VMs without doas.
  virtualisation.libvirtd.enable = true;
  programs.virt-manager.enable = true;

  # Flipper Zero udev rules (serial + DFU + uaccess) from the qFlipper package,
  # so the DFU device node is group-accessible for `eon` when flashing firmware.
  services.udev.packages = [ pkgs.qFlipper ];

  # Docker for containers/distrobox — the clean way to run prebuilt Linux binaries
  # (e.g. TheChoicerVoicer, which needs a glibc newer than 26.05 ships) on NixOS.
  virtualisation.docker.enable = true;

  # Ollama: local LLM server at localhost:11434 (the module default host/port).
  # ollama-cuda builds against CUDA so it runs on the NVIDIA dGPU; qwen3:14b is
  # pulled once on boot by the ollama-model-loader service, so it's ready at the
  # API without a manual `ollama pull`. The model weights are fetched from
  # Ollama's registry at activation (not in flake.lock), but the *choice* is
  # pinned here so a rebuild reproduces the same model.
  services.ollama = {
    enable = true;
    package = pkgs.ollama-cuda;
    loadModels = [
      "qwen3:14b"
      "qwen3:8b"
    ];
  };

  # Minimal TUI login (no KDE/Qt bloat).
  services.greetd = {
    enable = true;
    useTextGreeter = true;
    settings = {
      default_session = {
        user = "greeter";
        command = "${pkgs.tuigreet}/bin/tuigreet --time --sessions ${sessionsDir} --cmd ${config.programs.mango.package}/bin/mango";
      };
    };
  };

  # Window Maker (X11). Launch with `startx` from a TTY (Ctrl+Alt+F2, login, startx).
  services.xserver = {
    enable = true;
    windowManager.windowmaker.enable = true;
    displayManager.startx.enable = true;
  };

  # System-wide dark theme. nixpkgs 26.05 removed the old `gtk.theme` module, so
  # GTK is themed through the XDG settings files it reads from /etc/xdg (plus
  # GTK_THEME for GTK3 apps that skip settings.ini). Qt uses the adwaita-dark
  # style so Qt apps match (dolphin, krita, vlc, obs, qbittorrent, etc.).
  # No `platformTheme = "gnome"` — that drags in qgnomeplatform, a GNOME-specific
  # Qt bridge that does nothing on a wlroots compositor.
  environment.variables.GTK_THEME = "Adwaita:dark";
  environment.etc."xdg/gtk-3.0/settings.ini".text = ''
    [Settings]
    gtk-theme-name=Adwaita-dark
    gtk-application-prefer-dark-theme=1
  '';
  environment.etc."xdg/gtk-4.0/settings.ini".text = ''
    [Settings]
    gtk-theme-name=Adwaita-dark
    gtk-application-prefer-dark-theme=1
  '';
  qt = {
    enable = true;
    style = "adwaita-dark";
  };

  # Transmission BitTorrent daemon (replaces qbittorrent). Runs as `eon` so it
  # reads/writes ~/torrents (download dir) and ~/Downloads/torrent (watch dir)
  # directly, with no group/ownership juggling. New .torrent files dropped in
  # ~/Downloads/torrent are added automatically (watch-dir); the originals are
  # kept (read-only bind) rather than deleted/renamed. RPC (web UI on
  # localhost:9091 + transmission-remote) is whitelisted to 127.0.0.1 with auth
  # off, since the box is single-user.
  services.transmission = {
    enable = true;
    user = "eon";
    group = "users";
    home = "/home/eon/.transmission";
    openPeerPorts = true;
    settings = {
      download-dir = "/home/eon/torrents";
      incomplete-dir-enabled = false;
      watch-dir = "/home/eon/Downloads/torrent";
      watch-dir-enabled = true;
      rpc-bind-address = "127.0.0.1";
      rpc-authentication-required = false;
    };
  };

  # transmission runs sandboxed (RootDirectory=) with its config dir bound from
  # the host, and that bind path must exist before the service starts. The
  # module only auto-creates dirs under its default /var/lib/transmission home,
  # so with a custom home we create the settings dir ourselves.
  systemd.tmpfiles.rules = [
    "d /home/eon/.transmission/.config/transmission-daemon 0700 eon users -"
  ];

  imports = [
    # Include the results of the hardware scan.
    ./hardware-configuration.nix
  ];

  # Use the Limine bootloader, installed to the removable path
  # (EFI/BOOT/BOOTX64.EFI). canTouchEfiVariables is left off so the installer
  # never calls efibootmgr: this firmware's BootOrder references phantom
  # entries (e.g. 2002/2004) with no matching BootXXXX variable, which makes
  # efibootmgr -o abort with "Could not set BootOrder" on every switch. The
  # removable fallback path sidesteps NVRAM entirely.
  #
  # GRUB and systemd-boot must be disabled explicitly so they don't also try
  # to install themselves onto the ESP.
  boot.loader.grub.enable = false;
  boot.loader.systemd-boot.enable = false;
  boot.loader.efi.canTouchEfiVariables = false;
  boot.loader.timeout = 15;
  boot.loader.limine = {
    enable = true;
    # Only keep the 3 most recent generations in the boot menu so it stays
    # tidy (and the ESP doesn't fill up with old kernels).
    maxGenerations = 3;
    efiInstallAsRemovable = true;
    # The limine module hardcodes `default_entry: 2`, but limine 12.x counts
    # only bootable entries (not the parent directory), so `2` selects the
    # *second*-newest generation. Pin it to 1 so the newest generation boots by
    # default. limine uses the *last* occurrence of an option, so this must be
    # appended (extraEntries) after the module's `default_entry: 2`, not
    # prepended via extraConfig (which got overridden).
    extraEntries = "default_entry: 1\n";
    # ZereneOS/HaliadeOS-style boot theme: their wallpaper stretched to fill
    # the screen (matching their stock limine.conf).
    style = {
      wallpapers = [ ./limine-wallpaper.png ];
      wallpaperStyle = "stretched";
    };
  };

  # Use the default (stable) kernel. `linuxPackages_latest` (Linux 7.x) is too
  # new for the proprietary NVIDIA driver, which fails to compile against it.
  boot.kernelPackages = pkgs.linuxPackages;

  # zram swap (compressed swap in RAM). The box ships no swap partition, so a
  # heavy parallel build (e.g. orca-slicer compiles from source, 16 jobs)
  # exhausts the 31GB RAM and the OOM killer takes the whole machine down. zram
  # gives that build headroom without carving a btrfs swapfile (which needs
  # NOCOW + `chattr +C` and a compress= mount caveat).
  zramSwap.enable = true;

  # Force the legacy HDA driver instead of SOF for the onboard audio. The SOF
  # path (skl_hda_dsp_generic) detects the headphone jack but never flips the
  # speaker/headphone output switch on this HP OMEN (Realtek ALC245), so wired
  # earbuds get no sound. Legacy snd_hda_intel handles the jack correctly.
  boot.extraModprobeConfig = "options snd-intel-dspcfg dsp_driver=1";

  networking.hostName = "nixos"; # Define your hostname.
  # networking.wireless.enable = true;  # Enables wireless support via wpa_supplicant.

  # Configure network proxy if necessary
  # networking.proxy.default = "http://user:password@proxy:port/";
  # networking.proxy.noProxy = "127.0.0.1,localhost,internal.domain";

  # Enable networking
  networking.networkmanager.enable = true;

  # Set your time zone.
  time.timeZone = "America/Los_Angeles";

  # Select internationalisation properties.
  i18n.defaultLocale = "en_US.UTF-8";

  i18n.extraLocaleSettings = {
    LC_ADDRESS = "en_US.UTF-8";
    LC_IDENTIFICATION = "en_US.UTF-8";
    LC_MEASUREMENT = "en_US.UTF-8";
    LC_MONETARY = "en_US.UTF-8";
    LC_NAME = "en_US.UTF-8";
    LC_NUMERIC = "en_US.UTF-8";
    LC_PAPER = "en_US.UTF-8";
    LC_TELEPHONE = "en_US.UTF-8";
    LC_TIME = "en_US.UTF-8";
  };

  # Enable sound with pipewire.
  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
    #jack.enable = true;
    wireplumber.enable = true;
    wireplumber.extraConfig."11-m7-mic" = {
      "monitor.alsa.rules" = [
        {
          matches = [ { "device.name" = "alsa_card.usb-SmartlinkTechnology_M7-00"; } ];
          actions.update-props = {
            "device.profile" = "input:mono-fallback";
          };
        }
        {
          matches = [ { "node.name" = "alsa_input.usb-SmartlinkTechnology_M7-00.mono-fallback"; } ];
          actions.update-props = {
            "priority.session" = 2000;
            "priority.driver" = 2000;
          };
        }
        # Make the built-in headphone jack the default output. USB/Bluetooth
        # devices (e.g. the Razer Barracuda X) default to priority ~1109 and
        # outrank the onboard ALC245 (~1009), so WirePlumber keeps switching
        # the default to them. Bump the onboard analog output above that.
        {
          matches = [ { "node.name" = "alsa_output.pci-0000_00_1f.3.analog-stereo"; } ];
          actions.update-props = {
            "priority.session" = 2000;
            "priority.driver" = 2000;
          };
        }
      ];
    };
  };

  # VLC's HDMI audio pass-through (S/PDIF / IEC958) is broken on the NVIDIA
  # HDMI output to the TV: Dolby Digital Plus (EAC3) and similar tracks get
  # passed through raw and produce no sound. Force VLC to decode surround
  # audio to PCM via avcodec, which the TV plays fine. This touches only the
  # single `codec=` line in ~/.config/vlc/vlcrc and leaves the rest alone.
  systemd.user.services.vlc-pcm-decode = {
    description = "Force VLC to decode surround audio to PCM";
    wantedBy = [ "default.target" ];
    path = [
      pkgs.coreutils
      pkgs.gnused
      pkgs.gnugrep
    ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = pkgs.writeShellScript "vlc-pcm-decode" ''
        cfg="$HOME/.config/vlc/vlcrc"
        mkdir -p "$(dirname "$cfg")"
        touch "$cfg"
        if grep -q '^codec=' "$cfg"; then
          sed -i 's/^codec=.*/codec=avcodec/' "$cfg"
        elif grep -q '^#codec=' "$cfg"; then
          sed -i 's/^#codec=.*/codec=avcodec/' "$cfg"
        else
          printf '\ncodec=avcodec\n' >> "$cfg"
        fi
      '';
    };
  };

  # Screen capture (OBS, screenshots) via the wlroots desktop portal. mango's
  # own NixOS module configures its portal; the wlr backend here handles
  # ScreenCast/Screenshot. GTK stays the fallback so file pickers keep working.
  #
  # The screencast chooser is set to wofi explicitly: the portal runs as a
  # systemd user service whose PATH does not include wofi/rofi/wmenu, so the
  # built-in dmenu autodetection fails ("no output found") and screen sharing
  # (Vesktop/OBS) breaks. Pointing chooser_cmd at an absolute path fixes it.
  xdg.portal = {
    enable = true;
    wlr = {
      enable = true;
      settings = {
        screencast = {
          chooser_type = "dmenu";
          chooser_cmd = "${pkgs.wofi}/bin/wofi -d -n --prompt='Select a source to share:'";
        };
      };
    };
  };

  # Do NOT set WLR_DRM_DEVICES to list the NVIDIA card first. Making the dGPU
  # the primary DRM device makes wlroots (mango) fail with
  # "couldn't create backend" at boot, because the NVIDIA card has no connector
  # wired to the panel and can't initialise as primary renderer. Leave it unset
  # so wlroots auto-probes: Intel (boot GPU) is primary and drives eDP, NVIDIA
  # is secondary and drives HDMI directly.
  #
  # For Steam/Proton games that need the dGPU, use the PRIME offload wrapper
  # (configured below) instead of forcing the compositor onto NVIDIA:
  #   nvidia-offload %command%
  # This sets __NV_PRIME_RENDER_OFFLOAD=1 + __GLX_VENDOR_LIBRARY_NAME=nvidia,
  # which fixes "failed to load driver: nvidia-drm" without breaking the WM.

  # Include redistributable firmware + Intel CPU microcode in the closure so a
  # rebuild from the flake yields the same firmware set regardless of the host's
  # local firmware state (also enables intel microcode updates, which
  # hardware-configuration.nix ties to this flag).
  hardware.enableRedistributableFirmware = true;

  # OpenGL + 32-bit GL (Steam's client is 32-bit and needs libGL/GLX,
  # otherwise it aborts with "glXChooseVisual failed").
  hardware.graphics = {
    enable = true;
    enable32Bit = true;
  };

  # NVIDIA hybrid graphics (RTX 40-series). Nouveau has no working 3D
  # acceleration on Ada Lovelace, which breaks Steam rendering. Use the
  # proprietary driver with PRIME offload: Intel renders the desktop, the
  # NVIDIA GPU is used on demand via `nvidia-offload`.
  services.xserver.videoDrivers = [ "nvidia" ];
  hardware.nvidia = {
    modesetting.enable = true;
    open = false;
    nvidiaSettings = true;
    powerManagement.enable = true;
    prime = {
      offload.enable = true;
      offload.enableOffloadCmd = true;
      intelBusId = "PCI:0:2:0";
      nvidiaBusId = "PCI:1:0:0";
    };
  };

  # Bluetooth: enable the BlueZ daemon and power the adapter on boot.
  hardware.bluetooth = {
    enable = true;
    powerOnBoot = true;
  };

  # Xwayland (launched by wlroots for mango) auto-detects the NVIDIA GPU but
  # falls back to the "modesetting" driver (Mesa zink), which breaks NVIDIA PRIME
  # render offload for GLX games ("glx: failed to create dri3 screen" /
  # "failed to load driver: nvidia-drm"). This OutputClass makes Xwayland load the
  # proprietary "nvidia" driver for the dGPU, so `nvidia-offload %command%`
  # (__NV_PRIME_RENDER_OFFLOAD=1) works for Steam/Proton.
  environment.etc."X11/xorg.conf.d/10-nvidia-offload.conf".text = ''
    Section "OutputClass"
      Identifier "nvidia"
      MatchDriver "nvidia-drm"
      Driver "nvidia"
      Option "AllowEmptyInitialConfiguration"
      ModulePath "${config.hardware.nvidia.package.bin}/lib/xorg/modules"
    EndSection
  '';

  # Define a user account (password set declaratively via agenix below).
  users.users."eon" = {
    isNormalUser = true;
    description = "eon";
    extraGroups = [
      "networkmanager"
      "wheel"
      "libvirtd"
      "docker"
      "dialout"
    ];
    hashedPasswordFile = config.age.secrets."eon-password".path;
    shell = pkgs.fish;
  };

  # fish is the default interactive shell (see users.users.eon.shell above).
  # Registers fish in /etc/shells and installs its vendor completions.
  programs.fish.enable = true;

  # Decrypt committed age secrets (./secrets/*.age) at activation. The machine
  # has no SSH host key (sshd is off), so use eon's own ed25519 key to decrypt;
  # the same public key is the recipient that `secrets/eon-password.age` was
  # encrypted to (see secrets.nix). To change the password, run from the repo
  # root:
  #   nix run github:ryantm/agenix -- -i ~/.ssh/id_ed25519 -e secrets/eon-password.age
  age.identityPaths = [ "/home/eon/.ssh/id_ed25519" ];
  age.secrets."eon-password".file = ./secrets/eon-password.age;

  # Allow only the specific unfree packages this system needs, instead of
  # blanket `allowUnfree = true`, so a new unfree dependency is caught at build
  # time rather than silently accepted.
  nixpkgs.config.allowUnfreePredicate =
    pkg:
    builtins.elem (lib.getName pkg) [
      "steam" # client + Proton
      "steam-unwrapped" # the unfree client payload behind `steam`
      "spotify"
      "unrar"
      "nvidia-x11" # proprietary NVIDIA driver (hardware.nvidia)
      "nvidia-settings" # NVIDIA control panel (hardware.nvidia.nvidiaSettings)
      "nvidia-kernel-modules" # driver kernel modules
      "nvidia-firmware" # GSP firmware
      "1password" # _1password-gui
      "1password-cli" # _1password-cli
      "mocktail" # Roblox client (local derivation)
      "davinci-resolve" # video editor (Blackmagic, free edition)
    ]
    # ollama-cuda pulls the CUDA toolkit (cudart, cublas, ...), all of which
    # are `nvidiaCuda`/`nvidiaCudaRedist` ("CUDA EULA"). Match by license so we
    # don't have to list every redistributable package name individually.
    || lib.any (l: (l.shortName or "") == "CUDA EULA") (lib.toList (pkg.meta.license or [ ]));

  # Enable flakes + the new CLI, so this config itself builds via `nixos-rebuild --flake`.
  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  # Allow the binary cache. `substitute = false` (build-everything-from-source)
  # made every nixpkgs bump recompile gcc/glibc/binutils and re-fetch their
  # sources from ftpmirror.gnu.org, which intermittently times out. With the
  # cache enabled, nix pulls prebuilt binaries from cache.nixos.org instead.
  nix.settings.substitute = true;

  # Do not install a mutable `nixos` channel. Every input comes from flake.lock;
  # a channel could drift independently of the lock and silently change what a
  # bare `nixos-rebuild` (without `--flake`) would build.
  nix.channel.enable = false;

  # The dotfiles repo (github:eon5942/eonsdotfiles) is pinned as the `dotfiles`
  # flake input (see flake.nix) and passed here via specialArgs, so its exact
  # commit lives in flake.lock. The pinned source is exposed read-only at
  # /etc/nixos/dotfiles for reference. Deployment stays `dots install` from
  # ~/.local/etc — the `dots` tool reads that fixed source path, so the working
  # copy there remains the editable source of truth.
  environment.etc."nixos/dotfiles".source = dotfiles;

  # Replace sudo with doas (wheel group gets full access).
  security.sudo.enable = false;
  security.doas = {
    enable = true;
    extraRules = [
      {
        groups = [ "wheel" ];
        keepEnv = true;
        persist = true;
      }
    ];
  };

  # Stamp the exact config commit into the built system, so `nixos-version`
  # reports which revision it was built from (empty/`unset` when built via the
  # `path:` flake ref instead of git). A clean checkout -> full hash; a dirty
  # tree -> `<hash>-dirty`, so you can tell at a glance whether uncommitted
  # changes are in the running system.
  system.configurationRevision =
    self.rev or self.dirtyRev or self.shortRev or self.dirtyShortRev or "unset";

  system.stateVersion = "26.05"; # Did you read the comment?

}
