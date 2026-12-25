# The status page of libr.fr, on every server: https://status.libr.fr, and
# each server's own at https://{server}.libr.fr.
#
# Each server runs Gatus and checks its own services on loopback ("lbv
# local") and the other server's through the internet ("vps depuis lbv").
# What only the other server can see is read from its Gatus, one check at a
# time, so both pages show the same four groups and either is enough when the
# other server is down. A server that cannot be reached turns its copied
# checks red too: its "Page de statut" check tells the two cases apart.
#
# Not Gatus' own `remote.instances`: its answer includes what it fetched
# itself, so two servers reading each other would never stop.
#
# Alerts go to phones through an ntfy on each server, which the ntfy app
# subscribes to (topic `alertes` of both): no third party, and a server that
# is down is announced by the other. Copied checks raise none, the server
# they come from does.
{
  config,
  lib,
  ...
}:
let
  inherit (lib) mkOption types;
  cfg = config.services.librStatus;

  localGroup = server: "${server} local";
  fromGroup = server: from: "${server} depuis ${from}";

  # As config/key/key.go in Gatus makes them.
  sanitize =
    s:
    lib.replaceStrings [
      "/"
      "_"
      "."
      ","
      " "
      "#"
      "+"
      "&"
    ] (lib.genList (_: "-") 8) (lib.toLower s);
  keyOf = group: name: "${sanitize group}_${sanitize name}";

  alertTopic = "alertes";

  # Failing three times in a row, then passing twice.
  alert = priority: [
    {
      type = "ntfy";
      failure-threshold = 3;
      success-threshold = 2;
      send-on-resolved = true;
      provider-override = { inherit priority; };
    }
  ];
  loud = 4;
  # Shown, without sound or vibration.
  silent = 2;
  # A server that is down fails all its public checks at once: these ring,
  # the others follow in silence.
  ringing = [
    "Connexion IPv4"
    "Connexion IPv6"
    "Page de statut"
  ];

  # The page is public: no addresses of what listens on loopback.
  localCheck =
    server: name: check:
    {
      inherit name;
      group = localGroup server;
      alerts = alert loud;
      inherit (cfg) interval;
      ui = {
        hide-url = true;
        hide-hostname = true;
        hide-port = true;
        hide-errors = true;
      };
    }
    // check;

  publicCheck =
    server: from: name: check:
    {
      inherit name;
      group = fromGroup server from;
      alerts = alert (if lib.elem name ringing then loud else silent);
      inherit (cfg) interval;
    }
    // check;

  # The last result of one of the peer's checks.
  copiedCheck = group: name: _: {
    inherit name group;
    url = "${cfg.peerUrl}/api/v1/endpoints/${keyOf group name}/statuses?page=1&pageSize=1";
    inherit (cfg) interval;
    conditions = [
      "[STATUS] == 200"
      "[BODY].results[0].success == true"
    ];
    ui.hide-url = true;
  };

  checksOf = server: cfg.servers.${server};
in
{
  options.services.librStatus = {
    enable = lib.mkEnableOption "the libr.fr status page";
    self = mkOption {
      type = types.str;
      description = "This server's name in `servers`.";
    };
    peer = mkOption {
      type = types.str;
      description = "The other server's name in `servers`.";
    };
    peerUrl = mkOption {
      type = types.str;
      default = "https://${cfg.peer}.libr.fr";
      defaultText = lib.literalExpression ''"https://''${peer}.libr.fr"'';
      description = "Where the other server's status page answers.";
    };
    port = mkOption {
      type = types.port;
      default = 8090;
      description = "The port Gatus listens on, on 127.0.0.1.";
    };
    ntfyPort = mkOption {
      type = types.port;
      default = 2586;
      description = "The port ntfy listens on, on 127.0.0.1.";
    };
    virtualHost = mkOption {
      type = types.str;
      default = "status.libr.fr";
      description = "The nginx virtual host phones read alerts from.";
    };
    interval = mkOption {
      type = types.str;
      default = "1m";
      description = "How often each check runs.";
    };
    servers = mkOption {
      type = types.attrsOf (types.attrsOf (types.attrsOf types.attrs));
      default = import ../lib/status-checks.nix;
      defaultText = lib.literalExpression "import ../lib/status-checks.nix";
      description = ''
        For each server, its `local` checks (run by itself) and its `public`
        ones (run by the other server): Gatus endpoints by name. Both servers
        need the same value.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    services.gatus = {
      enable = true;
      settings = {
        web = {
          address = "127.0.0.1";
          inherit (cfg) port;
        };
        storage = {
          type = "sqlite";
          path = "/var/lib/gatus/data.db";
          caching = true;
        };
        ui = {
          title = "État des services libr.fr";
          header = "libr.fr";
          dashboard-heading = "État des services libr.fr";
          dashboard-subheading = "Page servie par ${cfg.self}";
          description = "État des services de libr.fr, vu de chaque serveur";
          default-sort-by = "group";
        };
        alerting.ntfy = {
          topic = alertTopic;
          url = "http://127.0.0.1:${toString cfg.ntfyPort}";
          click = "https://${cfg.self}.libr.fr";
        };
        endpoints =
          lib.mapAttrsToList (localCheck cfg.self) (checksOf cfg.self).local
          ++ lib.mapAttrsToList (publicCheck cfg.peer cfg.self) (checksOf cfg.peer).public
          ++ lib.mapAttrsToList (copiedCheck (localGroup cfg.peer)) (checksOf cfg.peer).local
          ++ lib.mapAttrsToList (copiedCheck (fromGroup cfg.self cfg.peer)) (checksOf cfg.self).public;
      };
    };

    services.ntfy-sh = {
      enable = true;
      settings = {
        base-url = "https://${cfg.self}.libr.fr";
        listen-http = "127.0.0.1:${toString cfg.ntfyPort}";
        behind-proxy = true;
        web-root = "disable";
        # A phone that was offline gets what it missed.
        cache-duration = "24h";
      };
    };
    # Reading only: the alerts say no more than the public page, but only
    # Gatus, on loopback, may send some. ntfy also publishes on GET
    # (/alertes/publish), hence the list of paths.
    services.nginx.virtualHosts.${cfg.virtualHost}.locations."~ ^/${alertTopic}/(json|sse|raw|ws|auth)$" =
      {
        proxyPass = "http://127.0.0.1:${toString cfg.ntfyPort}";
        proxyWebsockets = true;
        extraConfig = ''
          limit_except GET { deny all; }
          proxy_buffering off;
          proxy_read_timeout 10m;
        '';
      };
    systemd.services.ntfy-sh.serviceConfig.MemoryMax = "100M";

    # Never at the expense of what it watches (the VPS has 2 GB of memory).
    systemd.services.gatus.serviceConfig.MemoryMax = "200M";
  };
}
