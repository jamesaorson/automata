{ pkgs, ... }:

let
  aiAuthStatus = pkgs.writeShellApplication {
    name = "ai-auth-status";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gh
      pkgs.jq
    ];
    text = ''
      check_cmd() {
        local label="$1"
        local status="$2"
        local login_cmd="$3"
        printf '%-10s %-14s  login: %s\n' "$label" "$status" "$login_cmd"
      }

      if [ -f "$HOME/.claude/.credentials.json" ] || [ -f "$HOME/.claude.json" ]; then
        claude_status="configured"
      else
        claude_status="not signed in"
      fi

      if [ -d "$HOME/.grok" ] && [ -n "$(find "$HOME/.grok" -maxdepth 2 -type f 2>/dev/null | head -n 1)" ]; then
        grok_status="configured"
      else
        grok_status="not signed in"
      fi

      if [ -d "$HOME/.antigravity" ] || [ -d "$HOME/.config/antigravity" ]; then
        agy_status="configured"
      else
        agy_status="not signed in"
      fi

      if [ -d "$HOME/.t3" ] && [ -n "$(find "$HOME/.t3" -maxdepth 2 -type f 2>/dev/null | head -n 1)" ]; then
        t3_status="configured"
      else
        t3_status="not signed in"
      fi

      if [ -f "$HOME/.codex/auth.json" ]; then
        codex_status="configured"
      else
        codex_status="not signed in"
      fi

      if gh auth status >/dev/null 2>&1; then
        gh_login="$(gh api user --jq .login 2>/dev/null || echo "authenticated")"
        gh_status="ok ($gh_login)"
      else
        gh_status="not signed in"
      fi

      echo "Headless OAuth CLI status:"
      check_cmd "claude" "$claude_status" "claude auth login"
      check_cmd "grok" "$grok_status" "grok login --device-auth"
      check_cmd "agy" "$agy_status" "agy login --no-browser"
      check_cmd "t3" "$t3_status" "t3 up --headless --connect"
      check_cmd "codex" "$codex_status" "codex login --device-auth"
      check_cmd "gh" "$gh_status" "gh auth login"
    '';
  };
in
{
  environment.sessionVariables = {
    DISABLE_AUTOUPDATER = "1";
  };

  environment.systemPackages = with pkgs; [
    claude-code
    grok-cli
    agy
    t3-cli
    codex
    cloudflared
    aiAuthStatus
  ];
}
