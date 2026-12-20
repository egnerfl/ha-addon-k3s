# ha-addon-k3s

Home Assistant OS add-on that runs a single-node [k3s](https://k3s.io) cluster.

## Install

Settings > Apps > Store > menu > Repositories, add `https://github.com/egnerfl/ha-addon-k3s`, then install **k3s**.

- Turn off **Protection mode** (k3s needs privileges). Boot is `manual` by default.
- Option `tls_san`: extra names/IPs for the API server certificate, comma separated.
- The kubeconfig is written to the add-on config folder (`/addon_configs/<slug>/kubeconfig.yaml`); replace `127.0.0.1` with the host address.
- Data lives in `/data` and is excluded from HA backups.

## Versioning

The add-on version equals the k3s image tag (for example `v1.35.12-k3s1`). Renovate opens a PR when a new tag appears. Patch updates auto-merge after CI passes; minor and major updates need a manual merge.

## Known limitation

The kubelet wants to set host kernel parameters (`vm.overcommit_memory`, `kernel.panic`, `kernel.panic_on_oops`), which are read-only inside the add-on. See the open issue for the current state.
