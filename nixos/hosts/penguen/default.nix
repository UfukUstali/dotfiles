# penguen — Hetzner cloud VPS, UEFI boot. Installed from the NixOS live ISO.
# The production server: Traefik at the edge and the apps deployed behind it.
{ ... }:

{
  imports = [
    ./hardware-configuration.nix

    ../../modules/core
    ../../modules/boot/uefi.nix
    ../../modules/roles/server.nix

    ../../modules/services/tailscale.nix
    ../../modules/services/traefik.nix
    ../../modules/services/apps.nix
  ];

  networking.hostName = "penguen";

  system.stateVersion = "26.05";
}
