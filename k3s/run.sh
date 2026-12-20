#!/bin/sh
# Supervisor mounts cgroups read-only; k3s needs to write there (cgroup v2)
mount -o remount,rw /sys/fs/cgroup 2>&1 || echo "WARN: cgroup remount failed"
mount --make-rshared / 2>/dev/null || :

# Extra API server names/IPs from the add-on option "tls_san" (comma separated)
SAN_ARGS=""
if [ -f /data/options.json ]; then
  for s in $(sed -n 's/.*"tls_san": *"\([^"]*\)".*/\1/p' /data/options.json | tr ',' ' '); do
    SAN_ARGS="$SAN_ARGS --tls-san $s"
  done
fi

# shellcheck disable=SC2086
exec /bin/k3s server \
  --node-name hub \
  --data-dir /data/k3s \
  --write-kubeconfig /config/kubeconfig.yaml \
  --write-kubeconfig-mode 0600 \
  --disable traefik \
  --disable servicelb \
  $SAN_ARGS
