# Ampersand installer

One command installs N2DYI's builds of the [Ampersand](https://github.com/Ampersand-ASL)
AllStarLink programs:

```sh
curl -fsSL https://borris84.github.io/ampersand/install.sh | sudo bash
```

It says which Linux and architecture it found and which programs can go on it, asks
which ones you want and the few settings they need, and installs them as services. Run
it again to upgrade: the settings are kept. The web page:
<https://borris84.github.io/ampersand/>.

| Program | What it is | Runs on |
|---|---|---|
| [amp-hub](https://github.com/borris84/amp-hub) | A conference hub: AllStarLink nodes, apps and EchoLink stations together, no radio | Debian 13, amd64 or arm64 |
| [asl-parrot](https://github.com/borris84/asl-parrot) | An echo test node, with a report on the caller's audio | Debian 13, amd64 or arm64 |
| [amp-server](https://github.com/borris84/amp-server) | A node with a radio (USB radio interface), set up from its web page | Debian 13, amd64 or arm64 |
| [amp-central](https://github.com/borris84/amp-central) | A web page for all of your hubs | Debian 12/13, Ubuntu 22.04+, any architecture |

## Without questions

```sh
curl -fsSL https://borris84.github.io/ampersand/install.sh | sudo bash -s -- --install amp-hub --node 506310 --password secret
curl -fsSL https://borris84.github.io/ampersand/install.sh | sudo bash -s -- --upgrade
curl -fsSL https://borris84.github.io/ampersand/install.sh | sudo bash -s -- --uninstall amp-hub
```

`--help` lists every option (`--version`, `--from` for release files you have already,
`--no-start`, `--purge`, and the settings for each program).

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
