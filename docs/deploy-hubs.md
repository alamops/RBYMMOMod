# Deploying the public hubs

The project runs three hubs, one droplet each: generation 1 (Red / Blue /
Yellow), 2 (Gold) and 3 (FireRed / LeafGreen / Emerald). The
**Deploy hubs** workflow (`.github/workflows/deploy-hubs.yml`) keeps them on
the same PROTOCOL as the mod zip players download.

## What happens on a release

1. A merge to `main` bumps `manifest.json`; **Release** publishes `vX.Y.Z`.
2. When Release finishes green, **Deploy hubs** compares `M.PROTOCOL` in
   `src/Config.lua` at `vX.Y.Z` with the release before it.
3. If PROTOCOL is the same, nothing is deployed: the running hubs already
   accept the new zip. The run summary says so.
4. If PROTOCOL changed, one job per generation SSHes into that droplet and
   runs `scripts/upgrade-server.sh --version vX.Y.Z --generation N`, fetched
   from that tag. The script keeps the Docker volume (join code, bans,
   ranking, history), rebuilds, waits for the healthcheck, and the job then
   checks the hub reports `X.Y.Z`. Old unused images are pruned so the 10 GB
   disk of a $4 droplet does not fill up.

A job failing on one droplet does not stop the other two. Players are kicked
for the few seconds the container restarts.

To deploy without a PROTOCOL change (a hub-only fix, or a retry), open
Actions > Deploy hubs > Run workflow. Inputs: a tag (empty = newest release),
which generations, and **dry run**, which connects and prints from/to
without changing anything. A dry run is the way to test the setup below.

## One-time setup

### 1. A deploy key

On your own machine:

```sh
ssh-keygen -t ed25519 -N '' -C rby-mmo-deploy -f rby-mmo-deploy
```

Add `rby-mmo-deploy.pub` to `~/.ssh/authorized_keys` of the deploy user
(root, unless you use another one that can run Docker) on all three
droplets:

```sh
ssh root@GEN1_IP 'cat >> ~/.ssh/authorized_keys' < rby-mmo-deploy.pub
# same for GEN2_IP and GEN3_IP
```

### 2. Pin the host keys

```sh
ssh-keyscan -t ed25519 GEN1_IP GEN2_IP GEN3_IP > known_hosts
```

Check the fingerprints (`ssh-keygen -lf known_hosts`) against the droplets'
own (`ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub` on each, or the
DigitalOcean console).

### 3. Repository secrets

Settings > Secrets and variables > Actions > New repository secret:

| Secret | Value |
|---|---|
| `HUB_SSH_KEY` | contents of `rby-mmo-deploy` (the private key) |
| `HUB_KNOWN_HOSTS` | contents of `known_hosts` |
| `HUB_GEN1_HOST` | Gen 1 droplet IP |
| `HUB_GEN2_HOST` | Gen 2 droplet IP |
| `HUB_GEN3_HOST` | Gen 3 droplet IP |
| `HUB_SSH_USER` | optional, default `root` |
| `HUB_GEN1_DIR` … `HUB_GEN3_DIR` | optional; the checkout path, if the script cannot find it from the running container |

A generation with no `HUB_GENn_HOST` is skipped, so you can start with one
droplet. The jobs run in the `hubs` environment; add required reviewers to it
(Settings > Environments > hubs) if you want to press a button before each
deploy.

Then delete the local copy of the private key.

### 4. Move the Gen 1 hub onto the managed setup

`upgrade-server.sh` upgrades a hub that `run-server.sh` installed: a git
clone started with `docker compose`. A hub started by hand (release zip
unzipped with `wget` / `unzip`, then `docker run`) is not one, so the
workflow fails on it with "no hub checkout found" and changes nothing.

Run this once on that droplet, as root:

```sh
curl -fsSL https://raw.githubusercontent.com/alamops/RBYMMOMod/main/scripts/adopt-legacy-hub.sh \
  | bash -s -- --generation 1 --dry-run     # read the plan first
curl -fsSL https://raw.githubusercontent.com/alamops/RBYMMOMod/main/scripts/adopt-legacy-hub.sh \
  | bash -s -- --generation 1
```

It finds the old container, clones the newest release into
`/opt/RBYMMOMod`, builds the image while the old hub keeps serving, stops the
old container, copies its `/data` (join code included) into the compose
volume, and starts the new hub on the same port. If any step after the stop
fails, the old hub is started again. The old container is kept, stopped, as
`rby-mmo-hub-legacy`; remove it with `docker rm rby-mmo-hub-legacy` once
players have joined fine. Its data is never deleted.

Pass `--container <name>` if the old container is not called `rby-mmo-hub`
and does not publish 7788, and `--port` if you want a different host port.
