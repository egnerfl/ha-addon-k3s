#!/bin/sh
# Kernel parameters the kubelet wants; they are host-wide, so originals are saved and restored on stop
SYSCTLS="vm/overcommit_memory=1 kernel/panic=10 kernel/panic_on_oops=1"
SAVED=/data/sysctl-original

# Supervisor mounts cgroups and /proc/sys read-only; k3s needs both writable
mount -o remount,rw /sys/fs/cgroup 2>&1 || echo "WARN: cgroup remount failed"
mount -o remount,rw /proc/sys 2>&1 || echo "WARN: /proc/sys remount failed"
mount --make-rshared / 2>/dev/null || :

# Keep the first saved set, so a crashed run never records modified values as the originals
if [ ! -f "$SAVED" ]; then
  for kv in $SYSCTLS; do
    k=${kv%%=*}
    echo "$k=$(cat "/proc/sys/$k")"
  done > "$SAVED"
fi

restore_sysctls() {
  [ -f "$SAVED" ] || return 0
  while IFS='=' read -r k v; do
    echo "$v" > "/proc/sys/$k" 2>/dev/null || echo "WARN: could not restore $k"
  done < "$SAVED"
  rm -f "$SAVED"
  echo "Restored host kernel parameters"
}

dump_cgroups() {
  echo "--- cgroup debug ---"
  echo "self: $(cat /proc/self/cgroup)"
  for d in /sys/fs/cgroup /sys/fs/cgroup/init /sys/fs/cgroup/kubepods; do
    if [ -d "$d" ]; then
      echo "$d type=$(cat "$d/cgroup.type" 2>&1) subtree=[$(cat "$d/cgroup.subtree_control" 2>&1)] controllers=[$(cat "$d/cgroup.controllers" 2>&1)] procs=$(wc -l < "$d/cgroup.procs")"
    else
      echo "$d missing"
    fi
  done
}

# Extra API server names/IPs from the add-on option "tls_san" (comma separated)
SAN_ARGS=""
if [ -f /data/options.json ]; then
  for s in $(sed -n 's/.*"tls_san": *"\([^"]*\)".*/\1/p' /data/options.json | tr ',' ' '); do
    SAN_ARGS="$SAN_ARGS --tls-san $s"
  done
fi

# shellcheck disable=SC2086
/bin/k3s server \
  --node-name hub \
  --data-dir /data/k3s \
  --write-kubeconfig /config/kubeconfig.yaml \
  --write-kubeconfig-mode 0600 \
  --disable traefik \
  --disable servicelb \
  $SAN_ARGS &
PID=$!

trap 'restore_sysctls; kill -TERM $PID 2>/dev/null; wait $PID; exit 0' TERM INT
wait $PID
rc=$?
[ "$rc" -ne 0 ] && dump_cgroups
restore_sysctls
exit $rc
