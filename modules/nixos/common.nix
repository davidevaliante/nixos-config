{ pkgs, ... }:

{
  nix.settings = {
    experimental-features = [
      "nix-command"
      "flakes"
    ];

    # A rebuild once froze the machine: with `max-jobs = auto` (20) and
    # `cores = 0` (each job uses all cores), many heavy derivations
    # (quickshell/noctalia, niri, Electron) peaked at once and exhausted
    # 16 GB with no swap, livelocking the kernel before oomd could act.
    # Cap concurrent derivations so total peak memory stays bounded. 4 jobs
    # x 5 cores still saturates the 20-core CPU without 20 builds piling up.
    max-jobs = 4;
    cores = 5;

    substituters = [
      "https://cache.nixos.org"
      "https://nix-community.cachix.org"
      "https://niri.cachix.org"
      "https://noctalia.cachix.org"
    ];

    trusted-public-keys = [
      "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
      "niri.cachix.org-1:Wv0OmO7PsuocRKzfDoJ3mulSl7Z6oezYhGhR+3W2964="
      "noctalia.cachix.org-1:pCOR47nnMEo5thcxNDtzWpOxNFQsBRglJzxWPp3dkU4="
    ];
  };

  # Compressed RAM swap. The real safety net against build-time OOM: gives
  # the kernel reclaimable pages so it recovers instead of livelocking, and
  # lets systemd-oomd act. zstd gets ~3-4x, so 50% of 16 GB is ~24 GB of
  # effective swap. This host has no disk swap (swapDevices = [ ]).
  zramSwap = {
    enable = true;
    algorithm = "zstd";
    memoryPercent = 50;
  };

  # Belt-and-suspenders: confine the build daemon so a memory-hungry build
  # gets throttled/reclaimed inside its slice instead of starving the
  # session. MemoryHigh is a soft cap (throttle + reclaim), not a kill, so
  # builds slow down under pressure rather than failing outright.
  systemd.services.nix-daemon.serviceConfig.MemoryHigh = "13G";

  # Tuning for the zram-backed swap above. The freezes were a no-progress
  # memory-pressure livelock: with no swap the kernel endlessly evicted and
  # re-read file cache instead of ever declaring OOM. These make it prefer
  # compressing cold anonymous pages into zram and start reclaiming earlier.
  #   swappiness 180  - strongly favour zram over cache eviction (valid >=5.8)
  #   page-cluster 0  - zram is random-access; swap readahead only wastes work
  #   watermark_scale_factor 125 - begin reclaim sooner, before pressure spikes
  boot.kernel.sysctl = {
    "vm.swappiness" = 180;
    "vm.page-cluster" = 0;
    "vm.watermark_scale_factor" = 125;
    "vm.watermark_boost_factor" = 0;
  };

  # Give systemd-oomd teeth so sustained pressure gets a cgroup killed instead
  # of the whole box freezing. The system slice is where docker's containers
  # and nix-daemon live, so a runaway build or the cosmo stack is what gets
  # reaped - a failed build or stopped container beats a hard lock. zram above
  # supplies the swap signal oomd needs (it logs "No swap" and degrades without).
  systemd.oomd = {
    enable = true;
    enableRootSlice = true;
    enableSystemSlice = true;
  };

  # Wipe /tmp at boot. Default is `false` (preserves /tmp across reboots),
  # which lets orphaned files accumulate — notably NVIDIA's VRAM snapshot
  # written by nvidia-suspend.service when resume fails before the driver
  # can delete it (multi-GB on a 3060 Ti). Cheap insurance against any
  # crashed-process leftover, not just NVIDIA.
  boot.tmp.cleanOnBoot = true;

  time.timeZone = "Europe/Rome";

  i18n.defaultLocale = "en_US.UTF-8";
  i18n.extraLocaleSettings = {
    LC_ADDRESS = "it_IT.UTF-8";
    LC_IDENTIFICATION = "it_IT.UTF-8";
    LC_MEASUREMENT = "it_IT.UTF-8";
    LC_MONETARY = "it_IT.UTF-8";
    LC_NAME = "it_IT.UTF-8";
    LC_NUMERIC = "it_IT.UTF-8";
    LC_PAPER = "it_IT.UTF-8";
    LC_TELEPHONE = "it_IT.UTF-8";
    LC_TIME = "it_IT.UTF-8";
  };

  services.xserver.xkb = {
    layout = "us";
    variant = "";
  };

  networking.networkmanager.enable = true;

  # dbus-broker is a drop-in replacement for the reference dbus daemon written
  # in C with a single-process model. ~3-5x lower IPC latency in practice, which
  # GTK/Qt apps notice on cold launch (they make many dbus calls during init).
  services.dbus.implementation = "broker";

  # NixOS-specific hint that the Electron/Chromium wrappers in nixpkgs check.
  # When set, they pass `--ozone-platform-hint=auto` so the app runs natively on
  # Wayland instead of falling back to XWayland. Affects Slack, Chrome, VS Code,
  # Discord, and other Electron apps — measurably faster cold starts plus proper
  # GPU acceleration.
  environment.sessionVariables = {
    NIXOS_OZONE_WL = "1";
    # GStreamer's plugin loader doesn't auto-discover the NixOS profile path.
    # User-launched apps (Tauri/webkit2gtk, OBS, etc.) need this pointed at the
    # aggregated plugin dir or `appsink`/`libav` won't resolve at runtime even
    # though the .so files exist under /run/current-system/sw.
    GST_PLUGIN_SYSTEM_PATH_1_0 = "/run/current-system/sw/lib/gstreamer-1.0";
  };

  # Pull in `linux-firmware`, which carries the closed-source-but-redistributable
  # blobs required by USB BT dongles (e.g. TP-Link UB500 → rtl_bt/rtl8761bu_fw.bin),
  # most Wi-Fi cards, and AMD/Intel GPU microcode. Without this, `btusb` brings
  # the device up but firmware load fails with -ENOENT and hci0 never works.
  hardware.enableRedistributableFirmware = true;

  # Bluetooth — pipewire handles audio routing for BT headphones automatically
  # (LDAC/AAC/aptX work on modern wireplumber). Pairing happens via noctalia's
  # bluetooth panel; no `blueman` GUI needed.
  hardware.bluetooth = {
    enable = true;
    powerOnBoot = true;
    # Modern headphones advertise mostly over BLE; the friendly name lives
    # in the *scan-response* packet, not the initial advertisement, so it
    # only resolves with a long-enough LE scan window. Combined with bluez's
    # default `[GATT] Cache = always` (which caches the empty-name first
    # response), devices can stick at "MAC only" forever. The settings
    # below open scan params, switch the cache to "yes" (only stores
    # confirmed entries), and enable the LE-friendly flags.
    settings = {
      General = {
        Experimental = true;
        JustWorksRepairing = "always";
        FastConnectable = true;
        Privacy = "device";
        ControllerMode = "dual";
      };
      Policy.AutoEnable = true;
      GATT.Cache = "yes";
    };
  };

  # OpenSSH server is enabled so the host has a stable ed25519 host key —
  # sops-nix derives the host's age decryption identity from it via ssh-to-age.
  services.openssh = {
    enable = true;
    openFirewall = true;
    settings = {
      # Flip to `true` temporarily to seed a new client's pubkey via ssh-copy-id, then revert.
      PasswordAuthentication = false;
      PermitRootLogin = "no";
    };
  };

  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };

  services.printing.enable = true;

  programs.firefox.enable = true;

  nixpkgs.config.allowUnfree = true;

  environment.systemPackages = with pkgs; [
    neovim
    git
    wget
    libnotify
    unzip
    jq
    gst_all_1.gstreamer # gst-inspect-1.0, gst-launch-1.0 for diagnostics
    gst_all_1.gst-plugins-base
    gst_all_1.gst-plugins-good
    gst_all_1.gst-plugins-bad
    gst_all_1.gst-libav
  ];
}
