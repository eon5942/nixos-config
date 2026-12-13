{
  description = "NixOS configuration for nixos";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

    # Secret management with age. Encrypts files committed to this repo
    # (./secrets) to the recipient keys listed in `age.secrets`.
    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    opencode-nix = {
      url = "github:GutMutCode/opencode-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Dotfiles (separate repo, managed with the `dots` tool — not a flake).
    # Pinned so the exact dotfiles commit is locked alongside the system.
    dotfiles = {
      url = "github:eon5942/eonsdotfiles";
      flake = false;
    };

    # Pinned to the commit before the 58fc2b3 flake update, whose mango+scenefx
    # bump regressed Xwayland fullscreen scaling (blank region + offset input).
    mango = {
      url = "github:mangowm/mango/6e56166c8dcb7ea57a5c84486ca5579afc2bd7d2";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # areofyl/fetch source (animated 3D fetch tool, not yet in nixpkgs).
    # Pinned as a flake input so its commit lives in flake.lock instead of
    # hiding inside configuration.nix.
    fetch-src = {
      url = "github:areofyl/fetch/b7d69a25afabc4c53d7444f4fc389c78f4763f1e";
      flake = false;
    };

    # mpv
    mpv = {
      url = "github:mpv-player/mpv";
      inputs.nixpkgs.follows = "nixpkgs";
      flake = false;
    };

    # tgt: Telegram TUI
    tgt = {
      url = "github:FedericoBruzzone/tgt";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # bootvine: live systemd boot dependency tree on the boot console
    bootvine = {
      url = "git+https://codeberg.org/wvhulle/bootvine";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # timer: single-file C++ CLI timer
    timer = {
      url = "github:eon5942/timer";
      flake = false;
    };

    # mocktail: Roblox compatibility runtime, built from source.
    mocktail = {
      url = "path:/home/eon/mocktail";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      agenix,
      mango,
      dotfiles,
      fetch-src,
      tgt,
      mpv,
      bootvine,
      timer,
      opencode-nix,
      mocktail,
    }:
    let
      pkgs = nixpkgs.legacyPackages.x86_64-linux;

      # tgt pins tdlib 1.8.29, whose CMakeLists requires cmake <3.5,
      # but nixos-26.05 ships cmake 4.x which dropped that.
      tgtFixed = tgt.packages.x86_64-linux.default.overrideAttrs (
        old:
        let
          tdlibFixed =
            (builtins.head (builtins.filter (d: d.pname or "" == "tdlib") old.buildInputs)).overrideAttrs
              (o: {
                cmakeFlags = (o.cmakeFlags or [ ]) ++ [
                  "-DCMAKE_POLICY_VERSION_MINIMUM=3.5"
                ];
              });

          fix = d: if d.pname or "" == "tdlib" then tdlibFixed else d;
        in
        {
          cargoDeps = pkgs.rustPlatform.fetchCargoVendor {
            name = "${old.pname or "tgt"}-${old.version or "unstable"}-vendor";
            src = old.src;
            hash = "sha256-lWaRWXQ5V2LQTqJ+ymfNGeCZz+QyZLgLkOh5BqDWDZQ=";
          };

          nativeBuildInputs = map fix old.nativeBuildInputs;
          buildInputs = map fix old.buildInputs;

          env = (old.env or { }) // {
            RUSTFLAGS = "-C link-arg=-Wl,-rpath,${tdlibFixed}/lib -L ${pkgs.openssl}/lib";
            LOCAL_TDLIB_PATH = "${tdlibFixed}/lib";
          };
        }
      );

      # xdg-desktop-portal-wlr 0.8.2 workaround for mango screencasting.
      portalWlrOverlay = final: prev: {
        xdg-desktop-portal-wlr = prev.xdg-desktop-portal-wlr.overrideAttrs (old: {
          version = "0.8.5";
          src = prev.fetchFromGitHub {
            owner = "emersion";
            repo = "xdg-desktop-portal-wlr";
            rev = "v0.8.5";
            hash = "sha256-4q3FdqNIh3f0rf+6JKl7NmFN8gMbPFL0U5jIwnvh1P0=";
          };
        });
      };

      # Pin wlroots to 0.20.0: the 58fc2b3 nixpkgs bump took it to 0.20.2, which
      # regressed Xwayland fullscreen scaling (same symptom as the mango bump).
      wlrootsOverlay = final: prev: {
        wlroots_0_20 = prev.wlroots_0_20.overrideAttrs (old: {
          version = "0.20.0";
          src = prev.fetchFromGitLab {
            domain = "gitlab.freedesktop.org";
            owner = "wlroots";
            repo = "wlroots";
            rev = "0.20.0";
            hash = "sha256-4tAkkW7TvQEeBY54AHZVRp6MYk/DOKKNphCwh3k7iHs=";
          };
        });
      };
    in
    {
      nixosConfigurations.nixos = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";

        specialArgs = {
          inherit
            self
            dotfiles
            fetch-src
            tgtFixed
            timer
            opencode-nix
            mocktail
            ;
        };

        modules = [
          agenix.nixosModules.default
          mango.nixosModules.mango
          bootvine.nixosModules.default
          ./configuration.nix
          ({ ... }: {
            nixpkgs.overlays = [
              opencode-nix.overlays.default
              portalWlrOverlay
              wlrootsOverlay
            ];
          })
        ];
      };

      # ThinkPad T480 — lean host, no mango/agenix for now.
      nixosConfigurations.t480 = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = {
          inherit self dotfiles fetch-src;
        };
        modules = [
          ./t480.nix
        ];
      };
    };
}
