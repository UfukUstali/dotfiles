# Traefik on the host: the edge for the apps in apps.nix, which it reaches on loopback.
# Routes come from the watched directory /var/lib/traefik-routes. NixOS links nixos.toml into it
# from services.traefik.dynamicConfigOptions, and each deployed app links its own file.
# Tenants' domains come from the URL in the environment file, which names the app serving each.
{ config, pkgs, ... }:

let
  cfg = config.services.traefik;
  format = pkgs.formats.toml { };
  routes = "/var/lib/traefik-routes";
  # Both entry points keep this from nar-eksisi's Traefik.
  http.aliasHeadersStrategy = "delete";
  # Domains are proven over DNS, so a certificate can be issued before its domain points here,
  # and for wildcards.
  acme = {
    email = "ustaliufuk73@gmail.com";
    storage = "${cfg.dataDir}/acme.json";
    caServer = "https://acme-v02.api.letsencrypt.org/directory";
    dnsChallenge = {
      provider = "hetzner";
      resolvers = [
        "1.1.1.1:53"
        "8.8.8.8:53"
      ];
      # Hetzner's name servers nearest to us answer with a new record well before the ones
      # Let's Encrypt asks, which then finds nothing and fails the challenge.
      propagation.delayBeforeChecks = "60s";
    };
  };
in
{
  services.traefik = {
    enable = true;
    # HETZNER_API_TOKEN for the DNS challenge, and where to read the tenants' routes with which
    # secret. The static file below takes the last two from it.
    environmentFiles = [ "/var/lib/secrets/traefik.env" ];
    staticConfigOptions = {
      global = {
        checkNewVersion = false;
        sendAnonymousUsage = false;
      };
      log.level = "INFO";
      entryPoints = {
        web = {
          address = ":80";
          http = http // {
            redirections.entryPoint = {
              to = "websecure";
              scheme = "https";
            };
          };
        };
        websecure = {
          address = ":443";
          inherit http;
          # HTTP/3 over UDP beside HTTP/2 and 1.1 over TCP. Responses advertise it, and clients
          # that can't reach it stay on TCP.
          http3.advertisedPort = 443;
        };
      };
      certificatesResolvers = {
        # Our own domains.
        production.acme = acme;
        # Domains other people own. They delegate the challenge's record to a zone of ours, so
        # the same provider proves them.
        customdomain.acme = acme;
      };
      providers.file = {
        directory = routes;
        watch = true;
      };
      # When the URL doesn't answer, the routes it last gave stay.
      providers.http = {
        endpoint = "\${TENANT_ROUTES_URL}";
        headers.Authorization = "Bearer \${TENANT_ROUTES_SECRET}";
        pollInterval = "15s";
      };
    };
    # The module's own static file points the file provider at a single file, which leaves no
    # place for the apps' routes, so this one is generated from the options as they are.
    staticConfigFile = format.generate "traefik.toml" cfg.staticConfigOptions;
    dynamicConfigOptions.tls.options.default = {
      minVersion = "VersionTLS12";
      # Names without a certificate are refused instead of answered with a self-signed one.
      sniStrict = true;
    };
  };

  systemd.tmpfiles.rules = [
    # Wheel members deploy apps.
    "d ${routes} 0775 root wheel - -"
    "L+ ${routes}/nixos.toml - - - - ${format.generate "nixos.toml" cfg.dynamicConfigOptions}"
  ];

  networking.firewall.allowedTCPPorts = [
    80
    443
  ];
  networking.firewall.allowedUDPPorts = [ 443 ];
}
