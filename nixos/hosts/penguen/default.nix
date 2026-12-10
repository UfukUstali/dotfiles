# penguen — Hetzner cloud VPS, UEFI boot. Installed from the NixOS live ISO.
{ ... }:

{
  imports = [
    ./hardware-configuration.nix

    ../../modules/core
    ../../modules/boot/uefi.nix
    ../../modules/roles/server.nix

    ../../modules/services/tailscale.nix
  ];

  networking.hostName = "penguen";

  system.stateVersion = "26.05";
}
