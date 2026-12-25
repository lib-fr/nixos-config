# What the status page (modules/status.nix) checks on each server. `local`
# runs on the server itself, `public` on the other one, through the internet.
let
  http = url: status: {
    inherit url;
    conditions = [ "[STATUS] == ${toString status}" ];
  };
  # Also red a week before the certificate expires: renewals failing in
  # silence show here first.
  https = url: status: {
    inherit url;
    conditions = [
      "[STATUS] == ${toString status}"
      "[CERTIFICATE_EXPIRATION] > 168h"
    ];
  };
  tcp = address: {
    url = "tcp://${address}";
    conditions = [ "[CONNECTED] == true" ];
  };
  tls = address: {
    url = "tls://${address}";
    conditions = [
      "[CONNECTED] == true"
      "[CERTIFICATE_EXPIRATION] > 168h"
    ];
  };
in
{
  lbv = {
    local = {
      "Cabanon" = http "http://127.0.0.1:3000/health" 200;
      # No signature, hence 403: it answers.
      "Cabanon fichiers (S3)" = http "http://127.0.0.1:3920/" 403;
      "Garage" = http "http://127.0.0.1:3903/health" 200;
      "PostgreSQL" = tcp "127.0.0.1:5432";
      "Ollama" = http "http://127.0.0.1:11434/" 200;
      "Transcription" = http "http://127.0.0.1:8178/health" 200;
      "Recherche web" = http "http://127.0.0.1:8888/healthz" 200;
      # Asks for a login, hence 401.
      "Registre des apps" = http "http://127.0.0.1:5000/v2/" 401;
    };
    public = {
      "Cabanon" = https "https://cabanon.libr.fr/health" 200;
      # Every app has a host of its own; signed out, it answers 401.
      "Cabanon apps" = https "https://code.cabanon.libr.fr/" 401;
      "Cabanon fichiers (S3)" = https "https://s3.cabanon.libr.fr/" 403;
      # One address family can fail alone, and HTTPS checks take whichever
      # answers. The addresses of the DNS records of cabanon.libr.fr.
      "Connexion IPv4" = tcp "90.9.53.93:443";
      "Connexion IPv6" = tcp "[2a01:cb15:8524:c400:acd4:4fa9:9611:f92f]:443";
      "Page de statut" = https "https://lbv.libr.fr/health" 200;
    };
  };

  vps = {
    local = {
      "Nextcloud" = {
        url = "https://127.0.0.1/status.php";
        headers.Host = "nextcloud.libr.fr";
        client.insecure = true;
        conditions = [
          "[STATUS] == 200"
          "[BODY].maintenance == false"
        ];
      };
      "Bitwarden" = http "http://127.0.0.1:8222/alive" 200;
      "Comptes (Kanidm)" = http "https://127.0.0.1:8443/status" 200 // {
        client.insecure = true;
      };
      "Mail reception (SMTP)" = tcp "127.0.0.1:25";
      "Mail envoi (SMTPS)" = tcp "127.0.0.1:465";
      "Mail lecture (IMAPS)" = tcp "127.0.0.1:993";
      "PostgreSQL" = tcp "127.0.0.1:5432";
      "Resolveur DNS" = {
        url = "127.0.0.1";
        dns = {
          query-name = "libr.fr";
          query-type = "A";
        };
        conditions = [ "[DNS_RCODE] == NOERROR" ];
      };
      "Le projet de vie" = http "http://127.0.0.1:8000/" 200;
      "Bgremove" = http "http://127.0.0.1:8001/" 200;
      "Repartition des classes" = http "http://127.0.0.1:5000/" 200;
    };
    public = {
      "Site libr.fr" = https "https://libr.fr/" 200;
      "Nextcloud" = https "https://nextcloud.libr.fr/status.php" 200;
      "Bitwarden" = https "https://bitwarden.libr.fr/alive" 200;
      "Comptes (Kanidm)" = https "https://idm.libr.fr/status" 200;
      # Not port 25: home internet providers block it going out.
      "Mail envoi (SMTPS)" = tls "mail.libr.fr:465";
      "Mail lecture (IMAPS)" = tls "mail.libr.fr:993";
      "Le projet de vie" = https "https://le-projet-de-vie.libr.fr/" 200;
      "Bgremove" = https "https://bgremove.libr.fr/" 200;
      "Repartition des classes" = https "https://repartition.libr.fr/" 200;
      "Site jeme" = https "https://jeme.libr.fr/" 200;
      "Site michaelmercier.fr" = http "http://michaelmercier.fr/" 200;
      "Connexion IPv4" = tcp "176.10.125.101:443";
      "Connexion IPv6" = tcp "[2a0b:7140:4:1:5054:ff:fe2d:accf]:443";
      "Page de statut" = https "https://vps.libr.fr/health" 200;
    };
  };
}
