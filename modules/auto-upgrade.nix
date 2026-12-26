{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.automata.autoUpgrade;

  isBusyScript = pkgs.writeShellApplication {
    name = "automata-is-busy";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.findutils
      pkgs.gawk
      pkgs.jq
      pkgs.procps
      pkgs.util-linux
    ];
    text = ''
      inhibit_file="''${AUTOMATA_INHIBIT_FILE:-${cfg.inhibitFile}}"
      user_inhibit_file="''${AUTOMATA_USER_INHIBIT_FILE:-/home/${cfg.user}/.automata-upgrade-inhibit}"
      max_load1="''${AUTOMATA_MAX_LOAD1:-${cfg.maxLoad1}}"
      tty_idle_minutes="''${AUTOMATA_TTY_IDLE_MINUTES:-${toString cfg.ttyIdleMinutes}}"
      loadavg_file="''${AUTOMATA_LOADAVG_FILE:-/proc/loadavg}"
      dev_pts_dir="''${AUTOMATA_DEV_PTS_DIR:-/dev/pts}"
      skip_t3="''${AUTOMATA_SKIP_T3_CHECK:-0}"
      skip_proc="''${AUTOMATA_SKIP_PROC_CHECK:-0}"
      runuser_cmd="''${AUTOMATA_RUNUSER_CMD:-runuser}"
      proc_list_cmd="''${AUTOMATA_PROC_LIST_CMD:-}"
      target_user="${cfg.user}"

      if [ -e "$inhibit_file" ]; then
        echo "inhibit file present: $inhibit_file"
        exit 0
      fi

      if [ -e "$user_inhibit_file" ]; then
        echo "user inhibit file present: $user_inhibit_file"
        exit 0
      fi

      if [ "$skip_t3" != "1" ] && command -v t3 >/dev/null 2>&1; then
        threads_json="$(timeout 5s "$runuser_cmd" -u "$target_user" -- t3 thread list --json 2>/dev/null || true)"
        if [ -n "$threads_json" ]; then
          active_threads="$(
            printf '%s' "$threads_json" \
              | jq -r '
                  (if type == "array" then . else (.threads // []) end)
                  | map(select(
                      (.status as $s | ["running", "preparing", "working", "waiting_for_children"] | index($s) != null)
                      or ((.pendingBackgroundTasks // []) | length > 0)
                    ))
                  | length
                ' 2>/dev/null || echo "0"
          )"
          if [ "$active_threads" -gt 0 ]; then
            echo "active t3 threads: $active_threads"
            exit 0
          fi
        fi
      fi

      if [ "$skip_proc" != "1" ]; then
        if [ -n "$proc_list_cmd" ]; then
          proc_table="$(bash -c "$proc_list_cmd" 2>/dev/null || true)"
        else
          proc_table="$(ps -eo pid=,comm=,args= 2>/dev/null || true)"
        fi

        if [ -n "$proc_table" ]; then
          busy_proc="$(
            printf '%s\n' "$proc_table" | awk -v self_pid="$$" -v parent_pid="$PPID" '
              BEGIN {
                split("claude codex grok agy antigravity", ai_list, " ")
                for (i in ai_list) ai[ai_list[i]] = 1
                split("cargo rustc cc1 cc1plus clang gcc ld lld go bazel java javac dotnet flutter dart pnpm yarn bun npm pytest uv nix nix-build nixos-rebuild git terraform tofu ansible-playbook sbcl cmake ninja make gmake meson", build_list, " ")
                for (i in build_list) builds[build_list[i]] = 1
              }
              {
                pid = $1
                comm = $2
                if (pid == self_pid || pid == parent_pid) next
                args = $0
                sub(/^[[:space:]]*[0-9]+[[:space:]]+[^[:space:]]+[[:space:]]*/, "", args)

                # Ignore the idle background t3 server process and its helper entrypoint.
                if (comm == "t3" || args ~ /(^|\/)t3([[:space:]]|$)/ || args ~ /libexec\/t3\//) {
                  next
                }
                if (comm in ai) {
                  print "active AI CLI process: " comm " (pid " pid ")"
                  exit 0
                }
                if (comm in builds) {
                  print "active build or VCS process: " comm " (pid " pid ")"
                  exit 0
                }
              }
            '
          )"
          if [ -n "$busy_proc" ]; then
            echo "$busy_proc"
            exit 0
          fi
        fi
      fi

      if [ -d "$dev_pts_dir" ]; then
        active_pts="$(
          find "$dev_pts_dir" -maxdepth 1 -type c -name '[0-9]*' ! -user root -mmin "-$tty_idle_minutes" 2>/dev/null \
            | head -n 1 || true
        )"
        if [ -n "$active_pts" ]; then
          echo "active non-root terminal: $active_pts"
          exit 0
        fi
      fi

      if [ -r "$loadavg_file" ]; then
        load1="$(awk '{ print $1 }' "$loadavg_file")"
        if awk -v l="$load1" -v m="$max_load1" 'BEGIN { exit !(l + 0 >= m + 0) }'; then
          echo "load average $load1 >= threshold $max_load1"
          exit 0
        fi
      fi

      exit 1
    '';
  };

  autoUpgradeScript = pkgs.writeShellApplication {
    name = "automata-auto-upgrade";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.git
      pkgs.nix
      pkgs.nixos-rebuild
      pkgs.systemd
      pkgs.util-linux
      isBusyScript
    ];
    text = ''
      lock_file="''${AUTOMATA_LOCK_FILE:-/run/automata-auto-upgrade.lock}"
      rev_file="''${AUTOMATA_REV_FILE:-/etc/automata-flake-rev}"
      busy_cmd="''${AUTOMATA_BUSY_CMD:-automata-is-busy}"
      rebuild_cmd="''${AUTOMATA_REBUILD_CMD:-nixos-rebuild}"
      ls_remote_cmd="''${AUTOMATA_LS_REMOTE_CMD:-}"
      reboot_cmd="''${AUTOMATA_REBOOT_CMD:-systemctl reboot}"
      allow_reboot="''${AUTOMATA_ALLOW_REBOOT:-${if cfg.allowReboot then "1" else "0"}}"
      booted_system="''${AUTOMATA_BOOTED_SYSTEM:-/run/booted-system}"
      current_system="''${AUTOMATA_CURRENT_SYSTEM:-/run/current-system}"
      dry_run="''${AUTOMATA_DRY_RUN:-0}"
      flake_ref="${cfg.flake}"
      repo_url="${cfg.repoUrl}"
      branch="${cfg.branch}"
      window_lower="${cfg.rebootWindow.lower}"
      window_upper="${cfg.rebootWindow.upper}"

      mkdir -p "$(dirname "$lock_file")"
      exec 9>"$lock_file"
      if ! flock -n 9; then
        echo "upgrade already running; exiting"
        exit 0
      fi

      check_busy() {
        local reason
        if reason="$("$busy_cmd")"; then
          echo "busy: $reason"
          return 0
        fi
        return 1
      }

      in_reboot_window() {
        local now="$1"
        if [[ "$window_lower" < "$window_upper" || "$window_lower" == "$window_upper" ]]; then
          [[ ( "$now" > "$window_lower" || "$now" == "$window_lower" ) && ( "$now" < "$window_upper" || "$now" == "$window_upper" ) ]]
        else
          [[ ( "$now" > "$window_lower" || "$now" == "$window_lower" ) || ( "$now" < "$window_upper" || "$now" == "$window_upper" ) ]]
        fi
      }

      maybe_reboot() {
        if [ "$allow_reboot" != "1" ]; then
          return 0
        fi
        local need_reboot=0
        local item
        for item in kernel initrd kernel-modules; do
          if [ -e "$booted_system/$item" ] && [ -e "$current_system/$item" ]; then
            if [ "$(readlink -f "$booted_system/$item")" != "$(readlink -f "$current_system/$item")" ]; then
              need_reboot=1
              break
            fi
          fi
        done
        if [ "$need_reboot" -ne 1 ]; then
          return 0
        fi
        local now_hhmm="''${AUTOMATA_NOW_HHMM:-$(date +%H:%M)}"
        if ! in_reboot_window "$now_hhmm"; then
          echo "reboot needed, outside window ($window_lower-$window_upper, now $now_hhmm)"
          return 0
        fi
        if check_busy >/dev/null; then
          echo "reboot deferred while busy"
          return 0
        fi
        if [ "$dry_run" = "1" ]; then
          echo "dry-run: would reboot now"
          return 0
        fi
        echo "rebooting into updated kernel/initrd"
        bash -c "$reboot_cmd"
      }

      local_rev=""
      if [ -r "$rev_file" ]; then
        local_rev="$(tr -d '[:space:]' < "$rev_file")"
      fi

      if [ -n "$ls_remote_cmd" ]; then
        remote_line="$(bash -c "$ls_remote_cmd" 2>/dev/null || true)"
      else
        remote_line="$(git ls-remote "$repo_url" "refs/heads/$branch" 2>/dev/null || true)"
      fi
      remote_rev="$(printf '%s\n' "$remote_line" | head -n 1 | cut -f1 | tr -d '[:space:]')"

      if [ -z "$remote_rev" ]; then
        echo "unable to determine remote revision for $repo_url ($branch); exiting"
        exit 0
      fi

      if [ "$remote_rev" = "$local_rev" ]; then
        echo "up to date at $local_rev"
        maybe_reboot
        exit 0
      fi

      echo "update available: local=''${local_rev:-unknown} remote=$remote_rev"

      if reason="$(check_busy)"; then
        echo "deferring build ($reason)"
        exit 0
      fi

      if [ "$dry_run" = "1" ]; then
        echo "dry-run: would build and switch $flake_ref"
        exit 0
      fi

      echo "building $flake_ref"
      if [ "$rebuild_cmd" = "nixos-rebuild" ]; then
        nice -n 19 ionice -c 3 nixos-rebuild build --flake "$flake_ref" --refresh
      else
        "$rebuild_cmd" build --flake "$flake_ref" --refresh
      fi

      if reason="$(check_busy)"; then
        echo "build cached; deferring switch ($reason)"
        exit 0
      fi

      echo "switching to $flake_ref"
      "$rebuild_cmd" switch --flake "$flake_ref"

      maybe_reboot
    '';
  };
in
{
  options.automata.autoUpgrade = {
    enable = lib.mkEnableOption "idle-aware scheduled NixOS flake upgrades";

    flake = lib.mkOption {
      type = lib.types.str;
      example = "github:jamesaorson/automata#heron";
      description = "Flake installable reference to build and switch to.";
    };

    repoUrl = lib.mkOption {
      type = lib.types.str;
      default = "https://github.com/jamesaorson/automata.git";
      description = "Git repository URL polled with ls-remote to detect new revisions.";
    };

    branch = lib.mkOption {
      type = lib.types.str;
      default = "main";
      description = "Git branch tracked for updates.";
    };

    user = lib.mkOption {
      type = lib.types.str;
      default = "james";
      description = "Primary user account checked for active T3 threads and inhibit files.";
    };

    dates = lib.mkOption {
      type = lib.types.str;
      default = "*:0/15";
      description = "systemd OnCalendar schedule for checking updates.";
    };

    randomizedDelaySec = lib.mkOption {
      type = lib.types.str;
      default = "2m";
      description = "Randomized delay added to each timer trigger.";
    };

    maxLoad1 = lib.mkOption {
      type = lib.types.str;
      default = "1.0";
      description = "1-minute load average threshold at or above which the host is considered busy.";
    };

    ttyIdleMinutes = lib.mkOption {
      type = lib.types.int;
      default = 15;
      description = "Minutes a non-root PTY must be idle before upgrading.";
    };

    allowReboot = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Whether to reboot when kernel or initrd changes and the host is idle inside rebootWindow.";
    };

    rebootWindow = {
      lower = lib.mkOption {
        type = lib.types.str;
        default = "03:00";
        description = "Start of daily reboot window in local HH:MM.";
      };
      upper = lib.mkOption {
        type = lib.types.str;
        default = "05:00";
        description = "End of daily reboot window in local HH:MM.";
      };
    };

    inhibitFile = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/automata-upgrade/inhibit";
      description = "System-wide path whose presence prevents builds, switches, and reboots.";
    };
  };

  config = lib.mkIf cfg.enable {
    environment = {
      etc."automata-flake-rev".text =
        if config.system.configurationRevision != null then
          config.system.configurationRevision
        else
          "dirty";
      systemPackages = [
        isBusyScript
        autoUpgradeScript
      ];
    };

    systemd = {
      tmpfiles.rules = [
        "d /var/lib/automata-upgrade 0755 root root -"
      ];

      services.automata-auto-upgrade = {
        description = "Idle-aware NixOS flake auto-upgrade";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${autoUpgradeScript}/bin/automata-auto-upgrade";
          Nice = 19;
          IOSchedulingClass = "idle";
          CPUSchedulingPolicy = "idle";
        };
      };

      timers.automata-auto-upgrade = {
        description = "Schedule idle-aware NixOS flake auto-upgrade";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = cfg.dates;
          RandomizedDelaySec = cfg.randomizedDelaySec;
          Persistent = true;
        };
      };
    };
  };
}
