{ ... }:

{
  imports = [
    ./hardware-configuration.nix
    ../../modules/nixos/common.nix
    ../../modules/nixos/users.nix
    ../../modules/nixos/desktops/gnome.nix
    ../../modules/nixos/desktops/hyprland.nix
    ../../modules/nixos/desktops/niri.nix
    ../../modules/nixos/stylix.nix
    ../../modules/nixos/sops.nix
    ../../modules/nixos/aws.nix
    ../../modules/nixos/openvpn.nix
    ../../modules/nixos/localsend.nix
    ../../modules/nixos/thunar.nix
    ../../modules/nixos/keyd.nix
    ../../modules/nixos/portal.nix
    ../../modules/nixos/graphics/intel.nix
    ../../modules/nixos/steam.nix
    ../../modules/nixos/lutris.nix
    ../../modules/nixos/cosmo.nix
    ../../modules/nixos/arr.nix
  ];

  boot.loader.systemd-boot = {
    enable = true;
    # /boot is only 96MB AND shared with Windows' 32MB EFI/Microsoft (dual
    # boot), leaving ~64MB for NixOS. Each generation is ~54MB (13MB kernel +
    # 41MB stylix initrd), so only ONE fits - `= 2` was unachievable and the
    # installer (which writes the new generation before pruning the old) kept
    # hitting ENOSPC. No fallback generation until the initrd shrinks or /boot
    # is repartitioned to 512MB+. Long-term fix: one of those two.
    configurationLimit = 1;
  };
  boot.loader.efi.canTouchEfiVariables = true;

  networking.hostName = "hydrogen";

  system.stateVersion = "25.11";
}
