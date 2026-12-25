# Two servers watching each other with modules/status.nix: a service that
# stops shows on both pages, and a page still answers when the other server
# is gone. Phones get an alert from each server that saw it, and can only read.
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
        virtualHost = "default";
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
        # Both headers set, as on lbv.
        recommendedProxySettings = true;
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

    def alerts(machine):
        out = machine.succeed("curl -sf 'http://127.0.0.1:2586/alertes/json?poll=1'")
        return [json.loads(line)["title"] for line in out.splitlines()]

    def wait_for_alert(machine, group):
        def check(_):
            seen = alerts(machine)
            machine.log(f"{seen}")
            return any(group in title for title in seen)
        retry(check, 60)

    start_all()
    for machine in (lbv, vps):
        machine.wait_for_unit("gatus.service")
        machine.wait_for_open_port(8090)

    with subtest("both pages show every group, green"):
        for machine in (lbv, vps):
            wait_for(machine, {g: True for g in GROUPS})

    with subtest("phones read alerts through nginx, and nobody sends any"):
        for machine in (lbv, vps):
            machine.wait_for_unit("ntfy-sh.service")
            machine.wait_for_open_port(2586)
        lbv.succeed("curl -sf http://vps/alertes/auth")
        lbv.succeed("curl -sf 'http://vps/alertes/json?poll=1'")
        ws = "-H 'Connection: Upgrade' -H 'Upgrade: websocket' -H 'Sec-WebSocket-Version: 13' -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ=='"
        # An open subscription only ends with curl's timeout (28).
        _, answer = lbv.execute(f"curl -s -i -m 3 {ws} http://vps/alertes/ws | head -n 1")
        assert "101 Switching Protocols" in answer, answer
        lbv.fail("curl -sf -d fake http://vps/alertes/json")
        for path in ("alertes", "alertes/publish?message=fake", "alertes/send?message=fake"):
            lbv.execute(f"curl -s http://vps/{path}")
            lbv.execute(f"curl -s -d fake http://vps/{path}")
        assert alerts(vps) == [], alerts(vps)

    with subtest("a service stopped on vps is red on both pages, and only it"):
        vps.succeed("systemctl stop nginx")
        for machine in (lbv, vps):
            wait_for(machine, {g: g.startswith("lbv") for g in GROUPS})

    with subtest("each server alerts about what it saw itself"):
        wait_for_alert(vps, "vps local")
        wait_for_alert(lbv, "vps depuis lbv")
        assert not any("vps local" in title for title in alerts(lbv)), alerts(lbv)

    with subtest("without vps, lbv still answers and knows its own state"):
        vps.crash()
        wait_for(lbv, {g: g == "lbv local" for g in GROUPS})
  '';
}
