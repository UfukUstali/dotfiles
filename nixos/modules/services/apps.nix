# Runs apps deployed from elsewhere, without a rebuild of this system. An app's deploy:
#   - copies a Nix build with `bin/start` into the store and points the Nix profile
#     /nix/var/nix/profiles/apps/<name> at it;
#   - links the build's Traefik routes into /var/lib/traefik-routes (traefik.nix);
#   - restarts app@<name>.
# Apps listen on loopback, where only Traefik reaches them. The values an app needs before it
# can ask for the rest go in /var/lib/secrets/<name>.env.
{ ... }:

let
  deployUser = "ufuk";
  # Inside Nix's own profiles directory, so garbage collection keeps every generation's build.
  profiles = "/nix/var/nix/profiles/apps";
in
{
  # Deploys copy unsigned store paths, which only trusted users may add.
  nix.settings.trusted-users = [ deployUser ];

  systemd.tmpfiles.rules = [
    "d ${profiles} 0755 ${deployUser} users - -"
    "d /var/lib/secrets 0700 root root - -"
  ];

  systemd.services."app@" = {
    description = "App %i";
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    # An app that keeps failing is retried until it starts, however long that takes.
    startLimitIntervalSec = 0;
    serviceConfig = {
      ExecStart = "${profiles}/%i/bin/start";
      EnvironmentFile = "/var/lib/secrets/%i.env";
      DynamicUser = true;
      User = "app-%i";
      ProtectHome = true;
      Restart = "always";
      RestartSec = 2;
    };
  };

  # App instances aren't enabled anywhere, so at boot this starts every app that has a profile.
  systemd.services.apps = {
    description = "Start every deployed app";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      for profile in ${profiles}/*; do
        case "$profile" in
          # A profile's generations sit beside it as <name>-<number>-link.
          *-[0-9]*-link) continue ;;
        esac
        [ -e "$profile/bin/start" ] || continue
        systemctl start --no-block "app@''${profile##*/}.service"
      done
    '';
  };

  # Lets deploys manage the apps without sudo.
  security.polkit.enable = true;
  security.polkit.extraConfig = ''
    polkit.addRule(function (action, subject) {
      if (
        action.id == "org.freedesktop.systemd1.manage-units" &&
        subject.user == "${deployUser}" &&
        /^app@[a-z0-9-]+\.service$/.test(action.lookup("unit")) &&
        ["start", "stop", "restart"].indexOf(action.lookup("verb")) >= 0
      ) {
        return polkit.Result.YES;
      }
    });
  '';
}
