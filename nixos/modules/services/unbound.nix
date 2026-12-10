# Local validating DNS resolver forwarding over TLS to Cloudflare, with a few
# split-horizon zones. Hosts using this should set:
#   networking.nameservers = [ "127.0.0.1" ];
#   networking.networkmanager.dns = "none";
{ pkgs, ... }:

{
  # On resume the network route isn't up yet, so restarting unbound at that
  # moment just fails to reach the upstream (can't prime the DNSSEC trust
  # anchor) and marks it down in the infra cache for infra-host-ttl. Restarting
  # on the resume event is therefore a race. Instead, restart unbound when
  # NetworkManager reports the connection is actually up, and keep infra-host-ttl
  # short so unbound also recovers on its own if a restart is ever missed.
  #
  # Only react to the real uplink: at boot every virtual interface (lo, docker,
  # libvirt, tailscale bridges) fires its own "up", and restarting on each one
  # trips unbound's start limit and leaves it failed.
  networking.networkmanager.dispatcherScripts = [
    {
      type = "basic";
      source = pkgs.writeShellScript "unbound-restart-on-net-up" ''
        case "$2" in
          up)
            case "$(${pkgs.networkmanager}/bin/nmcli -g GENERAL.TYPE device show "$1" 2>/dev/null)" in
              wifi | ethernet) ;;
              *) exit 0 ;;
            esac
            ;;
          connectivity-change)
            [ "$CONNECTIVITY_STATE" = FULL ] || exit 0
            ;;
          *) exit 0 ;;
        esac
        ${pkgs.systemd}/bin/systemctl try-restart unbound.service
      '';
    }
  ];

  # Watchdog for the cases the dispatcher misses: every 30s, resolve a random
  # name through unbound. If that fails while the upstream is reachable over
  # TCP, unbound is wedged (e.g. failed trust-anchor priming), so restart it.
  # If the upstream is unreachable too, the network itself is down and a
  # restart would just fail again, so leave it to the dispatcher.
  systemd.services.unbound-watchdog = {
    description = "Restart unbound when it stops resolving";
    after = [ "unbound.service" ];
    serviceConfig.Type = "oneshot";
    path = with pkgs; [ dnsutils coreutils systemd bash ];
    script = ''
      resolves() {
        status=$(dig +time=3 +tries=1 @127.0.0.1 "wd-$RANDOM$RANDOM.cloudflare.com" A \
          | sed -n 's/.*status: \([A-Z]*\).*/\1/p')
        [ "$status" = NOERROR ] || [ "$status" = NXDOMAIN ]
      }
      upstream_reachable() {
        timeout 3 bash -c 'exec 3<>/dev/tcp/1.1.1.1/853' 2>/dev/null \
          || timeout 3 bash -c 'exec 3<>/dev/tcp/1.0.0.1/853' 2>/dev/null
      }

      systemctl is-active --quiet unbound.service || exit 0

      # Give a fresh (re)start time to prime before judging it.
      started=$(date -d "$(systemctl show -P ActiveEnterTimestamp unbound.service)" +%s)
      [ $(( $(date +%s) - started )) -ge 60 ] || exit 0

      resolves && exit 0
      sleep 5
      resolves && exit 0

      if ! upstream_reachable; then
        echo "unbound not resolving, but upstream unreachable too; network is down, not restarting"
        exit 0
      fi

      echo "unbound not resolving while upstream is reachable; restarting"
      systemctl restart unbound.service
    '';
  };

  systemd.timers.unbound-watchdog = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "2min";
      OnUnitActiveSec = "30s";
      AccuracySec = "5s";
    };
  };

  services.unbound = {
    enable = true;
    settings = {
      server = {
        interface = [ "127.0.0.1" "::1" ];
        access-control = [
          "127.0.0.0/8 allow"
          "::1 allow"
        ];
        qname-minimisation = "yes";
        prefetch = "yes";
        hide-identity = "yes";
        hide-version = "yes";
        # Retry upstreams marked unreachable after 60s instead of 15m.
        infra-host-ttl = 60;
      };

      forward-zone = [
        {
          name = ".";
          forward-addr = [
            "1.1.1.1@853"
            "1.0.0.1@853"
          ];
          forward-tls-upstream = "yes";
        }
        {
          name = "youtrack.mni.thm.de";
          forward-addr = [ "192.168.186.83" ];
        }
        {
          name = "ts.net.";
          forward-addr = [ "100.100.100.100" ];
        }
      ];
    };
  };
}
