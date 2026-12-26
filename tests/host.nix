{ pkgs, overlay }:

pkgs.testers.runNixOSTest {
  name = "automata-host";
  node.pkgsReadOnly = false;

  nodes.machine = {
    nixpkgs.overlays = [ overlay ];
    imports = [
      ../modules/base.nix
      ../modules/dev-toolkit.nix
      ../modules/ai-clis.nix
      ../modules/auto-upgrade.nix
    ];

    networking.hostName = "test-host";
    automata.autoUpgrade = {
      enable = true;
      flake = "github:jamesaorson/automata#heron";
    };
    system.stateVersion = "26.11";
  };

  testScript = ''
    machine.wait_for_unit("multi-user.target")

    # Verify core toolchains and AI CLIs are on PATH.
    for cmd in [
        "git", "gh", "go", "rustc", "cargo", "node", "pnpm", "uv",
        "python3", "flutter", "dart", "dotnet", "tofu", "terraform",
        "claude", "grok", "agy", "t3", "codex", "ai-auth-status",
        "automata-is-busy", "automata-auto-upgrade",
    ]:
        machine.succeed(f"command -v {cmd}")

    # Timer unit is enabled.
    machine.succeed("systemctl is-enabled automata-auto-upgrade.timer")

    # Idle host returns 1.
    rc, _ = machine.execute(
        "AUTOMATA_SKIP_T3_CHECK=1 AUTOMATA_MAX_LOAD1=99 automata-is-busy"
    )
    assert rc == 1, f"expected idle exit code 1, got {rc}"

    # Inhibit file makes host busy and defers upgrade.
    machine.succeed("touch /var/lib/automata-upgrade/inhibit")
    machine.succeed("automata-is-busy | grep -q 'inhibit file'")
    machine.succeed(
        "AUTOMATA_LS_REMOTE_CMD='printf deadbeef\\trefs/heads/main\\n' "
        "AUTOMATA_REBUILD_CMD=/bin/false "
        "automata-auto-upgrade | grep -q 'deferring build'"
    )
    machine.succeed("rm -f /var/lib/automata-upgrade/inhibit")

    # Mocked build process marks host busy.
    machine.succeed(
        "AUTOMATA_SKIP_T3_CHECK=1 AUTOMATA_MAX_LOAD1=99 "
        "AUTOMATA_PROC_LIST_CMD=\"printf '999 cargo cargo build\\n'\" "
        "automata-is-busy | grep -q 'cargo'"
    )
  '';
}
