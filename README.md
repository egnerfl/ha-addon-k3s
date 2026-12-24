# ha-addon-k3s

Home Assistant OS add-on that runs a single-node [k3s](https://k3s.io) cluster.

## Install

Settings > Apps > Store > menu > Repositories, add `https://github.com/egnerfl/ha-addon-k3s`, then install **k3s**.

- Turn off **Protection mode** (k3s needs privileges). Boot is `manual` by default.
- Option `tls_san`: extra names/IPs for the API server certificate, comma separated.
- The kubeconfig is written to the add-on config folder (`/addon_configs/<slug>/kubeconfig.yaml`); replace `127.0.0.1` with the host address.
- Data lives in `/data/k3s` and is excluded from HA backups (Supervisor matches `backup_exclude` against the full host path, so the pattern is the directory suffix `<slug>/k3s`; `/data/**` never matched).

## Versioning

The add-on version is `X.Y.Z.K.R` for the k3s image tag `vX.Y.Z-k3sK` plus an add-on revision R (for example `1.35.12.1.17` is `v1.35.12-k3s1`, revision 17). Home Assistant only offers an update when the new version compares as newer, and the old `v1.35.12-k3s1-rN` form never did (the update entity stayed off and the button stayed disabled). Dotted numbers compare correctly, including `.9` to `.10`. Renovate opens a PR when a new tag appears. Patch updates auto-merge after CI passes; minor and major updates need a manual merge.

## Host kernel parameters

The kubelet sets `vm.overcommit_memory=1`, `kernel.panic=10` and `kernel.panic_on_oops=1`, which are host-wide. The add-on saves the original values in `/data/sysctl-original` when it starts and restores them when it stops. After a hard kill they stay modified until the add-on is stopped cleanly or the host reboots.

## Watchdog

`watchdog` checks the API port 6443 every 30 s; with the Watchdog switch on, the Supervisor restarts the add-on when the port stops answering or the container exits unexpectedly. A restart goes through the graceful stop below.

## Stopping

On stop the add-on drains the node first, so every pod gets SIGTERM and its own grace period (SQLite apps close cleanly), then stops k3s. Pods outlive k3s, and PID 1 exiting would SIGKILL them. The node is cordoned afterwards and uncordoned automatically on the next start. The Supervisor stop timeout is 240 s (`timeout` in `config.yaml`), the drain itself is limited to 150 s.

The last number is the revision for changes to the add-on itself; reset it to 1 when the k3s tag changes.

## Networking

HAOS kernels have no legacy iptables support (no `multiport`, `statistic`, `REJECT` match/target), so kube-proxy runs in nftables mode and the iptables-based network policy controller is disabled.

## Published ports

| Container port | Host port | Purpose |
| --- | --- | --- |
| 6443 | 6443 | Kubernetes API |
| 30080 | 80 | NodePort 30080, the Traefik web entrypoint |
| 30443 | 443 | NodePort 30443, the Traefik websecure entrypoint |

Host ports 80 and 443 must be free: stop (and set to manual start) any other add-on that publishes them, such as Nginx Proxy Manager, before starting this one. A host port can also be changed per installation under the add-on's Network settings without a new version.
