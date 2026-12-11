{ pkgs, ... }:

let
  # `nixos-rebuild` is intentionally NOT in runtimeInputs and is invoked via
  # the stable `/run/current-system/sw/bin/...` path. runtimeInputs would
  # prepend a versioned `/nix/store/...-nixos-rebuild-ng-XX/bin` to PATH;
  # sudo then resolves the command to that store path and the NOPASSWD rule
  # (which matches /run/current-system/sw/bin/nixos-rebuild) silently misses,
  # so every rebuild prompts for a password.
  nixSwitch = pkgs.writeShellApplication {
    name = "nix-switch";
    # docker: used to pause running containers for the rebuild window (see
    # below). Only the CLI is needed; invoked best-effort when a daemon is up.
    runtimeInputs = with pkgs; [ nix docker ];
    text = ''
      REPO="''${NIX_SWITCH_REPO:-$HOME/nixos-config}"
      HOST="$(cat /etc/hostname | tr -d '[:space:]')"
      MODE="switch"
      DO_UPDATE=0

      for arg in "$@"; do
        case "$arg" in
          update|-u|--update) DO_UPDATE=1 ;;
          boot)               MODE="boot" ;;
          test)               MODE="test" ;;
          dry|dry-run)        MODE="dry-build" ;;
          -h|--help)
            cat <<EOF
nix-switch [update] [switch|boot|test|dry]
  update      run 'nix flake update' first
  switch      activate now AND set as default boot (default)
  boot        activate on next boot, don't switch now
  test        activate now, don't set as default boot
  dry         evaluate + show what would change, don't build

Env:
  NIX_SWITCH_KEEP_DOCKER=1   don't pause running containers during the rebuild
EOF
            exit 0 ;;
        esac
      done

      cd "$REPO"

      if [ "$DO_UPDATE" = 1 ]; then
        echo ">>> nix flake update"
        nix flake update
      fi

      # Shed heavy baseline load for the rebuild window. On 16 GB, leaving the
      # always-on cosmo compose stack (clickhouse/prometheus/grafana/...)
      # running through a switch repeatedly drove this host into a memory+NVMe
      # livelock (hard freeze, no OOM kill). Stop every running container
      # before building and bring the same set back after. Skipped for a
      # dry-build, when no docker daemon is reachable, or via opt-out env.
      PAUSED=()
      if [ "$MODE" != "dry-build" ] \
         && [ "''${NIX_SWITCH_KEEP_DOCKER:-0}" != "1" ] \
         && docker info >/dev/null 2>&1; then
        mapfile -t PAUSED < <(docker ps -q)
        if [ "''${#PAUSED[@]}" -gt 0 ]; then
          echo ">>> pausing ''${#PAUSED[@]} running container(s) for the rebuild"
          docker stop "''${PAUSED[@]}" >/dev/null || true
        fi
      fi

      echo ">>> nixos-rebuild $MODE  (host=$HOST)"
      rc=0
      sudo /run/current-system/sw/bin/nixos-rebuild "$MODE" --flake "$REPO#$HOST" --no-update-lock-file || rc=$?

      if [ "''${#PAUSED[@]}" -gt 0 ]; then
        echo ">>> restarting ''${#PAUSED[@]} container(s)"
        docker start "''${PAUSED[@]}" >/dev/null || true
      fi

      exit "$rc"
    '';
  };
in
{
  home.packages = [ nixSwitch ];
}
