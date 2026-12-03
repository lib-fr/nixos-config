{
  config,
  lib,
  pkgs,
  modulesPath,
  inputs,
  ...
}:
let
  cfg = config.environments.mickours.common;
in
with lib;
{
  options.environments.mickours.common = {
    enable = mkEnableOption "common";
    keyFiles = mkOption {
      type = types.listOf types.path;
      default = [ ];
      example = [ ];
      description = ''
        The list of Ssh keys allowed to log.
      '';
    };
  };

  config = mkIf config.environments.mickours.common.enable {
    environment.systemPackages = with pkgs; [
      # nix_utils
      nix-prefetch-scripts
      nix-zsh-completions
      # monitoring
      psmisc
      pmutils
      nmap
      htop
      iotop
      stress
      tcpdump
      lsof
      # files
      file
      tree
      ncdu
      unzip
      dosfstools
      # unrar #NOT FREE need allowUnfree set to true
      # tools
      zsh
      tmux
      yazi
      scooter
      helix
    ];

    # use NeoVim by default
    environment.sessionVariables.EDITOR = "hx";
    environment.sessionVariables.VISUAL = "hx";
    environment.shellAliases = {
      "vim" = "hx";
      "v" = "hx";
    };

    # Keyboard and locale support
    console.keyMap = "fr";
    i18n = {
      # defaultLocale = "en_US.UTF-8";
      extraLocaleSettings = {
        LC_MESSAGES = "en_US.UTF-8";
        LC_TIME = "fr_FR.UTF-8";
      };
      inputMethod.ibus.engines = with pkgs.ibus-engines; [ typing-booster ];
    };

    programs = {
      # Enable system wide zsh and ssh agent
      zsh.enable = true;
      zsh.interactiveShellInit = ''
        source ${pkgs.grml-zsh-config}/etc/zsh/zshrc
        source ${pkgs.zsh-powerlevel10k}/share/zsh-powerlevel10k/powerlevel10k.zsh-theme
      '';
      zsh.promptInit = ""; # otherwise it'll override the grml prompt
      gnupg.agent.enable = true;

      bash = {
        completion.enable = true;
        # Make shell history shared and saved at each command
        interactiveShellInit = ''
          shopt -s histappend
          PROMPT_COMMAND="history -n; history -a"
          unset HISTFILESIZE
          HISTSIZE=5000
        '';
      };
      # command-not-found reads programs.sqlite, which only channel tarballs
      # ship: these machines are built from the nixpkgs flake, so it never had
      # a database, and NixOS 26.11 refuses to build without one.
      command-not-found.enable = false;
    };

    # Make sudo funnier!
    #security.sudo.extraConfig = ''
    #    Defaults   insults
    #'';
    nixpkgs.config.packageOverrides = pkgs: {
      sudo = pkgs.sudo.override { withInsults = true; };
    };

    # Get ctrl+arrows works in nix-shell bash
    environment.etc."inputrc".text = builtins.readFile (modulesPath + "/programs/bash/inputrc") + ''
      "\e[A": history-search-backward
      "\e[B": history-search-forward
      set completion-ignore-case on
    '';

    # Avoid journald to store GigaBytes of logs
    services.journald.settings.Journal.SystemMaxUse = lib.mkDefault "1G";

    # Keep only the running system and the one before it (N and N-1), then
    # collect everything else, weekly. Boot menus list the same two.
    nix.gc = {
      automatic = true;
      dates = "weekly";
      randomizedDelaySec = "1h";
      persistent = true;
    };
    systemd.services.nix-gc.preStart = ''
      ${config.nix.package}/bin/nix-env -p /nix/var/nix/profiles/system \
        --delete-generations +2
    '';
    boot.loader.systemd-boot.configurationLimit = 2;
    boot.loader.grub.configurationLimit = 2;

    # Alernate DNS resolution server to avoid French website blocking
    networking.nameservers = [
      "1.1.1.1"
      "9.9.9.9"
    ];

    # Allow usage of not wrapped binaries
    programs.nix-ld.enable = true;

    programs.nix-ld.libraries = with pkgs; [
      stdenv.cc.cc
      zlib
      openssl
    ];

    # Add my user. No `description`: it is the GECOS field, so it would put a
    # full name in /etc/passwd -- and in this repo -- for no benefit. It
    # defaults to the empty string.
    users.extraUsers.mmercier = {
      isNormalUser = true;
      extraGroups = [ "wheel" ];
      shell = pkgs.zsh;
      openssh.authorizedKeys.keyFiles = cfg.keyFiles;
    };
  };
}
