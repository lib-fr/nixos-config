# nixos-config

To update run:
```sh
nix run github:serokell/deploy-rs .#vps
```

## Comptes utilisateurs (SSO)

Les noms et adresses sont des données personnelles : ils ne sont **pas** dans ce
dépôt. Kanidm les lit au démarrage dans `/data/keys/kanidm-persons.json` sur le
serveur (`services.kanidm.provision.extraJsonFile`).

Le format est celui de [kanidm-provision][kp], dont
[`persons.example.json`](persons.example.json) est un exemple complet.
Attention : l'appartenance aux groupes se déclare sous `groups.<nom>.members`,
et *pas* dans chaque personne.

**Uniquement des personnes.** L'identifiant est `prenom.nom` — le même pour
Kanidm, pour le compte Nextcloud et pour l'adresse principale
`prenom.nom@libr.fr`. Les boîtes de service ou de rôle (`nextcloud@`,
`bitwarden@`, `labelleverte@`) ne sont *pas* ici : elles sont déclarées dans
`serviceAccounts` (`machines/vps/configuration.nix`), restent en authentification
par mot de passe, et n'ont donc ni SSO, ni réinitialisation d'identifiants, ni
mot de passe POSIX.

```sh
# éditer sur le serveur
ssh root@vps
$EDITOR /data/keys/kanidm-persons.json
systemd-tmpfiles --create --prefix=/data/keys   # réapplique propriétaire et mode déclarés
systemctl restart kanidm   # la reprovision a lieu au démarrage
```

Le fichier fait autorité : `autoRemove` étant actif, une personne retirée du
fichier est supprimée de Kanidm au redémarrage suivant. Un fichier absent fait
échouer le service plutôt que de vider l'annuaire.

### Renommer une personne : deux passes obligatoires

`kanidm-provision` **crée avant de supprimer**, et l'attribut `mail` doit être
unique dans tout l'annuaire. Renommer `marine` en `marine.mercier` en une seule
passe échoue donc : la nouvelle personne réclame une adresse que l'ancienne
détient encore, et kanidm refuse —

```
AttributeUniqueness([Mail, Mail])
409 Conflict  /v1/person/marine.mercier/_attr/mail
conflicting_with: marine@idm.libr.fr
```

ce qui fait échouer `kanidm.service` au démarrage (l'erreur survient dans
`ExecStartPost`). Procéder en deux passes :

1. téléverser le fichier avec les **nouveaux noms mais sans `mailAddresses`**,
   puis `systemctl restart kanidm`. Les anciennes personnes sont supprimées, ce
   qui libère les adresses ;
2. téléverser le fichier complet, avec les adresses, et redémarrer à nouveau.

Faire une sauvegarde avant (`cp -a kanidm-persons.json kanidm-persons.json.bak-$(date +%F)`).

À faire **avant** tout déplacement de boîte aux lettres : renommer une personne
la supprime et la recrée, donc son `entryuuid` change — or c'est lui qui donne
le chemin `/data/vmail/ldap/<entryuuid>`.

Après avoir ajouté quelqu'un, lui envoyer un lien de création d'identifiants :

```sh
kanidm person credential create-reset-token <identifiant> --name idm_admin
```

## Bureau à distance (RDP) sur lbv

Le service et le port 3389 sont déclarés dans `machines/lbv/configuration.nix`,
mais le certificat TLS et les identifiants RDP sont des secrets : ils se
configurent une seule fois, à la main, et sont stockés dans
`/var/lib/gnome-remote-desktop`.

```sh
ssh root@lbv.libr.fr
cd /var/lib/gnome-remote-desktop
sudo -u gnome-remote-desktop openssl req -new -newkey rsa:4096 -days 3650 -nodes -x509 \
  -subj "/CN=lbv.libr.fr" -keyout rdp-tls.key -out rdp-tls.crt
grdctl --system rdp set-tls-key  /var/lib/gnome-remote-desktop/rdp-tls.key
grdctl --system rdp set-tls-cert /var/lib/gnome-remote-desktop/rdp-tls.crt
grdctl --system rdp set-credentials   # demande l'utilisateur et le mot de passe RDP
grdctl --system rdp enable
systemctl restart gnome-remote-desktop
grdctl --system status
```

Ces identifiants ne servent qu'à ouvrir la connexion RDP ; on arrive ensuite
sur l'écran de connexion GDM, où l'on se connecte avec son compte Linux
dans une nouvelle session, sans avoir à se déconnecter localement.

Client : Remmina ou GNOME Connexions sous Linux, « Connexion Bureau à
distance » sous Windows, adresse locale de lbv : `192.168.1.22:3389`.
Ne pas utiliser `lbv.libr.fr` : il pointe vers une adresse IPv6 publique, que
le pare-feu refuse même depuis le réseau local. L'adresse locale est
attribuée par DHCP ; si elle change, la retrouver avec `ip -4 -br addr` sur lbv.

Le port 3389 n'est ouvert qu'au réseau local (plages privées IPv4, IPv6
link-local et ULA). Depuis l'extérieur, passer par un tunnel SSH —
`ssh -L 3389:localhost:3389 root@lbv.libr.fr` — puis se connecter à
`localhost:3389`.

[kp]: https://github.com/oddlama/kanidm-provision#json-schema

## Page de statut (status.libr.fr)

Chaque serveur fait tourner Gatus, vérifie ses propres services et ceux de
l'autre à travers internet, et recopie les résultats de l'autre : les deux
pages montrent la même chose, et chacune survit à la panne de l'autre serveur.

- <https://status.libr.fr> : l'un ou l'autre serveur ;
- <https://vps.libr.fr> et <https://lbv.libr.fr> : la page d'un serveur précis.

Les vérifications sont dans `lib/status-checks.nix` : y ajouter chaque nouveau
service, puis déployer les **deux** serveurs. Si un serveur est injoignable,
ses vérifications recopiées passent aussi au rouge ; « Page de statut » dit si
c'est lui ou seulement un service.

### Alertes sur le téléphone

Chaque serveur envoie ses alertes par son propre ntfy, sans service tiers : si
l'un tombe, l'autre prévient. Une alerte part après trois échecs de suite, et
une autre au retour à la normale. Dans l'application ntfy (Android, F-Droid ou
Play Store), s'abonner au sujet `alertes` en cochant « Utiliser un autre
serveur », **une fois par serveur** :

- `https://vps.libr.fr`
- `https://lbv.libr.fr`

La lecture est publique, comme la page ; seul Gatus peut envoyer. Pour essayer,
depuis un serveur : `curl -d "Essai" http://127.0.0.1:2586/alertes`.

Chez OVH, `status.libr.fr` a les adresses A et AAAA des deux serveurs, et
`lbv.libr.fr` les mêmes que `cabanon.libr.fr`.

## Cabanon sur lbv : certificat wildcard (DNS-01 chez OVH)

Cabanon sert `cabanon.libr.fr`, `*.cabanon.libr.fr` (une application par nom)
et `s3.cabanon.libr.fr` avec un seul certificat wildcard Let's Encrypt, vérifié
par un enregistrement TXT que lego pose chez OVH. Il faut des clés d'API OVH,
limitées à la zone `libr.fr`, créées sur <https://eu.api.ovh.com/createToken/>
avec une validité illimitée (sinon les renouvellements s'arrêtent sans bruit)
et les seuls droits :

```
POST   /domain/zone/libr.fr/record
POST   /domain/zone/libr.fr/refresh
DELETE /domain/zone/libr.fr/record/*
```

puis posées à la main sur lbv :

```sh
ssh root@lbv.libr.fr
install -d -m 700 /var/lib/secrets
( umask 077; cat > /var/lib/secrets/ovh-dns.env <<'EOF'
OVH_ENDPOINT=ovh-eu
OVH_APPLICATION_KEY=...
OVH_APPLICATION_SECRET=...
OVH_CONSUMER_KEY=...
EOF
)
systemctl restart acme-order-renew-cabanon.libr.fr.service
journalctl -u acme-order-renew-cabanon.libr.fr.service -e
```

## Stockage de Garage sur lbv (RAID1)

Les données de Garage (`/srv/garage-data`) sont sur un miroir md RAID1 de deux
disques de 1 To, formaté en XFS ; ses métadonnées restent sur le SSD
(`/var/lib/garage/meta`). Tout est déclaré dans `machines/lbv/storage.nix`.

Les lettres (`/dev/sdb`, `/dev/sdc`…) changent d'un démarrage à l'autre : le
système monte tout par UUID, et les commandes ci-dessous désignent les disques
par `/dev/disk/by-id/` (modèle et numéro de série, celui de l'étiquette).

| Disque (`/dev/disk/by-id/…`) | Rôle |
| --- | --- |
| `ata-CT240BX500SSD1_2123E5A6EE7B` | SSD, système |
| `ata-WDC_WD10S21X-24R1BT0-SSHD-8GB_WD-WX21A84157UP` | miroir |
| `ata-HGST_HTS721010A9E630_JR10006PHB1Y0E` | miroir |
| `ata-WDC_WD1003FZEX-00MK2A0_WD-WCC3F2YN4NYU` | hors du miroir, **en panne** (993 secteurs illisibles le 22 décembre 2026) : à remplacer |

```sh
cat /proc/mdstat                 # [UU] = les deux disques sont bons
mdadm --detail /dev/md/data
ls -l /dev/disk/by-id/ | grep -v part       # quelle lettre a chaque disque
smartctl -a /dev/disk/by-id/ata-…           # Current_Pending_Sector, Offline_Uncorrectable
```

### Alertes par courriel

`mdmonitor` (disque en panne, miroir dégradé) et `smartd` (secteurs illisibles,
température, auto-tests) envoient leurs alertes à `admin@libr.fr` (alias de `mickours@libr.fr`), depuis
`lbv@libr.fr`, via msmtp et `mail.libr.fr`. Le mot de passe SMTP du compte
`labelleverte@libr.fr` est un secret posé à la main :

```sh
ssh root@lbv.libr.fr
install -d -m 700 /var/lib/secrets
( umask 077; printf '%s' 'LE_MOT_DE_PASSE' > /var/lib/secrets/smtp-password )
# test de toute la chaîne :
printf 'Subject: test lbv\n\nça marche\n' | sendmail admin@libr.fr
mdadm --monitor --scan --test --oneshot     # un courriel de test par grappe
```

### Remplacer un disque en panne

```sh
mdadm --detail /dev/md/data                 # repérer le disque « faulty »
ls -l /dev/disk/by-id/ | grep -v part       # son nom stable, avec le numéro de série
ANCIEN=/dev/disk/by-id/ata-…
mdadm /dev/md/data --fail $ANCIEN --remove $ANCIEN
# éteindre, changer le disque portant ce numéro de série, rallumer
mdadm /dev/md/data --add /dev/disk/by-id/ata-…   # le nouveau, entier, ≥ 931,5 Gio
watch cat /proc/mdstat                      # reconstruction : ~2 à 3 h
```

Le miroir reste utilisable pendant la reconstruction, mais n'a plus de copie
de secours : ne pas attendre pour remplacer un disque.

## CI de Cabanon sur lbv (runner GitHub Actions)

`machines/lbv/github-runner.nix` : un runner GitHub Actions pour
`RustyShare/Cabanon` (label `cabanon-ci`), éphémère (réenregistré et vidé à
chaque job), sous l'utilisateur `cabanon-ci`, un job à la fois, en priorité
minimale, sur 3 cœurs au plus et 7 Go de mémoire au plus. Seuls les caches
(Cargo, rustup, sccache, pnpm, Go, images Podman) restent, dans
`/var/lib/cabanon-ci/cache` : on peut le vider à tout moment.

Le runner se réenregistre à chaque job : il lui faut un jeton d'accès
personnel *fine-grained* (pas un jeton d'enregistrement, valable une heure),
créé sur <https://github.com/settings/personal-access-tokens/new> :
propriétaire `RustyShare`, dépôt `RustyShare/Cabanon` seul, permission
*Administration : Read and write* (rien d'autre), expiration la plus longue
permise (à renouveler avant qu'il expire : le runner s'arrête alors).

```sh
ssh root@lbv.libr.fr
( umask 077; printf '%s' 'github_pat_...' > /var/lib/secrets/github-runner-cabanon )
systemctl restart github-runner-cabanon
journalctl -u github-runner-cabanon -e
```

Le runner apparaît sous *Settings → Actions → Runners* du dépôt. Pour
renvoyer les jobs chez GitHub (si la facturation le permet), poser la
variable de dépôt `CI_RUNS_ON` à `"ubuntu-latest"` ; l'enlever les ramène sur
lbv.
