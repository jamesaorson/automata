{
  description = "Declarative NixOS configurations for autonomous development machines";

  nixConfig = {
    extra-substituters = [
      "https://nixos-raspberrypi.cachix.org"
    ];
    extra-trusted-public-keys = [
      "nixos-raspberrypi.cachix.org-1:4iMO9LXa8BqhU+Rpg6LQKiGa2lsNh/j2oiYLNOQ5sPI="
    ];
    connect-timeout = 5;
  };

  inputs = {
    nixos-raspberrypi.url = "github:nvmd/nixos-raspberrypi/main";
    nixpkgs.follows = "nixos-raspberrypi/nixpkgs";
  };

  outputs =
    {
      self,
      nixos-raspberrypi,
      nixpkgs,
      ...
    }@inputs:
    let
      inherit (nixpkgs) lib;
      systems = [
        "aarch64-linux"
        "x86_64-linux"
      ];
      forAllSystems = lib.genAttrs systems;
      pkgsFor =
        system:
        import nixpkgs {
          inherit system;
          config.allowUnfree = true;
          overlays = [ self.overlays.default ];
        };
    in
    {
      overlays.default = final: _prev: {
        agy = final.callPackage ./pkgs/agy.nix { };
        grok-cli = final.callPackage ./pkgs/grok-cli.nix { };
        t3-cli = final.callPackage ./pkgs/t3-cli.nix { };
      };

      nixosConfigurations.heron = nixos-raspberrypi.lib.nixosSystem {
        specialArgs = {
          inherit inputs nixos-raspberrypi;
        };
        modules = [
          {
            nixpkgs.overlays = [ self.overlays.default ];
            system.configurationRevision = self.rev or self.dirtyRev or null;
          }
          ./hosts/heron
        ];
      };

      packages = forAllSystems (
        system:
        let
          pkgs = pkgsFor system;
        in
        {
          inherit (pkgs) agy grok-cli t3-cli;
          vm-test = import ./tests/host.nix {
            inherit pkgs;
            overlay = self.overlays.default;
          };
        }
        // lib.optionalAttrs (system == "aarch64-linux") {
          sd-image-heron =
            (self.nixosConfigurations.heron.extendModules {
              modules = [ nixos-raspberrypi.nixosModules.sd-image ];
            }).config.system.build.sdImage;
        }
      );

      checks = forAllSystems (
        system:
        let
          pkgs = pkgsFor system;
          scriptSys = lib.nixosSystem {
            inherit system;
            modules = [
              {
                nixpkgs.overlays = [ self.overlays.default ];
                system.stateVersion = "26.11";
                automata.autoUpgrade = {
                  enable = true;
                  flake = "github:jamesaorson/automata#heron";
                };
              }
              ./modules/auto-upgrade.nix
              ./modules/ai-clis.nix
            ];
          };
          pkgByName =
            name:
            lib.findFirst (
              p: (p.name or "") == name
            ) (throw "missing package ${name}") scriptSys.config.environment.systemPackages;
          isBusyPkg = pkgByName "automata-is-busy";
          autoUpgradePkg = pkgByName "automata-auto-upgrade";
          authStatusPkg = pkgByName "ai-auth-status";
        in
        {
          lint =
            pkgs.runCommand "lint"
              {
                nativeBuildInputs = [
                  pkgs.findutils
                  pkgs.nixfmt
                  pkgs.statix
                  pkgs.deadnix
                  pkgs.shellcheck
                ];
              }
              ''
                cd ${self}
                find . -name '*.nix' -print0 | xargs -0 nixfmt --check
                statix check .
                deadnix --fail .
                shellcheck scripts/*.sh tests/*.sh
                touch "$out"
              '';

          update-clis =
            pkgs.runCommand "check-update-clis"
              {
                nativeBuildInputs = [
                  pkgs.curl
                  pkgs.jq
                  pkgs.openssl
                ];
              }
              ''
                bash ${self}/tests/update-clis.sh
                touch "$out"
              '';

          scripts =
            pkgs.runCommand "check-scripts"
              {
                nativeBuildInputs = [
                  pkgs.coreutils
                  pkgs.bash
                ];
              }
              ''
                set -euo pipefail
                tmp="$(mktemp -d)"
                mkdir -p "$tmp/pts" "$tmp/home" "$tmp/booted" "$tmp/current"
                printf '0.10 0.10 0.10 1/100 123\n' > "$tmp/loadavg"

                export AUTOMATA_INHIBIT_FILE="$tmp/inhibit"
                export AUTOMATA_USER_INHIBIT_FILE="$tmp/user-inhibit"
                export AUTOMATA_LOADAVG_FILE="$tmp/loadavg"
                export AUTOMATA_DEV_PTS_DIR="$tmp/pts"
                export AUTOMATA_SKIP_T3_CHECK=1
                export AUTOMATA_PROC_LIST_CMD="printf '100 bash bash\n'"

                # Idle returns 1.
                if ${isBusyPkg}/bin/automata-is-busy >/dev/null; then
                  echo "expected idle host to return 1"
                  exit 1
                fi

                # Idle t3 daemon must not count as busy.
                AUTOMATA_PROC_LIST_CMD="printf '200 t3 /nix/store/x/libexec/t3/t3 serve\n201 node /nix/store/x/libexec/t3/server.js\n'" \
                  ${isBusyPkg}/bin/automata-is-busy && { echo "idle t3 daemon marked busy"; exit 1; } || true

                # System inhibit file marks busy.
                touch "$tmp/inhibit"
                ${isBusyPkg}/bin/automata-is-busy | grep -q "inhibit file"
                rm -f "$tmp/inhibit"

                # User inhibit file marks busy.
                touch "$tmp/user-inhibit"
                ${isBusyPkg}/bin/automata-is-busy | grep -q "user inhibit file"
                rm -f "$tmp/user-inhibit"

                # Active AI CLI and compiler processes mark busy.
                AUTOMATA_PROC_LIST_CMD="printf '300 claude claude\n'" \
                  ${isBusyPkg}/bin/automata-is-busy | grep -q "claude"
                AUTOMATA_PROC_LIST_CMD="printf '301 cargo cargo build\n'" \
                  ${isBusyPkg}/bin/automata-is-busy | grep -q "cargo"

                # High load average marks busy.
                printf '1.50 0.80 0.40 2/100 123\n' > "$tmp/loadavg"
                ${isBusyPkg}/bin/automata-is-busy | grep -q "load average"
                printf '0.10 0.10 0.10 1/100 123\n' > "$tmp/loadavg"

                # Auto-upgrade tests.
                cat > "$tmp/fake-rebuild.sh" <<'EOF'
                #!${pkgs.bash}/bin/bash
                echo "$@" >> "$FAKE_TMP/rebuild.log"
                if [ "''${1:-}" = "build" ] && [ -f "$FAKE_TMP/busy-after-build" ]; then
                  touch "$FAKE_TMP/inhibit"
                fi
                EOF
                chmod +x "$tmp/fake-rebuild.sh"
                export FAKE_TMP="$tmp"

                export AUTOMATA_LOCK_FILE="$tmp/upgrade.lock"
                export AUTOMATA_REV_FILE="$tmp/rev"
                export AUTOMATA_BUSY_CMD="${isBusyPkg}/bin/automata-is-busy"
                export AUTOMATA_REBUILD_CMD="$tmp/fake-rebuild.sh"
                export AUTOMATA_BOOTED_SYSTEM="$tmp/booted"
                export AUTOMATA_CURRENT_SYSTEM="$tmp/current"
                export AUTOMATA_ALLOW_REBOOT=0

                echo "aaa" > "$tmp/rev"
                export AUTOMATA_LS_REMOTE_CMD="printf 'aaa\trefs/heads/main\n'"
                : > "$tmp/rebuild.log"
                ${autoUpgradePkg}/bin/automata-auto-upgrade | grep -q "up to date"
                [ ! -s "$tmp/rebuild.log" ]

                # Inhibited defers without building.
                export AUTOMATA_LS_REMOTE_CMD="printf 'bbb\trefs/heads/main\n'"
                touch "$tmp/inhibit"
                ${autoUpgradePkg}/bin/automata-auto-upgrade | grep -q "deferring build"
                [ ! -s "$tmp/rebuild.log" ]
                rm -f "$tmp/inhibit"

                # Busy between build and switch defers switch.
                touch "$tmp/busy-after-build"
                ${autoUpgradePkg}/bin/automata-auto-upgrade | grep -q "deferring switch"
                [ "$(wc -l < "$tmp/rebuild.log")" -eq 1 ]
                grep -q "^build --flake" "$tmp/rebuild.log"
                rm -f "$tmp/busy-after-build" "$tmp/inhibit"

                # Idle builds and switches.
                : > "$tmp/rebuild.log"
                ${autoUpgradePkg}/bin/automata-auto-upgrade | grep -q "switching to"
                [ "$(wc -l < "$tmp/rebuild.log")" -eq 2 ]
                grep -q "^build --flake" "$tmp/rebuild.log"
                grep -q "^switch --flake" "$tmp/rebuild.log"

                # ai-auth-status prints all six login commands.
                HOME="$tmp/home" ${authStatusPkg}/bin/ai-auth-status > "$tmp/auth.txt"
                grep -q "claude auth login" "$tmp/auth.txt"
                grep -q "grok login --device-auth" "$tmp/auth.txt"
                grep -q "agy login --no-browser" "$tmp/auth.txt"
                grep -q "t3 up --headless --connect" "$tmp/auth.txt"
                grep -q "codex login --device-auth" "$tmp/auth.txt"
                grep -q "gh auth login" "$tmp/auth.txt"

                touch "$out"
              '';
        }
      );

      formatter = forAllSystems (system: (pkgsFor system).nixfmt-tree);
    };
}
