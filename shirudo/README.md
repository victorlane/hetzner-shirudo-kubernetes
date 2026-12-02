# shirudo nodes

`os = "shirudo"` node pools run Ubuntu 26.04 on a [shirudo](https://shirudo.dev)
bpf-next kernel: only BPF signed with your key can load, shirudo's runtime is
guarded from root, and every upatch change is measured into a TPM.

shirudo is pre-release. Treat this as a lab setup, not production.

## Status

Verified on Hetzner Cloud with this module (k3s, Calico, one shirudo control
plane and one shirudo agent, `cx23` in `fsn1`):

- The module provisions both nodes with no manual steps.
- shirudo enforces from the initrd on every boot: `shirudo status` is `ok`,
  with the LSM attached, the keyrings sealed and the TPM register bound.
- Calico, CoreDNS, the Hetzner cloud controller and CSI driver, metrics-server
  and system-upgrade-controller run. system-upgrade-controller upgraded k3s on
  both nodes.
- Pods reach each other across nodes, and Services and DNS work. The first
  connection to a new pod on another node sometimes times out; the retry
  succeeds.

Also verified with RKE2 v1.32.5+rke2r1 (Calico, one shirudo control plane and
two shirudo agents, `cpx32` in `fsn1`):

- RKE2 picks up the patched runc as `crun` and makes it the default runtime.
- RKE2's CIS profile runs (`control_planes_custom_config` and
  `agent_nodes_custom_config` set `profile = "cis"`; `preinstall_exec` creates
  the `etcd` user and the CIS sysctls), with Pod Security `restricted` enforced
  by default and system namespaces exempted.
- A `restricted` pod runs with no capabilities, `NoNewPrivs`, the
  RuntimeDefault seccomp profile and a read-only root; a privileged pod is
  rejected. Pods reach each other across nodes, and Services and DNS work.
- Rancher 2.14.3 runs behind Traefik and cert-manager, including Fleet, CAPI,
  Turtles and the Rancher webhook.

Autoscaler pools and Longhorn are not tested yet.

## Requirements and trade-offs

- **CNI:** `cni_plugin = "calico"`, the iptables dataplane. shirudo refuses every
  BPF program it did not see signed, and Cilium's datapath is BPF it builds on
  each node. A plan-time check rejects Cilium with shirudo nodes.
- **Container runtime:** stock runc cannot start any container here. On cgroup
  v2 it loads a BPF program per container to enforce device rules, and shirudo
  refuses it. The image ships runc with a small patch
  ([`runc/`](runc/)) that runs containers without that device filter when the
  load is refused. Containers keep their capability limits and minimal `/dev`,
  but there is no cgroup device isolation. k3s only registers an extra
  runc-compatible runtime when it finds a binary named `crun`, so the patched
  runc is installed as `/usr/local/sbin/crun` and set as the default runtime.
- **systemd's BPF features** (`DeviceAllow=`, `IPAddressDeny=`,
  `RestrictFileSystems=`) are not applied on these nodes; shirudo counts each
  refused probe.
- **Software TPM:** Hetzner Cloud has no vTPM. Each node runs
  [swtpm](https://github.com/stefanberger/swtpm) behind the kernel's vTPM proxy,
  started in the initrd, with its state in `/run/shirudo-swtpm` and
  `/var/lib/shirudo-swtpm`. Enforcement holds; attestation does not. Anyone with
  root or the disk can replace the TPM state and forge `shirudo attest`
  evidence. There is no measured UKI yet either, so PCR 11 holds no boot-phase
  measurement.
- **x86 only.** Hetzner CAX (arm) servers are rejected at plan time.

## Tools that bring their own BPF

Tested on the RKE2 cluster above:

| Tool | Result |
| --- | --- |
| Tetragon | Fails: opening its pinned map is refused (`permission denied`). |
| Falco, `modern_ebpf` | Fails: creating its ring buffer map is refused (`errno 13`). |
| Falco, `kmod` | Fails: its driver does not build against this kernel. |
| Unsigned kernel module | Refused (`Operation not permitted`), even from a privileged root pod. |
| gVisor (`runsc`) | Runs only with `ignore-cgroups = "true"`: it also loads a refused device filter per sandbox. The sandbox then lands in the RKE2 agent's cgroup, so pod CPU and memory limits are not enforced. |

shirudo refuses BPF map operations from any process but itself, not only
unsigned program loads, so signing a tool's prebuilt objects is not enough.
What such a tool does has to ship as signed upatches, with data read out
through `shirudo upatch map` and its export. The kernel is built with clang;
out-of-tree modules need `LLVM=1`.

## Pieces

| Path | What it does |
| --- | --- |
| `SHIRUDO_REF` | The pinned shirudo commit. The kernel and assets workflows build from it. |
| `kernel/hetzner-k8s.x86-64.conf` | Kernel config on top of shirudo's CI kernel: Hetzner virtio and PCI hotplug, cgroup v2, the netfilter, IPVS, VXLAN and WireGuard support Kubernetes and Calico need, the vTPM proxy, zram and online root resize. |
| `runc/` | The runc version and patch for containers without the refused device filter. |
| `certs/bpf.der`, `certs/config.der` | Your public operator certificates. |
| `image/` | The dracut module that starts swtpm in the initrd, the units that persist its state, and the k3s/RKE2 runtime drop-in. |
| `operator/`, `scripts/operator.sh` | The shirudo operator CLI in a container (amd64, works on macOS). |
| `../.github/workflows/shirudo-{kernel,runc,assets}.yaml` | Build the kernel, runc and the signed images, and publish each as a prerelease. |
| `../packer-template/hcloud-shirudo-snapshots.pkr.hcl` | Builds the Hetzner snapshot from those releases. |

## Build and deploy

1. Create your operator keys. The private keys stay in `~/.shirudo-operator`;
   back them up, because nothing else can sign for these certificates.

   ```sh
   shirudo/scripts/operator.sh init-keys
   git add shirudo/certs && git commit -m "Add shirudo certificates" && git push
   ```

2. Wait for the kernel, runc and assets workflows, then note their tags:

   ```sh
   gh release list -R <you>/hetzner-shirudo-kubernetes
   ```

3. Build the snapshot. It creates one temporary server.

   ```sh
   cd packer-template
   export HCLOUD_TOKEN=...
   packer init hcloud-shirudo-snapshots.pkr.hcl
   packer build -var x86_location=fsn1 \
     -var kernel_release_tag=shirudo-kernel-<...> \
     -var runc_release_tag=shirudo-runc-<...> \
     -var assets_release_tag=shirudo-assets-<...> \
     hcloud-shirudo-snapshots.pkr.hcl
   ```

   If your network blocks outbound SSH to Hetzner, add
   `-var ssh_bastion_host=<host> -var ssh_bastion_private_key_file=<key>`.

4. Use it in `kube.tf`:

   ```hcl
   cni_plugin = "calico"

   agent_nodepools = [
     {
       name        = "shirudo"
       server_type = "cx23"
       location    = "fsn1"
       labels      = []
       taints      = []
       count       = 2
       os          = "shirudo"
     },
   ]
   ```

   The module picks the newest snapshot labeled
   `hetzner-shirudo-kubernetes/os=shirudo`; set `shirudo_x86_snapshot_id` to pin
   one. Control-plane pools can use `os = "shirudo"` too.

5. Check a node:

   ```sh
   ssh root@<node> shirudo status
   ```

## Differences from Leap Micro and MicroOS nodes

- **Updates:** no automatic OS updates. The kernel is held and
  unattended-upgrades is removed. Rebuild the snapshot and replace the nodes;
  see shirudo's [upgrade guide](https://docs.shirudo.dev/operate/maintain/upgrade.html).
- **Security modules:** the kernel's only LSM is `bpf`; there is no SELinux or
  AppArmor, and the module turns SELinux off for these nodes.
- **Networking:** cloud-init renders NetworkManager keyfiles, so the module's
  `nmcli` scripts work unchanged.
- **Shell:** `/bin/sh` is bash, as the module's provisioning scripts expect.
- **Disk:** ext4 root; cloud-init grows `/`.

## Bumping shirudo

1. Set `SHIRUDO_REF` to a `shirudo-dev/shirudo` main commit that has a
   published `ghcr.io/shirudo-dev/shirudo-deb:<sha>` image.
2. Push; the kernel and assets workflows rebuild.
3. Build a new snapshot and replace the nodes.
