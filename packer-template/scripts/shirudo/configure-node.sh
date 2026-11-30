#!/usr/bin/env bash
# Turn the Ubuntu builder, now running the shirudo kernel, into a hetzner-shirudo-kubernetes
# node image: NetworkManager networking, classic sshd, no unattended upgrades,
# the shirudo target with the operator's certificate, its authenticated
# images and a software TPM started from the initrd. Runs as root.
#
# Environment: RELEASE_BASE_URL     https://github.com/<repo>/releases/download
#              ASSETS_RELEASE_TAG
#              RUNC_RELEASE_TAG
#              IMAGE_DIR            uploaded copy of shirudo/image
#              EXTRA_PACKAGES       space-separated, optional
#              TIMEZONE
set -euo pipefail

: "${RELEASE_BASE_URL:?}"
: "${ASSETS_RELEASE_TAG:?}"
: "${RUNC_RELEASE_TAG:?}"
: "${IMAGE_DIR:?}"
: "${TIMEZONE:=UTC}"
[[ -f "${IMAGE_DIR}/dracut/91shirudo-swtpm/module-setup.sh" ]] \
    || { echo "uploaded image files missing under ${IMAGE_DIR}" >&2; ls -laR "${IMAGE_DIR}" >&2 || true; exit 1; }

export DEBIAN_FRONTEND=noninteractive
apt_get=(apt-get -o DPkg::Lock::Timeout=600 -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)

kernel_release="$(cat /etc/shirudo-kernel-release)"
[[ "$(uname -r)" == "$kernel_release" ]] \
    || { echo "running $(uname -r), expected ${kernel_release}" >&2; exit 1; }
grep -qw 'bpf.keyring_unsealed=1' /proc/cmdline
grep -qw 'dm_verity.keyring_unsealed=1' /proc/cmdline
grep -qw 'dummy.numdummies=0' /proc/cmdline
if ip link show dummy0 >/dev/null 2>&1; then echo "dummy0 exists; cloud-init would pick it" >&2; exit 1; fi
grep -qw bpf /sys/kernel/security/lsm

# --- Distribution kernels, now that ours is running --------------------------
mapfile -t distro_kernels < <(dpkg-query -W -f '${Package}\n' 'linux-image-*' 'linux-modules-*' \
    'linux-headers-*' 'linux-generic*' 'linux-virtual*' 'linux-kvm*' 2>/dev/null \
    | grep -v -- "${kernel_release}" || true)
if [[ "${#distro_kernels[@]}" -gt 0 ]]; then
    "${apt_get[@]}" purge -y "${distro_kernels[@]}"
fi

# --- Packages ----------------------------------------------------------------
"${apt_get[@]}" update
# shellcheck disable=SC2086
"${apt_get[@]}" install -y --no-install-recommends \
    bash-completion ca-certificates cifs-utils cryptsetup curl jq lvm2 \
    network-manager nfs-common open-iscsi swtpm tpm2-tools xfsprogs \
    wireguard-tools ${EXTRA_PACKAGES:-}
"${apt_get[@]}" install -y --no-install-recommends 'libtss2-tcti-device0t64' \
    || "${apt_get[@]}" install -y --no-install-recommends 'libtss2-tcti-device0'
# snapd needs AppArmor, which this kernel does not carry; the custom kernel
# must not be replaced behind the cluster's back; the kernel has no
# dm-multipath, so multipathd only fails.
"${apt_get[@]}" purge -y snapd unattended-upgrades apparmor multipath-tools 2>/dev/null || true
systemctl disable --now apt-daily.timer apt-daily-upgrade.timer 2>/dev/null || true

# --- Networking: NetworkManager, as hetzner-shirudo-kubernetes's nmcli scripts expect ------
cat > /etc/cloud/cloud.cfg.d/90-hetzner-shirudo-kubernetes-network-manager.cfg <<'EOF'
system_info:
  network:
    renderers: [network-manager]
    activators: [network-manager]
EOF
rm -f /etc/netplan/*.yaml
systemctl disable systemd-networkd.service systemd-networkd.socket \
    systemd-networkd-wait-online.service 2>/dev/null || true
systemctl enable NetworkManager.service NetworkManager-wait-online.service
install -d -m 0755 /etc/NetworkManager/conf.d
cat > /etc/NetworkManager/conf.d/00-hetzner-shirudo-kubernetes-keyfile.conf <<'EOF'
[main]
plugins=keyfile
EOF

# --- /bin/sh is bash, as on MicroOS and Leap Micro -----------------------------
# Terraform's remote-exec runs the module's scripts with /bin/sh, and they use
# bash builtins such as source. The diversion keeps dash updates off /bin/sh.
dpkg-divert --local --no-rename --divert /usr/bin/sh.distrib --add /usr/bin/sh
ln -sf bash /usr/bin/sh
[[ "$(readlink -f /bin/sh)" == /usr/bin/bash ]]

# --- sshd as a plain service, so hetzner-shirudo-kubernetes's port drop-in applies ---------
systemctl disable ssh.socket 2>/dev/null || true
rm -f /etc/systemd/system/ssh.service.d/00-socket.conf
systemctl enable ssh.service

# --- shirudo target ----------------------------------------------------------
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
base="${RELEASE_BASE_URL}/${ASSETS_RELEASE_TAG}"
curl -fsSL --retry 5 -o "$work/SHA256SUMS" "$base/SHA256SUMS"
for file in shirudo-image-assets.tar.gz shirudo-target_amd64.deb bpf-cert.der; do
    curl -fsSL --retry 5 -o "$work/$file" "$base/$file"
done
(cd "$work" && sha256sum -c --quiet SHA256SUMS)

"${apt_get[@]}" install -y --no-install-recommends "$work/shirudo-target_amd64.deb"
install -d -o root -g root -m 0755 /var/lib/shirudo/keys
install -o root -g root -m 0644 "$work/bpf-cert.der" /var/lib/shirudo/keys/cert.der

assets="$work/assets"
mkdir -p "$assets"
tar -xzf "$work/shirudo-image-assets.tar.gz" -C "$assets"
runtime_root_hash="$(cat "$assets/runtime.roothash")"
grep -Fxq "runtime.root_hash = ${runtime_root_hash}" "$assets/initrd-bootstrap.conf"
grep -Fxq 'runtime.image = /var/lib/shirudo/images/runtime' "$assets/initrd-bootstrap.conf"
chown root:root "$assets/initrd-bootstrap.conf"
chmod 0644 "$assets/initrd-bootstrap.conf"

install -d -o root -g root -m 0755 /var/lib/shirudo/images
for prefix in initial runtime; do
    for suffix in img verity roothash p7s; do
        install -o root -g root -m 0644 "$assets/${prefix}.${suffix}" \
            "/var/lib/shirudo/images/${prefix}.${suffix}"
    done
done
install -D -o root -g root -m 0644 "$assets/runtime-service.conf" \
    /etc/systemd/system/shirudo.service.d/verity.conf

# Periodic units run the runtime image's binary, the only one with authority.
declare -A runtime_exec=(
    [shirudo-keepalive]='ExecStart=/run/shirudo/runtime/usr/bin/shirudo status --otel'
    [shirudo-map-export]='ExecStart=/run/shirudo/runtime/usr/bin/shirudo upatch map --all'
    [shirudo-bpm-tree-sync]='ExecStart=/run/shirudo/runtime/usr/bin/shirudo bpm tree sync'
    [shirudo-bpm-repo-update]=$'ExecStart=-/run/shirudo/runtime/usr/bin/shirudo bpm repo update\nExecStart=/run/shirudo/runtime/usr/bin/shirudo bpm upgrade'
)
for service in "${!runtime_exec[@]}"; do
    install -d -m 0755 "/etc/systemd/system/${service}.service.d"
    printf '[Service]\nExecStart=\n%s\n' "${runtime_exec[$service]}" \
        > "/etc/systemd/system/${service}.service.d/runtime.conf"
done
ln -sf /run/shirudo/runtime/usr/bin/shirudo /usr/local/bin/shirudo

# --- Software TPM --------------------------------------------------------------
install -d -m 0755 /usr/lib/dracut/modules.d/91shirudo-swtpm
install -m 0755 "$IMAGE_DIR"/dracut/91shirudo-swtpm/module-setup.sh \
    "$IMAGE_DIR"/dracut/91shirudo-swtpm/shirudo-swtpm-load-state.sh \
    /usr/lib/dracut/modules.d/91shirudo-swtpm/
install -m 0644 "$IMAGE_DIR"/dracut/91shirudo-swtpm/shirudo-swtpm.service \
    "$IMAGE_DIR"/dracut/91shirudo-swtpm/shirudo-initrd-swtpm.conf \
    /usr/lib/dracut/modules.d/91shirudo-swtpm/
# Known, not enabled, on the root file system: see the unit's comment.
install -m 0644 "$IMAGE_DIR"/dracut/91shirudo-swtpm/shirudo-swtpm.service \
    /usr/lib/systemd/system/shirudo-swtpm.service
install -D -m 0755 "$IMAGE_DIR"/systemd/persist-state.sh /usr/libexec/shirudo-swtpm/persist-state
install -m 0644 "$IMAGE_DIR"/systemd/shirudo-swtpm-persist.service \
    "$IMAGE_DIR"/systemd/shirudo-swtpm-persist-periodic.service \
    "$IMAGE_DIR"/systemd/shirudo-swtpm-persist.timer /etc/systemd/system/
systemctl enable shirudo-swtpm-persist.service shirudo-swtpm-persist.timer
# Empty: each server manufactures its own TPM on first boot.
rm -rf /var/lib/shirudo-swtpm
install -d -m 0700 /var/lib/shirudo-swtpm
# Later dracut runs (package triggers) keep the module.
echo 'add_dracutmodules+=" shirudo-swtpm "' > /etc/dracut.conf.d/90-shirudo-swtpm.conf

# --- Container runtime ---------------------------------------------------------
# Stock runc cannot start containers here: shirudo refuses its cgroup v2 device
# filter. The patched runc runs without it. k3s and rke2 only register an extra
# runc-compatible runtime when they find a binary named crun, so it is installed
# under that name and made the default runtime.
runc_base="${RELEASE_BASE_URL}/${RUNC_RELEASE_TAG}"
curl -fsSL --retry 5 -o "$work/runc-SHA256SUMS" "$runc_base/SHA256SUMS"
curl -fsSL --retry 5 -o "$work/runc-shirudo" "$runc_base/runc-shirudo"
(cd "$work" && grep ' runc-shirudo$' runc-SHA256SUMS | sha256sum -c --quiet)
install -m 0755 "$work/runc-shirudo" /usr/local/sbin/crun
/usr/local/sbin/crun --version
for distro in k3s rke2; do
    install -D -m 0644 "$IMAGE_DIR/containerd/50-shirudo-runtime.yaml" \
        "/etc/rancher/${distro}/config.yaml.d/50-shirudo-runtime.yaml"
done

# --- Initrd ------------------------------------------------------------------
# awk reads all input: an early exit would SIGPIPE ldconfig under pipefail.
tcti_device="$(ldconfig -p | awk '$1 == "libtss2-tcti-device.so.0" && !found { print $NF; found = 1 }')"
[[ -n "$tcti_device" && -r "$tcti_device" ]]
shirudo-gen-initrd --kver "$kernel_release" \
    --binary "$assets/shirudo-target" \
    --binary-path /usr/bin/shirudo \
    --bootstrap-conf "$assets/initrd-bootstrap.conf" \
    -- --no-hostonly --install "$tcti_device" --add shirudo-swtpm
initrd="/boot/initrd.img-${kernel_release}"
shirudo-gen-initrd --check "$initrd"
listing="$(lsinitrd "$initrd")"
for needle in libtss2-tcti-device.so.0 usr/bin/swtpm shirudo-swtpm.service \
    shirudo-initrd.service.d/swtpm.conf; do
    grep -q -- "$needle" <<<"$listing" || { echo "${needle} missing from ${initrd}" >&2; exit 1; }
done
if grep -Eq '(^|[[:space:]])etc/hostname([[:space:]]|$)' <<<"$listing"; then
    echo "builder hostname embedded in ${initrd}" >&2
    exit 1
fi
update-grub

# --- hetzner-shirudo-kubernetes integration ------------------------------------------------
# system-upgrade-controller mounts this SUSE trust-store path as a hostPath
# directory; its image brings its own CA bundle.
install -d -m 0755 /var/lib/ca-certificates
install -d -m 0755 /etc/hetzner-shirudo-kubernetes
echo shirudo > /etc/hetzner-shirudo-kubernetes/os
systemctl enable iscsid.service 2>/dev/null || true

ln -snf "/usr/share/zoneinfo/${TIMEZONE}" /etc/localtime
printf '%s\n' "$TIMEZONE" > /etc/timezone
