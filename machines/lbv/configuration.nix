# Edit this configuration file to define what should be installed on
# your system. Help is available in the configuration.nix(5) man page, on
# https://search.nixos.org/options and in the NixOS manual (`nixos-help`).

{ config, pkgs, ... }:
let
  myKeys = [
    ../../keys/id_rsa_oursbook.pub
    ../../keys/id_rsa_vps_passless.pub
    ../../keys/id_sam.pub
    ../../keys/id_oursbook4.pub
  ];
in
{
  imports = [
    # Include the results of the hardware scan.
    ./hardware-configuration.nix
    ./storage.nix
    # Cabanon CI jobs, second to everything else here.
    ./github-runner.nix
    ../../modules/common.nix
    ../../modules/status.nix
  ];

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  # Use the systemd-boot EFI boot loader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # Let's Encrypt account contact.
  security.acme.defaults.email = "admin@libr.fr";
  # Where lego looks up the DNS zone for its TXT record. By itself it takes
  # /etc/resolv.conf's servers: while a deployment restarts the network, the
  # router is away and 9.9.9.9 refuses, which rolled one back (22 December
  # 2026).
  security.acme.defaults.dnsResolver = "1.1.1.1:53";

  # Shown in mails from mdadm and smartd: "lbv", DNS domain "libr.fr". Also
  # adds "lbv.libr.fr lbv" to /etc/hosts so `hostname -f` resolves.
  networking.hostName = "lbv";
  networking.domain = "libr.fr";
  # But not searched for other names: *.libr.fr answers for all of them, so a
  # host without an IPv6 address, such as github.com, was also looked up as
  # github.com.libr.fr, and reached our own server. Downloads from GitHub
  # then failed on its certificate, and builds with them (2 January 2027).
  networking.resolvconf.extraConfig = ''
    domain_blacklist='libr.fr'
  '';

  # Enable networking
  networking.networkmanager.enable = true;
  # A server needs one stable IPv6 address for its AAAA record: no rotating
  # privacy addresses. What stays is the SLAAC address the eno1 profile
  # below pins.
  networking.tempAddresses = "disabled";
  # NetworkManager reads the sysctl above only once, when it starts, and then
  # re-applies its own value to the interface: say it explicitly.
  networking.networkmanager.connectionConfig."ipv6.ip6-privacy" = 0;
  # The address must not change: the AAAA records of cabanon.libr.fr point
  # at it. NetworkManager's automatic "Wired connection 1" lives in /run and
  # gets a new UUID at every boot, and the stable-privacy address is made
  # from that UUID, so a reboot gave lbv a new address (28 November 2026).
  # A profile of our own pins the interface identifier instead: the
  # router's prefix, then this token, whatever the boot. The token is the
  # address the DNS records were set to.
  networking.networkmanager.ensureProfiles.profiles.eno1 = {
    connection = {
      id = "eno1";
      type = "ethernet";
      interface-name = "eno1";
      autoconnect-priority = 10;
    };
    ethernet = { };
    ipv4.method = "auto";
    ipv6 = {
      method = "auto";
      addr-gen-mode = "eui64";
      token = "::acd4:4fa9:9611:f92f";
      ip6-privacy = 0;
    };
  };

  # Set your time zone.
  time.timeZone = "Europe/Paris";

  # Select internationalisation properties.
  i18n.defaultLocale = "fr_FR.UTF-8";

  i18n.extraLocaleSettings = {
    LC_ADDRESS = "fr_FR.UTF-8";
    LC_IDENTIFICATION = "fr_FR.UTF-8";
    LC_MEASUREMENT = "fr_FR.UTF-8";
    LC_MONETARY = "fr_FR.UTF-8";
    LC_NAME = "fr_FR.UTF-8";
    LC_NUMERIC = "fr_FR.UTF-8";
    LC_PAPER = "fr_FR.UTF-8";
    LC_TELEPHONE = "fr_FR.UTF-8";
    LC_TIME = "fr_FR.UTF-8";
  };

  # Enable the GNOME Desktop Environment.
  services.displayManager.gdm.enable = true;
  services.desktopManager.gnome.enable = true;

  # RDP remote login (GNOME Remote Desktop in system mode): each connection
  # gets the GDM login screen in a new headless session, so nobody has to be
  # logged in locally. The module ships the unit but, as with any
  # systemd.packages unit, its [Install] WantedBy is ignored. TLS key and
  # credentials are secrets set once with grdctl: see the README.
  services.gnome.gnome-remote-desktop.enable = true;
  systemd.services.gnome-remote-desktop.wantedBy = [ "graphical.target" ];
  # RDP from the local network only: private IPv4 ranges, IPv6 link-local and
  # ULA. The nixos-fw chain is flushed on every (re)start, so no stop command.
  networking.firewall.extraCommands = ''
    for net in 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16; do
      iptables -A nixos-fw -p tcp --dport 3389 -s "$net" -j nixos-fw-accept
    done
    for net in fe80::/10 fc00::/7; do
      ip6tables -A nixos-fw -p tcp --dport 3389 -s "$net" -j nixos-fw-accept
    done
  '';

  # Configure keymap in X11
  services.xserver.xkb = {
    layout = "fr";
    variant = "";
  };

  # Configure console keymap
  console.keyMap = "fr";

  # Enable CUPS to print documents.
  services.printing.enable = true;

  # Enable sound with pipewire.
  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
    # If you want to use JACK applications, uncomment this
    # jack.enable = true;
  };

  # Disable auto sleep
  systemd.targets.sleep.enable = false;
  systemd.targets.suspend.enable = false;
  systemd.targets.hibernate.enable = false;
  systemd.targets.hybrid-sleep.enable = false;

  #************************#
  # Cabanon                #
  #************************#

  # Apps for the household, at home and away, over HTTPS on 443 only:
  # the shell at https://cabanon.libr.fr, each app with a UI of its own at
  # https://{app}.cabanon.libr.fr, app files (S3) at s3.cabanon.libr.fr.
  # One Let's Encrypt wildcard certificate, checked through a TXT record at
  # OVH (DNS-01). PostgreSQL, Garage and Docker come with it. The first admin's password is generated
  # at the first start, and the OVH API keys are a secret: see the README.
  services.cabanon = {
    enable = true;
    # cabanon.libr.fr and *.cabanon.libr.fr: A/AAAA records set by hand at
    # OVH to lbv's addresses; at home IPv4-only devices need the router to
    # answer them with 192.168.1.22.
    hostName = "cabanon.libr.fr";
    https = {
      enable = true;
      dnsProvider = "ovh";
      credentialsFile = "/var/lib/secrets/ovh-dns.env";
    };
    # Garage runs here, its data on the RAID1 mirror (storage.nix).
    garage.createLocally = true;
    # The core's own records in the PostgreSQL beside it, not SQLite: writes
    # no longer queue up on one file. Moved with cabanon-move-to-postgres on
    # 5 December 2026; /var/lib/cabanon/core.db is the copy from before.
    postgresql.core = true;
    # "Sign in with libr.fr" through Kanidm on the VPS (Cabanon ADR 0062):
    # members of cabanon_users there may sign in, cabanon_admins are admins.
    # The secret is the VPS's /data/keys/kanidm-oauth2-cabanon, copied here.
    sso = {
      enable = true;
      issuer = "https://idm.libr.fr/oauth2/openid/cabanon";
      clientId = "cabanon";
      clientSecretFile = "/var/lib/secrets/cabanon-sso-client-secret";
      name = "libr.fr";
      adminGroup = "cabanon_admins";
    };
    # Every night at 03:30 into /var/lib/cabanon-backup (ADR 0038), on the
    # SSD, so a copy outside the RAID1 mirror. Kept up to date in place,
    # with no history: it still needs sending off lbv (restic).
    backup.enable = true;
    # App files (Photos, Files…) stay out of it: they would fill the SSD,
    # and Garage keeps them on the RAID1 mirror.
    backup.files = false;
    # Space each app's files may take in Garage (Photos, Files…). App files
    # are left out of the nightly backup on purpose, so the limit only
    # guards Garage's RAID1 mirror (/srv/garage-data, 931 GB, about 190 GB
    # used on 15 December 2026): 300 GB leaves room for the other apps.
    filesQuotaMB = 300000;
    # The App store offers the packages copied there that are not installed.
    appPackagesDir = "/var/lib/cabanon-packages";
    # AI models for apps (ADR 0027), on Ollama below: Photos tags pictures
    # with a small vision model and a text model, on the CPU, a few at a
    # time. The assistant (ADR 0066) chats with llama3.2:3b: this CPU reads
    # a prompt at 24 tokens/s with it, against 10 with mistral:7b, which
    # took past Cabanon's 5 minutes on a 5,500-token conversation on
    # 2026-12-10 (qwen3:4b: 18/s, qwen2.5:1.5b: 50/s but weak at tools).
    # Cabanon keeps a conversation within Ollama's OLLAMA_CONTEXT_LENGTH
    # (CABANON_AI_CONTEXT, set from it; Cabanon ADR 0095). Contacts asks
    # contacts-match whether near names are one person: the assistant's
    # model, already loaded, rather than a third one in memory.
    settings = {
      CABANON_AI_URL = "http://127.0.0.1:11434/v1";
      CABANON_AI_MODELS = "vision-tagger=moondream,tag-writer=qwen2.5:1.5b,assistant-chat=llama3.2:3b,voice-transcriber=cohere-transcribe-2-nano,contacts-match=llama3.2:3b";
      # Mistral's API beside it (ADR 0066): each person chooses on their
      # account page; jobs and those who leave it to the admin stay local.
      CABANON_AI_HOSTED_URL = "https://api.mistral.ai/v1";
      CABANON_AI_HOSTED_NAME = "Mistral";
      # Checked against Mistral's /v1/models on 2026-12-16: pixtral-12b is
      # gone (mistral-small sees images), voxtral-mini-latest retires on
      # 2027-02-28 (voxtral-mini-transcribe-3 replaces it).
      CABANON_AI_HOSTED_MODELS = "vision-tagger=mistral-small-latest,tag-writer=mistral-small-latest,assistant-chat=mistral-large-latest,voice-transcriber=voxtral-mini-transcribe-3,contacts-match=mistral-small-latest";
      CABANON_AI_DEFAULT = "local";
    };
    # The key, put there by hand (chmod 600), stays out of the Nix store.
    ai.hostedApiKeyFile = "/var/lib/secrets/cabanon-ai-hosted-key";
    # Faces in photos (Cabanon ADR 0054): found by the core on this machine
    # (YuNet and SFace), for Photos' People, which each person turns on.
    ai.faces.enable = true;
    # Speech to text for the Assistant's Speak (Cabanon ADR 0084): local
    # recordings go to CrispASR on 127.0.0.1:8178 with Cohere Transcribe 2
    # Nano (about a second; Whisper turbo took 36 s on this CPU), hosted
    # ones to Mistral's Voxtral.
    ai.transcription.enable = true;
    # SearXNG on 127.0.0.1:8888 for the Assistant's web search (Cabanon
    # ADR 0078): set its Web search engine to http://127.0.0.1:8888.
    webSearch.enable = true;
    # Open to the internet: people use Cabanon away from home too, and
    # the mail server checks Mail's tokens here (Cabanon ADR 0080). Over
    # IPv4 the router forwards 80 and 443 to 192.168.1.22.
    allowedNetworks = [
      "0.0.0.0/0"
      "::/0"
    ];
    # Mail on mail.libr.fr opens people's mailboxes with Cabanon's short
    # tokens (Cabanon ADR 0080): Dovecot on the VPS checks each one at
    # https://cabanon.libr.fr with this secret (also in the VPS's
    # /data/keys/cabanon-introspection-url).
    mailTokens.introspectionSecretFile = "/var/lib/secrets/cabanon-mail-introspection";
    # Code (Cabanon ADR 0104, docs/admins/code.md): an agent writes apps,
    # its worker builds them here and publishes them in a registry on
    # 127.0.0.1:5000, from which Cabanon installs them.
    registry.enable = true;
    code = {
      enable = true;
      # Claude Code, each admin with their own account, and the worker
      # connected from Code with a click: no secret here (Cabanon ADR 0106).
      agent.preset = "claude";
      slice = "builds.slice";
    };
  };

  #************************#
  # Status page            #
  #************************#

  # https://status.libr.fr is on lbv and the VPS both, and lbv's own page is
  # at https://lbv.libr.fr: see modules/status.nix.
  services.librStatus = {
    enable = true;
    self = "lbv";
    peer = "vps";
  };
  # Through a TXT record like Cabanon's: status.libr.fr has the addresses of
  # two servers, and a check over HTTP could reach the other one.
  security.acme.certs."status.libr.fr" = {
    dnsProvider = "ovh";
    environmentFile = "/var/lib/secrets/ovh-dns.env";
    extraDomainNames = [ "lbv.libr.fr" ];
    group = config.services.nginx.group;
  };
  services.nginx.virtualHosts."status.libr.fr" = {
    serverAliases = [ "lbv.libr.fr" ];
    useACMEHost = "status.libr.fr";
    forceSSL = true;
    locations."/".proxyPass = "http://127.0.0.1:${toString config.services.librStatus.port}";
    # The VPS's certificate is checked over HTTP, and Let's Encrypt may ask
    # lbv: pass it on. By address: nginx does not start when it cannot
    # resolve a name, and Cabanon would go down with it.
    locations."^~ /.well-known/acme-challenge/".proxyPass = "http://176.10.125.101";
  };

  # Code's worker compiles: at most what the CI runner alone may use, three
  # of the four cores and 7 GB. The runner belongs here too, so that both
  # together stay within it. Not yet: its GitHub token is refused (401,
  # 2026-12-22), so restarting it fails, which rolls a deployment back. Once
  # it has a new token, add:
  #   systemd.services.github-runner-cabanon.serviceConfig.Slice = "builds.slice";
  systemd.slices.builds.sliceConfig = {
    CPUWeight = 10;
    CPUQuota = "300%";
    MemoryHigh = "5G";
    MemoryMax = "7G";
    MemorySwapMax = "2G";
  };

  # Ollama for Cabanon's AI models, on loopback only. moondream, a small
  # vision model (1.8B), describes a picture in about 30 s on this CPU;
  # qwen2.5:1.5b writes tags from that description (Photos 0.11.1).
  # llama3.2:3b answers the assistant.
  services.ollama = {
    enable = true;
    host = "127.0.0.1";
    # 15 GB of memory for every service here: two models in memory at
    # once, each with an 8k context, so the assistant and Photos' tagging
    # together never reach the OOM killer (a 7B model with its default
    # context took 10.6 GB on 2026-12-05).
    environmentVariables = {
      OLLAMA_MAX_LOADED_MODELS = "2";
      OLLAMA_CONTEXT_LENGTH = "8192";
    };
    loadModels = [
      "moondream"
      "qwen2.5:1.5b"
      "llama3.2:3b"
    ];
  };

  # Ollama never takes the rest of the machine to the OOM killer (it did
  # three times on 2026-12-04/05, llama-server at 9-10.6 GB): a hard cap
  # on its cgroup, so past it the kernel kills a model runner, not
  # PostgreSQL or Cabanon. Measured on 2026-12-13, everything else held
  # about 3.6 GB that cannot be dropped (1.9 GB kernel, 1.7 GB processes:
  # Cabanon 830 MB, searx, docker, Garage, PostgreSQL 100-170 MB each);
  # CrispASR takes 1 GB more while it transcribes and apps' backends can
  # grow, so about 5.5 GB of the 15.5 GB stays theirs.
  # In 10 GB: llama3.2:3b with its 8k context (2 GB of weights, under 1
  # GB of KV cache and buffers) beside moondream (~2.2 GB), or Photos'
  # moondream and qwen2.5:1.5b (~3.6 GB). Two 7B models (~11 GB) would
  # not fit: mistral:7b, the assistant's model until 2026-12-15, stays
  # pulled but no longer kept.
  # MemoryHigh 1 GB below makes the kernel drop Ollama's own page cache
  # (the model files it read, 4 GB idle) before the hard cap. No swap:
  # quantized weights barely compress, and a model half in swap crawls.
  # OLLAMA_MAX_LOADED_MODELS stays 2 (Photos alternates its two models
  # per picture) and OLLAMA_KEEP_ALIVE at 5 min: the cap, not eviction,
  # is what bounds memory.
  systemd.services.ollama.serviceConfig = {
    MemoryHigh = "9G";
    MemoryMax = "10G";
    MemorySwapMax = 0;
  };

  # Compressed swap in memory (no disk swap here: swapDevices is empty),
  # so cold pages of the other services (Cabanon, PostgreSQL, the GNOME
  # session) compress 2-3x under pressure instead of a process being
  # killed. 50% of 15.5 GB is the most it may hold before compression.
  zramSwap = {
    enable = true;
    algorithm = "zstd";
    memoryPercent = 50;
  };

  # Inject common config
  environments.mickours.common = {
    enable = true;
    keyFiles = myKeys;
  };
  # Add root access to mmercier
  users.users.root.openssh.authorizedKeys.keyFiles = myKeys;
  users.users.root.shell = pkgs.zsh;

  # Define a user account. Don't forget to set a password with ‘passwd’.
  # No `description`: it is the GECOS field, so it would put a full name in
  # /etc/passwd and in this repo. Same reasoning as in modules/common.nix.
  users.users."mickours" = {
    isNormalUser = true;
    extraGroups = [
      "networkmanager"
      "wheel"
    ];
    packages = with pkgs; [
      #  thunderbird
    ];
  };
  users.users."sam" = {
    isNormalUser = true;
    description = "Sam";
    extraGroups = [
      "networkmanager"
      "wheel"
    ];
    packages = with pkgs; [
      brave
      git
      # Broken 11/11/2026
      # vscode
      lazygit
      bitwarden-desktop
    ];
  };

  # Install firefox.
  programs.firefox.enable = true;

  # Allow unfree packages
  nixpkgs.config.allowUnfree = true;

  # List packages installed in system profile.
  # You can use https://search.nixos.org/ to find more packages (and options).
  environment.systemPackages = with pkgs; [
    vim # Do not forget to add an editor to edit configuration.nix! The Nano editor is also installed by default.
    wget
    openssl # to generate the RDP TLS certificate, see the README
  ];

  # Enable the OpenSSH daemon.
  services.openssh.enable = true;
  services.openssh.settings.PermitRootLogin = "prohibit-password";
  # Port 22 is forwarded from the internet, where bots try passwords all day
  # (about 40,000 a week in November 2026): keys only, for every user.
  services.openssh.settings.PasswordAuthentication = false;
  services.openssh.settings.KbdInteractiveAuthentication = false;

  # For more information, see `man configuration.nix` or https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion .
  system.stateVersion = "26.05"; # Did you read the comment?

}
