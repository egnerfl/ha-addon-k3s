#!/bin/sh
# Kernel parameters the kubelet wants; they are host-wide, so originals are saved and restored on stop
SYSCTLS="vm/overcommit_memory=1 kernel/panic=10 kernel/panic_on_oops=1 fs/inotify/max_user_instances=8192 fs/inotify/max_user_watches=524288"
SAVED=/data/sysctl-original

# Supervisor mounts cgroups and /proc/sys read-only; k3s needs both writable
mount -o remount,rw /sys/fs/cgroup 2>&1 || echo "WARN: cgroup remount failed"
mount -o remount,rw /proc/sys 2>&1 || echo "WARN: /proc/sys remount failed"
mount --make-rshared / 2>/dev/null || :

# cgroup v2: the container cgroup can start out threaded, which blocks the memory controller.
# Make it a plain domain, move processes into a child group, then enable controllers for k3s.
CG=/sys/fs/cgroup
if [ -f "$CG/cgroup.controllers" ]; then
  echo "cgroup initial: type=$(cat "$CG/cgroup.type") subtree=[$(cat "$CG/cgroup.subtree_control")] procs=$(wc -l < "$CG/cgroup.procs") children=[$(find "$CG" -mindepth 1 -maxdepth 1 -type d -exec basename {} \; | tr '\n' ' ')]"
  if [ "$(cat "$CG/cgroup.type")" != "domain" ]; then
    echo domain > "$CG/cgroup.type" 2>&1 || echo "WARN: could not set cgroup.type=domain"
  fi
  mkdir -p "$CG/init"
  xargs -rn1 < "$CG/cgroup.procs" > "$CG/init/cgroup.procs" 2>/dev/null || :
  sed -e 's/ / +/g' -e 's/^/+/' < "$CG/cgroup.controllers" > "$CG/cgroup.subtree_control" 2>&1 || echo "WARN: could not enable controllers"
  echo "cgroup prepared: type=$(cat "$CG/cgroup.type") subtree=[$(cat "$CG/cgroup.subtree_control")]"
fi

# Keep the first saved set, so a crashed run never records modified values as the originals
if [ ! -f "$SAVED" ]; then
  for kv in $SYSCTLS; do
    k=${kv%%=*}
    echo "$k=$(cat "/proc/sys/$k")"
  done > "$SAVED"
fi

# Many pods plus device plugins exhaust the default inotify instance limit (128)
echo 8192 > /proc/sys/fs/inotify/max_user_instances 2>/dev/null || echo "WARN: could not raise inotify instances"
echo 524288 > /proc/sys/fs/inotify/max_user_watches 2>/dev/null || echo "WARN: could not raise inotify watches"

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
  for d in /sys/fs/cgroup /sys/fs/cgroup/init /sys/fs/cgroup/kubepods /sys/fs/cgroup/k3s; do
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

KUBECONFIG_FILE=/config/kubeconfig.yaml
# k3s is a multi-call binary: "k3s kubectl" breaks here, argv[0]=kubectl works
KUBECTL=/tmp/kubectl
ln -sf /bin/k3s "$KUBECTL"
echo "kubectl self-check: $("$KUBECTL" version --client 2>&1 | head -1)"
DRAIN_TIMEOUT=150

# shellcheck disable=SC2086
/bin/k3s server \
  --node-name hub \
  --data-dir /data/k3s \
  --write-kubeconfig "$KUBECONFIG_FILE" \
  --write-kubeconfig-mode 0600 \
  --disable traefik \
  --disable servicelb \
  --disable-network-policy \
  --kube-proxy-arg=proxy-mode=nftables \
  $SAN_ARGS &
PID=$!

# A stop leaves the node cordoned (see graceful_stop); undo it once the API is back
(
  until KUBECONFIG="$KUBECONFIG_FILE" "$KUBECTL" get node hub >/dev/null 2>&1; do sleep 5; done
  KUBECONFIG="$KUBECONFIG_FILE" "$KUBECTL" uncordon hub
) &

# Pods outlive k3s and PID 1 exiting would SIGKILL them, so drain first: every pod gets SIGTERM and its grace period
stopping=0
graceful_stop() {
  [ "$stopping" = 1 ] && return 0
  stopping=1
  echo "Stop requested: draining node (up to ${DRAIN_TIMEOUT}s)"
  if [ -f "$KUBECONFIG_FILE" ]; then
    out=$(KUBECONFIG="$KUBECONFIG_FILE" "$KUBECTL" drain hub --ignore-daemonsets --delete-emptydir-data \
      --force --disable-eviction --timeout="${DRAIN_TIMEOUT}s" 2>&1) || echo "WARN: drain incomplete (rc=$?)"
    echo "$out"
    { date; echo "$out"; } > /config/last-stop.log
  else
    echo "WARN: no kubeconfig, skipping drain"
  fi
  kill -TERM $PID 2>/dev/null
  wait $PID
  restore_sysctls
  exit 0
}
trap graceful_stop TERM INT

wait $PID
rc=$?
[ "$rc" -ne 0 ] && dump_cgroups
restore_sysctls
exit $rc
