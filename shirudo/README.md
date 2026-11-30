# shirudo nodes

This fork adds a third node OS, `os = "shirudo"`. It runs Ubuntu with a
[shirudo](https://shirudo.dev) bpf-next kernel: BPF loads are limited to
loaders signed with your key, and every upatch change is measured into a TPM.

shirudo is pre-release. Treat this as a lab setup, not production.

## Security caveat: software TPM

Hetzner Cloud has no vTPM. Each shirudo node runs
[swtpm](https://github.com/stefanberger/swtpm) behind the kernel's vTPM proxy.
swtpm starts in the initrd, and its state lives in `/run/shirudo-swtpm` and
`/var/lib/shirudo-swtpm` on the node's own disk.

What still holds:

- Only BPF signed with your key loads.
- The shirudo guards protect its runtime from root.
- Upatch changes are recorded in the measurement register.

What does not hold:

- Hardware-rooted attestation. Anyone with root or the disk can read or
  replace the TPM's state, and so forge `shirudo attest` evidence.
- PCR 11. There is no measured UKI, because Hetzner x86 boots via BIOS. shirudo
  logs that PCR 11 holds no phase measurement.

If you need real attestation, run on hardware with a TPM.

## Pieces

| Path | What it does |
| --- | --- |
| `SHIRUDO_REF` | The pinned shirudo commit. Both workflows build from it. |
| `kernel/hetzner-k8s.x86-64.conf` | Kernel config added on top of shirudo's CI kernel: virtio-scsi, PCI hotplug, cgroup v2, netfilter/IPVS/VXLAN/WireGuard, the vTPM proxy and zram. |
| `.github/workflows/shirudo-kernel.yaml` | Builds the kernel. Publishes a `shirudo-kernel-*` prerelease with the debs, config, BTF and the corresponding source. |
| `certs/bpf.der`, `certs/config.der` | Your public operator certificates. |
| `.github/workflows/shirudo-assets.yaml` | Builds the dm-verity runtime and initial config images that trust your certificates. Publishes a `shirudo-assets-*` prerelease. |
| `image/` | The dracut module that starts swtpm in the initrd, plus the units that persist its state. |
| `operator/`, `scripts/operator.sh` | The shirudo operator CLI in a container (amd64, works on macOS). |
| `../packer-template/hcloud-shirudo-snapshots.pkr.hcl` | Builds the Hetzner snapshot. |

## Build and deploy

1. Create the operator keys. This step is already done in this repository: the
   private keys are in `~/.shirudo-operator` on the operator machine. Back them
   up, because nothing can sign for these certificates without them.

   ```sh
   shirudo/scripts/operator.sh init-keys
   ```

   Commit `shirudo/certs/*.der`. The assets workflow re-runs on that push.

2. Wait for both workflows to publish their releases. Note the tags:

   ```sh
   gh release list -R victorlane/hetzner-shirudo-kubernetes
   ```

3. Build the snapshot. It needs a working Hetzner token and creates one temporary server.

   ```sh
   cd packer-template
   export HCLOUD_TOKEN=...
   packer init hcloud-shirudo-snapshots.pkr.hcl
   packer build \
     -var kernel_release_tag=shirudo-kernel-<...> \
     -var assets_release_tag=shirudo-assets-<...> \
     hcloud-shirudo-snapshots.pkr.hcl
   ```

4. Use the snapshot in `kube.tf`. It must be an x86 server type, not `cax*`:

   ```hcl
   agent_nodepools = [
     {
       name        = "shirudo"
       server_type = "cx23"
       location    = "nbg1"
       os          = "shirudo"
       count       = 2
     },
   ]
   ```

   The module finds the newest snapshot labeled `hetzner-shirudo-kubernetes/os=shirudo`. To
   pin a specific one, set `shirudo_x86_snapshot_id`. Control-plane pools can
   use `os = "shirudo"` too. SELinux is switched off on shirudo nodes, because
   the kernel's only LSM is `bpf`.

5. Check a node:

   ```sh
   ssh root@<node> shirudo status
   ssh root@<node> systemctl status shirudo shirudo-swtpm-persist
   ```

## What differs from MicroOS and Leap Micro nodes

- **Updates:** there are no automatic OS updates. Unattended-upgrades is
  removed and the kernel is held. To update, rebuild the snapshot and replace
  the nodes, as described in shirudo's
  [upgrade guide](https://docs.shirudo.dev/operate/maintain/upgrade.html).
  kured has nothing to act on for these nodes.
- **Security modules:** there is no AppArmor or SELinux.
- **Networking:** cloud-init renders NetworkManager keyfiles, so hetzner-shirudo-kubernetes's
  `nmcli` scripts work unchanged.
- **Disk:** the root file system is ext4, and cloud-init grows `/`. Swap files
  go to `/var/lib/swap` on ext4.
- **Architecture:** no arm (CAX) support yet. That needs an arm64 fragment and
  matrix entry in the kernel workflow, plus an arm source in the Packer
  template.

## Bumping shirudo

1. Set `SHIRUDO_REF` to a `shirudo-dev/shirudo` main commit that has a
   published `ghcr.io/shirudo-dev/shirudo-deb:<sha>` image.
2. Push, and both workflows rebuild.
3. Build a new snapshot and replace the nodes.
