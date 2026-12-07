{
  config,
  lib,
  pkgs,
  leProjetDeVie,
  ...
}:
let
  webPort = 80;
  webSslPort = 443;
  myKeys = [
    ../../keys/id_rsa_oursbook.pub
    ../../keys/id_rsa_vps_passless.pub
  ];
  bitwardenFQDN = "bitwarden.libr.fr";
  nextcloudFQDN = "nextcloud.libr.fr";
  # The domain Kanidm manages must be a suffix of the origin's host, so
  # `idm.libr.fr` rather than `libr.fr`.
  idmFQDN = "idm.libr.fr";

  # Both of these have to match what a running Kanidm returns over LDAP, which
  # is the one thing building the configuration cannot check. They are computed
  # by ../../lib/kanidm-ldap.nix, which tests/kanidm-ldap.nix asserts against a
  # real server -- see `nix build .#checks.x86_64-linux.kanidm-ldap`.
  inherit (import ../../lib/kanidm-ldap.nix { inherit lib; }) baseDNOf groupDNOf;
  nextcloudOidc = import ../../lib/nextcloud-oidc.nix { inherit lib; };
  oidcClientId = "nextcloud";
  idmBaseDN = baseDNOf idmFQDN;
  # Gating the mail filters on group membership means being a person in Kanidm
  # is not by itself enough to collect mail -- only members of `mail_users` are.
  mailGroupDN = groupDNOf idmFQDN "mail_users";

  # Whether Dovecot/Postfix authenticate against Kanidm over LDAP.
  #
  # This has to stay false until `/data/keys/kanidm-mailserver-token` exists,
  # because Dovecot loads it as a systemd credential and refuses to start
  # otherwise -- and the token can only be minted once Kanidm is running:
  #
  #   kanidm login --name idm_admin
  #   kanidm service-account create mailserver "Mail Server" idm_admins --name idm_admin
  #   kanidm group add-members idm_people_pii_read mailserver --name idm_admin
  #   kanidm service-account api-token generate --name idm_admin \
  #       mailserver dovecot --read-only
  #   # write the printed token, with no trailing newline, to
  #   # /data/keys/kanidm-mailserver-token (chmod 400), then flip this to true
  #
  # Existing `mailserver.accounts` keep working either way: simple-nixos-mailserver
  # gives declarative users priority over LDAP ones, so mailboxes can be moved
  # across one at a time rather than in a big bang.
  mailUsesLdap = false;

  # Mail identities that belong to a service or a role rather than a person.
  #
  # They are deliberately NOT in the roster on the server: that file is personal
  # data merged into Kanidm, and these have no person behind them. Keeping them
  # here means they never get an SSO login, never need a credential reset or a
  # POSIX password, and stay declarative for good -- which is also why they are
  # unaffected by every phase of the LDAP migration.
  #
  # `nextcloud` and `bitwarden` are SMTP senders for those two services and are
  # never read by anyone. `labelleverte` is a role mailbox that people do read,
  # over IMAP, with the shared password below.
  serviceAccounts = {
    "labelleverte@libr.fr" = {
      passwordFile = "/data/keys/labelleverte-at-libr-dot-fr";
      aliases = [ "lbv@libr.fr" ];
    };
    "nextcloud@libr.fr" = {
      passwordFile = "/data/keys/nextcloud-at-libr-dot-fr";
      aliases = [ "ne-pas-repondre@libr.fr" ];
    };
    "bitwarden@libr.fr" = {
      passwordFile = "/data/keys/bitwarden-at-libr-dot-fr";
      # Shared with nextcloud@ above, as it was before this split.
      aliases = [ "ne-pas-repondre@libr.fr" ];
    };
  };
  serviceMailAccounts = lib.mapAttrs (_: account: {
    hashedPasswordFile = account.passwordFile;
    inherit (account) aliases;
  }) serviceAccounts;

  # People who still authenticate against a password file rather than Kanidm.
  # Delete an entry here only once that person's maildir has been moved to
  # /data/vmail/ldap/<entryuuid> -- until then this block is what actually
  # serves their mail, and removing it early loses them access, not data.
  humanAccounts = {
    "mickours@libr.fr" = {
      hashedPasswordFile = "/data/keys/mickours-at-libr-dot-fr";
      aliases = [
        "michael.mercier@libr.fr"
        "michael@libr.fr"
        "m@libr.fr"
        "mm@libr.fr"
        "info@libr.fr"
        "postmaster@libr.fr"
        "abuse@libr.fr"
        "admin@libr.fr"
        "contact@libr.fr"
      ];
    };
    "marine.mercier@libr.fr" = {
      hashedPasswordFile = "/data/keys/marine-mercier-at-libr-dot-fr";
      aliases = [ "marine@libr.fr" ];
    };
    "simon.mercier@libr.fr" = {
      hashedPasswordFile = "/data/keys/simon-mercier-at-libr-dot-fr";
      aliases = [ "simon@libr.fr" ];
    };
  };

  facerecognition = pkgs.callPackage ../../pkgs/nextcloud-app-facerecognition { };
in
{
  system.stateVersion = "26.05";
  nix.settings.trusted-users = [ "@wheel" ];

  # Needed for rsync backups
  programs.zsh.enable = true;

  imports = [
    # Include the results of the hardware scan.
    ./hardware-configuration.nix
    # Common config
    ../../modules/common.nix
  ];

  services.le-projet-de-vie = {
    enable = true;
    nginx = {
      enable = true;
      hostName = "le-projet-de-vie.libr.fr";
    };
    package = leProjetDeVie.default;
  };
  # Use the GRUB 2 boot loader.
  boot.loader.grub.enable = true;
  # Define on which hard drive you want to install Grub.
  boot.loader.grub.device = "/dev/vda"; # or "nodev" for efi only

  # Enable the OpenSSH daemon.
  services.openssh.enable = true;
  services.openssh.settings.PermitRootLogin = "yes";
  services.openssh.settings.PasswordAuthentication = false;
  environments.mickours.common = {
    enable = true;
    keyFiles = myKeys;
  };
  # Add root access to mmercier
  users.users.root.openssh.authorizedKeys.keyFiles = myKeys;
  users.users.root.shell = pkgs.zsh;

  time.timeZone = "Europe/Paris";

  # Avoid using to much space with the logs
  services.journald.settings.Journal.SystemMaxUse = "100M";

  # Common config
  lib.environments.mickours.common.enable = true;

  # Let's encrypt security settings of ACME
  security.acme.defaults.email = "admin@libr.fr";
  security.acme.acceptTerms = true;
  security.acme.certs = {
    "libr.fr" = {
      webroot = "/var/lib/acme/acme-challenge/";
      email = "admin@libr.fr";
      # Served by nginx too (the `libr.fr` vhost). Postfix and Dovecot load
      # it as root, so they do not need the group.
      group = "nginx";
      extraDomainNames = [
        "mail.libr.fr"
        "www.libr.fr"
      ];
    };
  };

  #*************#
  #    Nginx    #
  #*************#

  services.nginx = {
    enable = true;
    appendHttpConfig = ''
      server_names_hash_bucket_size 64;
    '';
    virtualHosts = {
      # Dynamic keys cannot be repeated across attribute paths, so these are
      # merged into one attrset rather than written as two dotted assignments.
      "${nextcloudFQDN}" = {
        forceSSL = true;
        enableACME = true;
      };

      # Without a vhost of their own, these names fell through to the first
      # one (bgremove) and got its certificate. This also serves the HTTP-01
      # challenges of the `libr.fr` certificate, which Postfix and Dovecot use.
      "libr.fr" = {
        serverAliases = [
          "www.libr.fr"
          "mail.libr.fr"
        ];
        useACMEHost = "libr.fr";
        forceSSL = true;
        root = ./www;
      };

      "bgremove.libr.fr".forceSSL = true;
      "bgremove.libr.fr".enableACME = true;

      "${bitwardenFQDN}".enableACME = true;

      # Kanidm speaks HTTPS on its own socket (it has no plaintext mode, and it
      # needs a real certificate for LDAPS anyway), so this proxies TLS to TLS.
      # nginx does not verify the backend certificate by default, which is what
      # we want for a 127.0.0.1 hop where the name would never match.
      "${idmFQDN}" = {
        forceSSL = true;
        enableACME = true;
        locations."/" = {
          proxyPass = "https://127.0.0.1:8443";
          proxyWebsockets = true;
        };
      };

      "michaelmercier.fr" = {
        locations."/" = {
          root = "/data/public/mmercier/website";
        };
        # Static file serving
        locations."/files/" = {
          root = "/data/public/mmercier";
          extraConfig = ''
            autoindex on;
          '';
        };
      };
      "jeme.libr.fr" = {
        forceSSL = true;
        enableACME = true;
        locations."/" = {
          root = "/data/public/beatrice/website";
        }; # Static file serving
        locations."/files/" = {
          root = "/data/public/beatrice";
          extraConfig = ''
            autoindex on;
          '';
        };
      };
    };
  };

  #*******************************#
  #   Kanidm -- SSO / directory   #
  #*******************************#

  # Kanidm is both the OIDC provider (Nextcloud, Vaultwarden) and the LDAP
  # directory (Dovecot, Postfix). It terminates TLS itself on both sockets, so
  # it reads the very same ACME certificate nginx serves for idm.libr.fr:
  # ownership of that cert moves to the kanidm group and nginx is added to it,
  # since both daemons need to read the key.
  security.acme.certs."${idmFQDN}" = {
    group = "kanidm";
    reloadServices = [ "kanidm.service" ];
  };
  users.users.nginx.extraGroups = [ "kanidm" ];

  # Ownership of the SSO secrets is declared rather than left to a README.
  # Without this the first deploy cannot work: `kanidm` does not exist until
  # activation creates it, yet kanidm.service needs to read these files during
  # that same activation. systemd-tmpfiles-resetup runs before any unit starts,
  # so dropping the files in place as root is enough.
  #
  # The directory matters as much as the files. /data/keys is root-only, which
  # was invisible for years because every other consumer -- dovecot, postfix,
  # the mail password files -- reads it as root via LoadCredential. kanidm does
  # not: it reads its secrets as the `kanidm` user, and without the +x here it
  # gets EACCES on a file whose own mode is perfectly fine. 0711 grants
  # traversal without granting the ability to list the directory.
  #
  # `z` adjusts an existing path and is silently skipped otherwise, which is
  # what makes the mail token below harmless while `mailUsesLdap` is false.
  systemd.tmpfiles.settings."15-sso-secrets" =
    let
      kanidmSecret = {
        z = {
          user = "kanidm";
          group = "kanidm";
          mode = "0400";
        };
      };
    in
    {
      "/data/keys".z = {
        user = "root";
        group = "root";
        mode = "0711";
      };
      "/data/keys/kanidm-idm-admin-password" = kanidmSecret;
      "/data/keys/kanidm-persons.json" = kanidmSecret;
      "/data/keys/kanidm-oauth2-vaultwarden" = kanidmSecret;
      # Cabanon on lbv signs people in through Kanidm (Cabanon ADR 0062);
      # lbv holds the same secret.
      "/data/keys/kanidm-oauth2-cabanon" = kanidmSecret;
      # kanidm pushes this as the oauth2 basic secret; nextcloud-setup gets it
      # through LoadCredential, which systemd reads as root, so it needs no
      # group of its own.
      "/data/keys/kanidm-oauth2-nextcloud" = kanidmSecret;
      # Loaded as a systemd credential for dovecot and read by postfix-setup's
      # preStart, both as root.
      "/data/keys/kanidm-mailserver-token".z = {
        user = "root";
        group = "root";
        mode = "0400";
      };
    };

  # Both sockets listen on loopback only. Resolving the public name to
  # 127.0.0.1 lets Dovecot reach LDAPS and Nextcloud reach the discovery
  # document over the loopback while still presenting -- and validating -- a
  # certificate that matches the name.
  networking.hosts."127.0.0.1" = [ idmFQDN ];

  services.kanidm = {
    # `withSecretProvisioning` carries the out-of-tree patches that let the
    # oauth2 basic secrets and the idm_admin password below be provisioned from
    # files instead of being generated on every restart.
    package = pkgs.kanidmWithSecretProvisioning_1_12;

    server = {
      enable = true;
      settings = {
        domain = idmFQDN;
        origin = "https://${idmFQDN}";
        bindaddress = "127.0.0.1:8443";
        ldapbindaddress = "127.0.0.1:3636";
        tls_chain = "/var/lib/acme/${idmFQDN}/fullchain.pem";
        tls_key = "/var/lib/acme/${idmFQDN}/key.pem";
        # Sits behind nginx, so take the real client address from the proxy
        # rather than logging 127.0.0.1 for every request (it also feeds
        # rate-limiting and account lockout). Only loopback is trusted to
        # supply the header, since that is the only thing that can reach the
        # socket. `trust_x_forward_for` was the pre-1.11 spelling and is now
        # rejected at startup -- tests/kanidm-ldap.nix sets this too, so a
        # renamed key fails there instead of on the server.
        http_client_address_info."x-forward-for" = [
          "127.0.0.1"
          "::1"
        ];
        online_backup = {
          path = "/data/kanidm-backups";
          versions = 7;
        };
      };
    };

    # kanidm is also used as a client on the machine, to run `kanidm login`,
    # mint the mailserver API token, and hand out credential reset links.
    client.enable = true;
    client.settings.uri = "https://${idmFQDN}";

    provision = {
      enable = true;
      # Talks to the loopback socket directly, whose certificate is valid for
      # idmFQDN rather than for `localhost`.
      instanceUrl = "https://${idmFQDN}";
      acceptInvalidCerts = false;

      # Without this the idm_admin password is reset on every restart, which
      # would invalidate the credential-reset workflow mid-migration.
      idmAdminPasswordFile = "/data/keys/kanidm-idm-admin-password";

      groups = {
        nextcloud_users = { };
        nextcloud_admins = { };
        vaultwarden_users = { };
        mail_users = { };
        # Who may sign in to Cabanon (cabanon.libr.fr, on lbv), and who
        # administers it there; members come from kanidm-persons.json.
        cabanon_users = { };
        cabanon_admins = { };
      };

      # Names and addresses are personal data, so the roster is not in this
      # repo: it is merged in at runtime from a file on the server, using
      # kanidm-provision's own JSON schema. `persons.example.json` documents
      # the format. The module bind-mounts this path read-only into the unit,
      # which runs as `kanidm`; its ownership comes from the tmpfiles rules
      # above. Those run on deploy, so after editing the file by hand re-apply
      # them before restarting: `systemd-tmpfiles --create --prefix=/data/keys`.
      #
      # Two things to know about the merge. It is a deep merge that appends
      # lists, so the empty `members` declared above are filled in from the
      # file rather than replaced. And because `autoRemove` is on, whatever
      # this file says is authoritative: a person dropped from it is deleted
      # from Kanidm on the next restart. A missing file fails the unit instead,
      # which is the safer failure of the two.
      #
      # Setting this also switches off the module's group assertions, so a
      # misspelled group name in the file creates a stray group rather than
      # failing evaluation. Check `kanidm group list` after adding someone.
      extraJsonFile = "/data/keys/kanidm-persons.json";

      # Credentials are still never provisioned -- Kanidm has no way to set a
      # password. Each new person needs one reset link:
      #   kanidm person credential create-reset-token <name> --name idm_admin

      # The basic secrets below must be alphanumeric (`openssl rand -hex 32`),
      # never base64. RFC 6749 has clients URL-encode the secret in a Basic
      # header, and Vaultwarden does; Kanidm does not decode it, because it
      # assumes secrets it generated itself. So a `+`, `/` or `=` turns into
      # `%2B`, `%2F`, `%3D` on the way in and every token exchange is a 401
      # "Invalid OAuth2 client_id secret" -- with both copies byte-identical.
      # Nextcloud escapes this only because user_oidc prefers
      # client_secret_post, which Kanidm does decode.
      systems.oauth2 = {
        nextcloud = {
          displayName = "Nextcloud";
          originUrl = nextcloudOidc.redirectUriFor "https://${nextcloudFQDN}";
          originLanding = "https://${nextcloudFQDN}/";
          basicSecretFile = "/data/keys/kanidm-oauth2-nextcloud";
          # user_oidc maps accounts on `preferred_username`; the short name
          # matches the existing Nextcloud user IDs, whereas the default SPN
          # (`<name>@idm.libr.fr`) would create duplicates.
          preferShortUsername = true;
          scopeMaps.nextcloud_users = [
            "openid"
            "email"
            "profile"
          ];
        };

        # Cabanon on lbv. Its core trades the code itself, with PKCE, and
        # reads the groups claim to make cabanon_admins admins there.
        cabanon = {
          displayName = "Cabanon";
          originUrl = "https://cabanon.libr.fr/api/auth/sso/callback";
          originLanding = "https://cabanon.libr.fr/";
          basicSecretFile = "/data/keys/kanidm-oauth2-cabanon";
          # `ann` rather than `ann@idm.libr.fr`, as Cabanon usernames are.
          preferShortUsername = true;
          scopeMaps.cabanon_users = [
            "openid"
            "email"
            "profile"
            "groups"
          ];
        };

        vaultwarden = {
          displayName = "Vaultwarden";
          originUrl = "https://${bitwardenFQDN}/identity/connect/oidc-signin";
          originLanding = "https://${bitwardenFQDN}/";
          basicSecretFile = "/data/keys/kanidm-oauth2-vaultwarden";
          preferShortUsername = true;
          scopeMaps.vaultwarden_users = [
            "openid"
            "email"
            "profile"
          ];
        };
      };
    };
  };

  # The certificate has to exist before kanidm can bind its sockets, and the
  # provisioning step that runs after startup reaches the API back through
  # nginx, so order after both. acme-<cert> drops a self-signed placeholder on a
  # fresh machine, and the reloadServices above restarts kanidm once the real
  # certificate is issued.
  systemd.services.kanidm = {
    after = [
      "acme-${idmFQDN}.service"
      "nginx.service"
    ];
    wants = [ "acme-${idmFQDN}.service" ];
  };

  #****************#
  #   MailServer   #
  #****************#

  # Local recursive, DNSSEC-validating resolver for the mail server's DNS
  # blocklist lookups (public resolvers get refused). nixos-mailserver
  # enabled it implicitly until 26.11 (`localDnsResolver` removed), and
  # /etc/resolv.conf points at it.
  services.kresd.enable = true;

  mailserver = {
    enable = true;
    fqdn = "mail.libr.fr";
    domains = [
      "libr.fr"
      "michaelmercier.fr"
    ];

    x509.useACMEHost = "libr.fr";

    # Three kinds of mailbox live here, and they are migrating at different
    # speeds. `mkpasswd -m sha-512` makes the salted passwords.
    #
    # Declarative accounts take priority over LDAP ones, so anything left in
    # here keeps working untouched no matter how far the Kanidm migration has
    # got. That is what makes the move safe one mailbox at a time.
    accounts =
      # 1. People. Each of these disappears from here once their mailbox has
      #    moved to /data/vmail/ldap/<entryuuid> and Kanidm owns the identity.
      #    Until then the roster on the server and this block describe the same
      #    person twice, and this block wins.
      humanAccounts
      # 2. A person, but pinned here by a feature LDAP cannot express: catchAll
      #    has no equivalent in the LDAP path, so this one stays declarative
      #    even after the migration finishes.
      // {
        "me@michaelmercier.fr" = {
          hashedPasswordFile = "/data/keys/me-at-michaelmercier-dot-fr";
          catchAll = [ "michaelmercier.fr" ];
          aliases = [ "job@michaelmercier.fr" ];
        };
      }
      # 3. Service and role mailboxes -- see serviceAccounts in the let block.
      // serviceMailAccounts;

    # Use imap on port 993 and smtp on 587
    listeners.imap.enable = true;
    listeners.imaps.enable = true;
    # enableManageSieve = true;
    hierarchySeparator = "/";

    # Enable DKIM reporting
    dmarcReporting.enable = true;

    # manage data migration
    stateVersion = 4;

    # put everything in the /data folder to simplify backups
    storage.path = "/data/vmail";
    dkim.keyDirectory = "/data/dkim";

    # IMAP and SMTP cannot do an OIDC redirect, so mail clients keep using a
    # password -- what changes is where that password lives. Dovecot performs an
    # authentication bind against Kanidm (`attributes.password = null`), which
    # means Kanidm never hands out a hash and the person must be a POSIX account
    # with a POSIX password set:
    #
    #   kanidm person posix set <name> --name idm_admin
    #   kanidm person posix set-password <name>          # as the person
    #   kanidm system domain set-ldap-allow-unix-password-bind true --name admin
    #
    # That POSIX password is deliberately distinct from the person's SSO
    # credential: it is the mail app-password, and it is the only thing an
    # IMAP client ever sees.
    ldap = {
      enable = mailUsesLdap;
      uris = [ "ldaps://${idmFQDN}:3636" ];
      bind = {
        # Kanidm authenticates service accounts by API token rather than by
        # password: the literal DN `dn=token`, with the token as the secret.
        dn = "dn=token";
        passwordFile = "/data/keys/kanidm-mailserver-token";
      };
      base = idmBaseDN;
      scope = "sub";

      # The default pass filter is `<username attr>=%{user}`, which would let
      # someone log in with their bare account name. Everyone authenticates
      # with a full address today, and Postfix's sender check below only
      # recognises addresses, so accept nothing else -- a short-name login
      # would authenticate but then be unable to send.
      dovecot.passFilter = "(&(memberof=${mailGroupDN})(mail=%{user}))";
      dovecot.userFilter = "(mail=%{user})";
      # Which addresses Postfix accepts for delivery at all.
      postfix.filter = "(&(memberof=${mailGroupDN})(mail=%s))";

      attributes = {
        # Dovecot derives the mailbox path from this, so it must be the one
        # attribute that survives a rename: Kanidm's entry UUID.
        uuid = "entryuuid";
        # Only ever used as Postfix's `result_attribute`, which feeds
        # smtpd_sender_login_maps. `mail` is multi-valued in Kanidm, so a lookup
        # returns every address the person owns and each of their aliases is
        # accepted as a From: -- the LDAP equivalent of the `vaccounts` map that
        # the declarative accounts get.
        username = "mail";
        mail = "mail";
        # null keeps Dovecot on authentication binds -- see above.
        password = null;
      };
    };
  };

  ##***************#
  ##   NextCloud   #
  ##***************#

  services.nextcloud = {
    enable = true;
    package = pkgs.nextcloud35;
    home = "/data/nextcloud";
    hostName = nextcloudFQDN;
    https = true;
    # DB config
    # config.dbtype = "sqlite";
    config.dbtype = "pgsql";
    config.dbhost = "/run/postgresql";

    # Forces Nextcloud to use HTTPS
    settings = {
      default_phone_region = "FR";

      log_type = "file";

      mail_domain = "libr.fr";
      mail_from_address = "ne-pas-repondre";
      mail_smtpmode = "smtp";
      mail_smtphost = "mail.libr.fr";
      mail_smtpport = 465;
      mail_smtpsecure = "ssl";
      mail_smtpauth = true;
      mail_smtpname = "nextcloud@libr.fr";
      mail_smtptimeout = 30;
      mail_smtpdebug = true;
      # WARNING smtp password is injected manually

      # Fix memories place setup
      dbtableprefix = "oc_";

      # Serve the dlib models from the Nix store instead of having
      # `occ face:setup` download them into appdata at runtime. The app's
      # install() is a no-op once the files are there and ModelService skips
      # its mkdir on an existing directory, so a read-only path is fine.
      "facerecognition.model_path" = "${facerecognition.models}";

    };

    config.objectstore.s3 = {
      enable = true;
      region = "eu-west-3";
      key = "AKIAZFTZEYESUAQVO5MO";
      bucket = "nextcloud-libr-fr";
      secretFile = "/data/s3_nextcloud";
      # verify_bucket_exists = true;
      # region = "fr-par";
      # hostname = "s3.fr-par.scw.cloud";
      # key = "SCWM8NR3996ET9FMHQCC";
      # bucket = "primary0-nextcloud-libr-fr";
      # secretFile = "/data/s3_nextcloud_scw";
    };
    # For face recognition App
    phpExtraExtensions = all: [
      all.pdlib
      all.bz2
      all.apcu
    ];

    extraApps = {
      # Built from upstream master rather than the appstore: the latest release
      # (v0.9.70) is published for Nextcloud 31 only. Master declares NC 34;
      # the package raises that to 35 to match the server above. Unlike the
      # previous bare fetchFromGitHub, this derivation also builds the
      # frontend, so the app's own settings pages work.
      inherit facerecognition;
      # The appstore build ships PAR-packed exiftool binaries that it copies to
      # /tmp and executes; those ELFs need /lib64/ld-linux-x86-64.so.2 and
      # cannot run on NixOS. It also shells out to `perl`, `which`, `ffmpeg`
      # and go-vod through PATH, which is empty in the systemd units that run
      # occ/cron. This package patches all of those to absolute store paths
      # (and rewrites EXIFTOOL_VER to match nixpkgs' exiftool), so nothing
      # depends on PATH any more. Same version (8.1.0) as the appstore build.
      memories = pkgs.nextcloud35Packages.apps.memories;
      # OIDC login against Kanidm. Configured below, in nextcloud-setup's
      # postStart, because the provider has to be registered with `occ`.
      user_oidc = pkgs.nextcloud35Packages.apps.user_oidc;
    };
    extraAppsEnable = true;
    # extraApps disables the appstore UI by default; keep it on so the other
    # appstore-installed apps can still be managed/updated.
    appstoreEnable = true;
    maxUploadSize = "1G";
    fastcgiTimeout = 600;
    # Computed with https://spot13.com/pmcalculator/
    poolSettings = {
      "pm" = "dynamic";
      "pm.max_children" = "44";
      "pm.start_servers" = "11";
      "pm.min_spare_servers" = "11";
      "pm.max_spare_servers" = "33";
      "pm.max_requests" = "500";
    };
    phpOptions = {
      "opcache.interned_strings_buffer" = "32";
    };
  };

  services.postgresql = {
    # Copied & adapted from nixpkgs
    enable = true;
    identMap = ''
      nextcloud nextcloud nextcloud
      nextcloud root nextcloud
    '';
    authentication = ''
      local all nextcloud peer map=nextcloud
    '';
    ensureDatabases = [
      "nextcloud"
    ];
    ensureUsers = [
      {
        name = "nextcloud";
        ensureDBOwnership = true;
      }
    ];
    dataDir = "/data/psql/${config.services.postgresql.package.psqlSchema}";
  };
  services.postgresqlBackup = {
    enable = true;
    backupAll = true;
    location = "/data/psql-backups";
  };

  # files_lock ships lock_timeout = -1 (infinite). Text leaks a lock whenever an
  # editing session dies (nextcloud/text#9042), and with an infinite timeout
  # LockService::getDeprecatedLocks() returns nothing, so the cleanup cron never
  # purges it: every later write to that file gets HTTP 423 forever -- which is
  # how the Notes Android app silently stops syncing (nextcloud/notes#1940).
  # 24h rather than something short because the purge filters on the lock's
  # `creation` and LocksRequest::update() never refreshes it, so an actively
  # extended lock is still purged on its original creation time.
  systemd.services.nextcloud-setup = {
    # The oauth2 client only exists once kanidm's provisioning ExecStartPost has
    # run, and user_oidc fetches the discovery document when the provider is
    # registered.
    after = [ "kanidm.service" ];
    wants = [ "kanidm.service" ];

    # systemd reads this as root before dropping to the `nextcloud` user, so
    # neither the directory's traversal bits nor any shared group matters. The
    # earlier approach -- a root:oidc-secrets 0440 file -- depended on both, and
    # broke twice: once because /data/keys is not traversable by non-root, and
    # once because a rolled-back deploy removed the group while leaving its GID
    # stamped on the file.
    serviceConfig.LoadCredential = [
      "oidc-client-secret:/data/keys/kanidm-oauth2-nextcloud"
    ];

    postStart = ''
      ${lib.getExe config.services.nextcloud.occ} config:app:set files_lock lock_timeout --value 1440

      # Idempotent: `user_oidc:provider <id>` updates the provider when one with
      # that identifier already exists. The secret is passed by path so it never
      # reaches the Nix store or the process table.
      #
      # The URL and the mapping flags come from ../../lib/nextcloud-oidc.nix,
      # which tests/nextcloud-oidc.nix asserts against a real Kanidm and a real
      # Nextcloud -- including that an existing account is reused rather than
      # duplicated. See `nix build .#checks.x86_64-linux.nextcloud-oidc`.
      ${nextcloudOidc.registerProviderCommand {
        occ = lib.getExe config.services.nextcloud.occ;
        clientId = oidcClientId;
        # The literal credentials path rather than $CREDENTIALS_DIRECTORY: the
        # arguments are shell-escaped, so a variable would be passed through
        # unexpanded. Same form simple-nixos-mailserver uses for dovecot.
        clientSecretFile = "/run/credentials/nextcloud-setup.service/oidc-client-secret";
        discoveryUri = nextcloudOidc.discoveryUriFor "https://${idmFQDN}" oidcClientId;
        endSessionUri = "https://${idmFQDN}/ui/logout";
      }}

      # Keep the plain login form reachable alongside SSO during the migration;
      # it is also the way back in if Kanidm is ever down.
      ${lib.getExe config.services.nextcloud.occ} config:app:set user_oidc allow_multiple_user_backends --value=1
    '';
  };

  # Units without an explicit `path` run with systemd's compiled-in default
  # PATH, which on NixOS holds almost nothing, so anything shelling out to
  # `which`, `ps`, ... fails -- e.g. Memories' BinExt::pkill() from
  # nextcloud-cron, or from the transient units nextcloud-occ spawns through
  # systemd-run to load its credentials. This has to be the manager's
  # DefaultEnvironment: systemd.globalEnvironment only merges into the
  # Environment= of NixOS-declared units, so systemd-run transients miss it.
  # Same PATH the nextcloud module gives its php-fpm pool; units setting their
  # own `path` still win.
  systemd.settings.Manager.DefaultEnvironment = "PATH=/run/wrappers/bin:/nix/var/nix/profiles/default/bin:/run/current-system/sw/bin:/usr/bin:/bin";

  ## For backgroud job for face recognition
  systemd.timers."nextcloud-face-recognition" = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "daily";
      Persistent = true;
      Unit = "nextcloud-face-recognition.service";
    };
  };
  systemd.services."nextcloud-face-recognition" = {
    script = ''
      set -eu
      /run/current-system/sw/bin/nextcloud-occ face:background_job -t 3600
    '';
    serviceConfig = {
      Type = "oneshot";
      User = "nextcloud";
      LoadCredential = "s3_secret:/data/s3_nextcloud";
    };
    environment = {
      NEXTCLOUD_CONFIG_DIR = "/data/nextcloud/config";
    };
  };

  services.bgremove = {
    enable = true;
    port = 8001; # le-projet-de-vie's gunicorn hardcodes 127.0.0.1:8000
    nginx = {
      enable = true;
      fqdn = "bgremove.libr.fr";
      # enableACME = true; # Let's Encrypt cert + force HTTPS (default false)
    };
    maxConcurrency = 1;
    maxPixels = 12000000;
    maxQueue = 4;
    maxUploadMB = 15;
    threads = 2; # match your vCPU count

    memoryHigh = "1400M";
    memoryMax = "1600M";
    memorySwapMax = "512M";
  };

  services.repartition-classes = {
    enable = true;
    # host = "127.0.0.1" et port = 5000 par défaut : l'application n'est
    # joignable qu'à travers le reverse proxy, donc pas d'openFirewall.
    nginx = {
      enable = true;
      virtualHost = "repartition.libr.fr";
      # enableACME et forceSSL sont activés par défaut
    };
  };

  services.vaultwarden = {
    enable = true;
    # Needed to enable postgresql
    package = pkgs.vaultwarden-postgresql;
    dbBackend = "postgresql";
    configureNginx = true;
    configurePostgres = true;
    domain = bitwardenFQDN;

    # in order to avoid having ADMIN_TOKEN in the nix store it can be also set with the help of an environment file
    # be aware that this file must be created by hand (or via secrets management like sops)
    #
    # Required variables;
    # SMTP_USERNAME=username
    # SMTP_PASSWORD=password
    # SSO_CLIENT_SECRET=<contents of /data/keys/kanidm-oauth2-vaultwarden>
    environmentFile = "/data/vaultwarden/vaultwarden.env";
    config = {
      # Refer to https://github.com/dani-garcia/vaultwarden/blob/main/.env.template
      SIGNUPS_ALLOWED = false;

      ROCKET_ADDRESS = "127.0.0.1";
      ROCKET_PORT = 8222;
      ROCKET_LOG = "critical";

      # This example assumes a mailserver running on localhost,
      # thus without transport encryption.
      # If you use an external mail server, follow:
      #   https://github.com/dani-garcia/vaultwarden/wiki/SMTP-configuration
      SMTP_HOST = "mail.libr.fr";
      SMTP_SECURITY = "force_tls";
      SMTP_FROM = "bitwarden@libr.fr";
      SMTP_FROM_NAME = "libr.fr Bitwarden server";

      # SSO has been part of mainline Vaultwarden since 1.34, so this needs no
      # patched build. SSO_CLIENT_SECRET lives in the environmentFile above.
      SSO_ENABLED = true;
      SSO_AUTHORITY = "https://${idmFQDN}/oauth2/openid/vaultwarden";
      SSO_CLIENT_ID = "vaultwarden";
      # `openid` is added by the openidconnect crate itself -- listing it here
      # too would send it twice. This matches upstream's default.
      SSO_SCOPES = "email profile";
      # The vault stays encrypted under the master password regardless of how
      # the user authenticates, so existing accounts are adopted by matching the
      # e-mail address from Kanidm -- no re-encryption, no data loss.
      #
      # The match is against Kanidm's *primary* address only; aliases are not
      # sent. An account registered under any other address gets a new, empty
      # account instead, which shows up as a "set your master password" prompt.
      # Before someone's first SSO login, change their Vaultwarden e-mail to
      # their primary address (Settings > My account, with their master
      # password -- the client re-wraps the vault key itself).
      SSO_SIGNUPS_MATCH_EMAIL = true;
      # Leave the master-password login path open: SSO_ONLY would lock everyone
      # out if Kanidm were unavailable. Worth revisiting once this has settled.
      SSO_ONLY = false;
    };
  };

  #*************#
  #   Network   #
  #*************#
  networking = {
    firewall.allowedTCPPorts = [
      webPort
      webSslPort
    ];
    # The provider routes only the stable SLAAC address (::5054:ff:fe2d:accf,
    # the AAAA and PTR of mail.libr.fr): packets from rotating privacy
    # addresses are dropped, so every IPv6 connection out timed out and
    # fell back to IPv4 (Postfix logged ~25 a day).
    tempAddresses = "disabled";
    # A WireGuard link from lbv, for Dovecot to check Cabanon's mail tokens
    # (below). lbv dials in; private key made by hand (chmod 400).
    wireguard.interfaces.wg-mail = {
      ips = [ "10.77.0.1/30" ];
      listenPort = 51820;
      privateKeyFile = "/data/keys/wg-mail.key";
      peers = [
        {
          # lbv's /var/lib/secrets/wg-mail.key.
          publicKey = "9ylHPO70GprtHlOWhAJUbChghGPiMwpqbBWBgISqPXc=";
          allowedIPs = [ "10.77.0.2/32" ];
        }
      ];
    };
    firewall.allowedUDPPorts = [ 51820 ];
  };

  # Cabanon's Mail signs in with short tokens Cabanon gives (Cabanon ADR
  # 0080) instead of keeping people's passwords: Dovecot asks Cabanon on
  # lbv, through wg-mail, whether a token is good and whose mailbox it
  # opens. Passwords work as before (the declarative passdb); this passdb
  # sees only XOAUTH2 and OAUTHBEARER, and Postfix's submission gets them
  # through Dovecot. The URL holds the secret lbv keeps in
  # /var/lib/secrets/cabanon-mail-introspection:
  #   http://mail:SECRET@10.77.0.2:8080/api/mail-tokens/introspect
  # in /data/keys/cabanon-introspection-url (chmod 400, no newline).
  services.dovecot2.settings = {
    auth_mechanisms = [
      "xoauth2"
      "oauthbearer"
    ];
    oauth2 = {
      introspection_mode = "post";
      introspection_url = "</run/credentials/dovecot.service/cabanon-introspection-url";
      username_attribute = "username";
      active_attribute = "active";
      active_value = "true";
    };
    "passdb oauth2".mechanisms_filter = [
      "xoauth2"
      "oauthbearer"
    ];
  };
  systemd.services.dovecot.serviceConfig.LoadCredential = [
    "cabanon-introspection-url:/data/keys/cabanon-introspection-url"
  ];

  #*************#
  # Admin tools #
  #*************#
  environment.systemPackages =

    with pkgs; [
      wget
      # for backups
      rsync
      borgbackup
      # For web site traffic analytics
      goaccess
      # Extra tools
      ripgrep
      neovim
      jq
      restic
      sqlite-interactive
      dig
      unixtools.netstat
      git
      sl
      exiftool
      ffmpeg
      # ldapsearch/ldapwhoami, to debug the Kanidm LDAP interface
      openldap
    ];
}
