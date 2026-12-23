# Ampersand installer

One command installs N2DYI's builds of the [Ampersand](https://github.com/Ampersand-ASL)
AllStarLink programs:

```sh
curl -fsSL https://borris84.github.io/ampersand/install.sh | sudo bash
```

It says which Linux and architecture it found and which programs can go on it, asks
which ones you want and the few settings they need, and installs them as services. The
web page: <https://borris84.github.io/ampersand/>.

| Program | What it is | Runs on |
|---|---|---|
| [amp-hub](https://github.com/borris84/amp-hub) | A conference hub: AllStarLink nodes, apps and EchoLink stations together, no radio | Debian 13, amd64 or arm64 |
| [asl-parrot](https://github.com/borris84/asl-parrot) | An echo test node, with a report on the caller's audio | Debian 13, amd64 or arm64 |
| [amp-server](https://github.com/borris84/amp-server) | A node with a radio (USB radio interface), set up from its web page | Debian 13, amd64 or arm64 |
| [amp-central](https://github.com/borris84/amp-central) | A web page for all of your hubs | Debian 12/13, Ubuntu 22.04+, any architecture |

## Upgrading

```sh
curl -fsSL https://borris84.github.io/ampersand/install.sh | bash -s -- --check
curl -fsSL https://borris84.github.io/ampersand/install.sh | sudo bash -s -- --upgrade
```

`--check` says, for each program installed, its version and whether a newer release is
out. It changes nothing and doesn't need sudo. Its exit status is 0 when everything is
up to date, 10 when there are upgrades, and 1 when it couldn't tell.

`--upgrade` installs the newer releases and restarts those programs, which drops their
calls for a moment. Programs that are up to date are left alone, so it is safe to run
it from cron, ex: every night at 4:00 (`/etc/cron.d/ampersand-upgrade`):

```
0 4 * * * root curl -fsSL https://borris84.github.io/ampersand/install.sh | bash -s -- --upgrade > /var/log/ampersand-upgrade.log 2>&1
```

An upgrade keeps the settings (`/etc/<name>.env` and the others) and the data in
`/var/lib/<name>`. A new release's new settings have defaults, so the old settings file
keeps working; the release's example is in `/usr/share/ampersand/<name>/`. `--force`
reinstalls even what is up to date. Running the installer without options also shows,
for each program, whether a newer release is out.

## Without questions

```sh
curl -fsSL https://borris84.github.io/ampersand/install.sh | sudo bash -s -- --install amp-hub --node 506310 --password secret
curl -fsSL https://borris84.github.io/ampersand/install.sh | sudo bash -s -- --upgrade
curl -fsSL https://borris84.github.io/ampersand/install.sh | sudo bash -s -- --uninstall amp-hub
```

`--help` lists every option (`--version`, `--from` for release files you have already,
`--no-start`, `--purge`, and the settings for each program).

## The firewall

When amp-server is first installed and firewalld (ex: on ASL3) or ufw is running, the
installer opens the TCP port of its web page. An upgrade doesn't touch the firewall, and
`--uninstall` closes the port again if the installer opened it. If you change
`AMP_SERVER_HTTP_PORT` later, open the new port yourself. Other firewalls (your router's,
a cloud provider's, your own nftables rules) and the UDP port for calls are up to you.

If the web page has no password, the installer asks before it opens the port. Without
questions (`--install`), it leaves the port closed: give it `--http-password` to have it
opened.

## Speech on amp-server

amp-server can speak on its radio (off until it is turned on, on its configuration page). The
installer adds eSpeak NG for it. DECtalk is one more engine: it has no open licence, so it isn't
part of a release, but the installer builds it on your computer if you say yes to that question, or 
later with:

```sh
curl -fsSL https://borris84.github.io/ampersand/install.sh | sudo bash -s -- --install amp-server --with-dectalk
```

## Switching from AllStarLink (Asterisk) to amp-server

When amp-server is installed on a computer that runs AllStarLink (Asterisk with app_rpt,
ASL3, ASL2 or HamVoIP), the installer offers to take its settings: the node number and
its password, the IAX port, and the AMI users, so that allmon3, Supermon or AllScan keep
working as they are. Then, separately, it asks before it stops Asterisk (and keeps it
from starting at boot) and starts amp-server in its place. Nothing in `/etc/asterisk` is
changed, and the way back is in `/etc/amp-server/back-to-allstarlink.txt`:

```sh
sudo systemctl disable --now amp-server
sudo systemctl enable --now asterisk
```

amp-server runs one node: when rpt.conf has several, it asks which. The radio interface
is set up on amp-server's web page afterwards. Without questions, `--import-asl` does
both steps (the first node with a password, or `--node`).

## Where things go

| What | Where |
|---|---|
| The programs | `/usr/bin/<name>`, `/usr/bin/<name>-rx`; amp-central in `/opt/amp-central` |
| Piper (the hub's and the parrot's speech) | `/usr/lib/ampersand`, `/usr/share/ampersand/piper` |
| Settings | `/etc/amp-hub.env`, `/etc/asl-parrot.env`, `/etc/amp-server.env` (its web page writes `/var/lib/amp-server/amp-server.json`), `/etc/amp-central.toml` |
| Data | `/var/lib/<name>` |
| Services | `systemctl status <name>`, `journalctl -u <name> -f` |

## How the releases are made

Each program's repository has a release workflow: a tag like `v2026.12.04` builds it on
Debian 13 for amd64 and arm64 and publishes the tarballs (with `SHA256SUMS`, which the
installer checks) as a GitHub release. The installer takes the latest release.

## License

GNU General Public License, version 3 or later.
