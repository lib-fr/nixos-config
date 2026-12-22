# A GitHub Actions runner for Cabanon's CI (github.com/RustyShare/Cabanon):
# GitHub's own runners stopped on the account's spending limit (6 December
# 2026), and lbv is idle most of the time. Cabanon's .github/workflows pick
# it by its label, `cabanon-ci`, and run everything in `nix develop`.
#
# lbv serves Cabanon to the household, so CI comes second, always:
# - one job at a time (one runner), at the lowest CPU priority and on at most
#   three of the four cores, memory capped (the cgroup's processes are
#   reclaimed above MemoryHigh and killed above MemoryMax, never Cabanon's);
# - ephemeral: a fresh registration and an empty work directory for every
#   job; only caches (Cargo, rustup, sccache, pnpm, Go, Podman images)
#   carry over, in /var/lib/cabanon-ci/cache.
#
# Isolation: its own unprivileged user, not in docker or wheel (Docker's
# socket is root on lbv), the system read-only, /home and lbv's secrets and
# services' state unreadable, setuid programs other than newuidmap and
# newgidmap hidden. It runs the end-to-end suite's containers with rootless
# Podman, which is why some of the module's default hardening is relaxed
# below: user, mount and network namespaces, and a full /proc. Loopback is
# shared with lbv: Ollama and SearXNG on 127.0.0.1 answer it, PostgreSQL and
# Garage want their passwords. The repository is private; workflows still
# refuse pull requests from forks on this runner.
#
# The token: a fine-grained personal access token for RustyShare/Cabanon
# alone, with "Administration: Read and write" (the runner registers itself
# anew for every job), in /var/lib/secrets/github-runner-cabanon (root, 0400).
# See the README.
{ lib, pkgs, ... }:
let
  home = "/var/lib/cabanon-ci";
  cache = "${home}/cache";
  # Rootless Podman without a systemd user session: no cgroups of its own
  # (its containers stay in the runner's, under its limits), events to a file.
  containersConf = pkgs.writeText "cabanon-ci-containers.conf" ''
    [containers]
    cgroups = "disabled"
    [engine]
    cgroup_manager = "cgroupfs"
    events_logger = "file"
  '';
in
{
  users.users.cabanon-ci = {
    isSystemUser = true;
    group = "cabanon-ci";
    home = home;
    # Rootless Podman maps its containers' users to these.
    subUidRanges = [ { startUid = 400000; count = 65536; } ];
    subGidRanges = [ { startGid = 400000; count = 65536; } ];
  };
  users.groups.cabanon-ci = { };

  systemd.tmpfiles.settings."10-cabanon-ci" = {
    ${home}.d = { user = "cabanon-ci"; group = "cabanon-ci"; mode = "0700"; };
    "${home}/work".d = { user = "cabanon-ci"; group = "cabanon-ci"; mode = "0700"; };
    ${cache}.d = { user = "cabanon-ci"; group = "cabanon-ci"; mode = "0700"; };
  };

  # /etc/containers: the image policy and registries Podman reads.
  virtualisation.containers.enable = true;

  services.github-runners.cabanon = {
    enable = true;
    url = "https://github.com/RustyShare/Cabanon";
    tokenFile = "/var/lib/secrets/github-runner-cabanon";
    name = "lbv";
    extraLabels = [ "cabanon-ci" ];
    ephemeral = true;
    replace = true;
    user = "cabanon-ci";
    group = "cabanon-ci";
    # On the SSD, not in /run (memory): a job's target/ directories take GBs.
    workDir = "${home}/work";
    extraPackages = [ pkgs.podman ];
    extraEnvironment = {
      XDG_RUNTIME_DIR = "/run/github-runner/cabanon";
      XDG_DATA_HOME = "${cache}/share";
      XDG_CACHE_HOME = "${cache}/cache";
      XDG_CONFIG_HOME = "${cache}/config";
      CARGO_HOME = "${cache}/cargo";
      RUSTUP_HOME = "${cache}/rustup";
      SCCACHE_DIR = "${cache}/sccache";
      SCCACHE_CACHE_SIZE = "10G";
      GOPATH = "${cache}/go";
      CONTAINERS_CONF = "${containersConf}";
      # Playwright's own Chromium does not run on NixOS.
      CABANON_E2E_CHROMIUM = "${pkgs.chromium}/bin/chromium";
    };
    serviceOverrides = {
      ReadWritePaths = [ cache ];
      InaccessiblePaths = [
        "-/var/lib/secrets"
        "-/var/lib/cabanon"
        "-/var/lib/cabanon-backup"
        "-/var/lib/postgresql"
        "-/srv/garage-data"
        "-/run/docker.sock"
      ]
      ++ map (p: "-/run/wrappers/bin/${p}") [
        "sudo"
        "sudoedit"
        "su"
        "pkexec"
        "mount"
        "umount"
        "fusermount3"
        "chsh"
        "passwd"
        "newgrp"
        "sg"
        "sendmail"
      ];

      # Rootless Podman: newuidmap and newgidmap are setuid, its containers
      # mount, set their hostname, unpack setgid directories, and keep root's capabilities in their own
      # user namespace; mounting their /proc needs the whole of lbv's.
      NoNewPrivileges = false;
      # Image layers hold setgid directories (postgres: /run/postgresql).
      RestrictSUIDSGID = false;
      # Files readable by others, as on any workstation: the suite mounts
      # files into containers whose processes run as another user. The work
      # and cache directories themselves stay 0700.
      UMask = "0022";
      CapabilityBoundingSet = lib.mkForce [ ];
      PrivateUsers = false;
      RestrictNamespaces = false;
      ProtectHostname = false;
      ProtectKernelTunables = false;
      ProtectKernelLogs = false;
      SystemCallFilter = lib.mkForce [
        "~@clock"
        "~@cpu-emulation"
        "~@module"
        "~@obsolete"
        "~@raw-io"
        "~@reboot"
        "~@swap"
      ];
      # Podman's network (pasta) needs /dev/net/tun; only that and the basics.
      PrivateDevices = false;
      DeviceAllow = lib.mkForce [
        "/dev/net/tun rw"
        "/dev/fuse rw"
      ];
      DevicePolicy = "closed";

      # Second to every other service here.
      Nice = 19;
      CPUSchedulingPolicy = "batch";
      CPUWeight = 10;
      CPUQuota = "300%";
      # The SSD's scheduler (mq-deadline) ignores I/O weights: a ceiling.
      IOReadBandwidthMax = "${home} 150M";
      IOWriteBandwidthMax = "${home} 100M";
      MemoryHigh = "5G";
      MemoryMax = "7G";
      MemorySwapMax = "2G";
      TasksMax = 4096;
      # When memory runs out on lbv, the kernel kills CI's processes first.
      OOMScoreAdjust = 1000;
      # After each job the runner exits and starts afresh: Podman's pause
      # process stays behind and ignores the runner's SIGINT, so the rest of
      # the cgroup gets SIGKILL at once (mixed), and whatever the exit, the
      # unit comes back (the module restarts it only on success).
      KillMode = "mixed";
      TimeoutStopSec = "30s";
      Restart = lib.mkForce "always";
      RestartSec = "10s";
    };
  };
  # A deployment leaves the runner alone: a restart would kill the job it
  # runs, and roll the deployment back when GitHub refuses the token. It
  # starts afresh after each job, on the new version by itself.
  systemd.services.github-runner-cabanon.restartIfChanged = false;
  # newuidmap and newgidmap, which rootless Podman looks for on PATH.
  systemd.services.github-runner-cabanon.path = [ "/run/wrappers" ];
}
