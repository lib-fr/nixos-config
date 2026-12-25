# Two servers watching each other with modules/status.nix: a service that
# stops shows on both pages, and a page still answers when the other server
# is gone.
#   nix build .#checks.x86_64-linux.status -L
{ ... }:
let
  web = host: {
    url = "http://${host}/";
    conditions = [ "[STATUS] == 200" ];
  };
  servers = {
    lbv = {
      local."Site (web)" = web "127.0.0.1";
      public."Site (web)" = web "lbv";
    };
    vps = {
      local."Site (web)" = web "127.0.0.1";
      public."Site (web)" = web "vps";
    };
  };
  node =
    self: peer:
    { lib, ... }:
    {
      imports = [ ../modules/status.nix ];
      services.librStatus = {
        enable = true;
        inherit self peer servers;
        interval = "2s";
        peerUrl = "http://${peer}:8090";
      };
      # Straight to Gatus: nginx and the certificates are each machine's.
      services.gatus.settings.web.address = lib.mkForce "0.0.0.0";
      networking.firewall.allowedTCPPorts = [
        80
        8090
      ];
      services.nginx = {
        enable = true;
        virtualHosts.default.locations."/".return = "200 ok";
      };
    };
in
{
  name = "libr-status";

  nodes = {
    lbv = node "lbv" "vps";
    vps = node "vps" "lbv";
  };

  testScript = ''
    import json

    GROUPS = ["lbv local", "lbv depuis vps", "vps local", "vps depuis lbv"]

    def states(machine):
        page = json.loads(machine.succeed("curl -sf http://127.0.0.1:8090/api/v1/endpoints/statuses"))
        return {e["group"]: e["results"][-1]["success"] for e in page if e["results"]}

    def wait_for(machine, expected):
        def check(_):
            seen = states(machine)
            machine.log(f"{seen}")
            return seen == expected
        retry(check, 200)

    start_all()
    for machine in (lbv, vps):
        machine.wait_for_unit("gatus.service")
        machine.wait_for_open_port(8090)

    with subtest("both pages show every group, green"):
        for machine in (lbv, vps):
            wait_for(machine, {g: True for g in GROUPS})

    with subtest("a service stopped on vps is red on both pages, and only it"):
        vps.succeed("systemctl stop nginx")
        for machine in (lbv, vps):
            wait_for(machine, {g: g.startswith("lbv") for g in GROUPS})

    with subtest("without vps, lbv still answers and knows its own state"):
        vps.crash()
        wait_for(lbv, {g: g == "lbv local" for g in GROUPS})
  '';
}
