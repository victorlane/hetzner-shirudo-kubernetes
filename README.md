# Hetzner Shirudo Kubernetes

A Terraform/OpenTofu module for k3s or RKE2 clusters on [Hetzner Cloud](https://hetzner.com),
with optional [shirudo](https://shirudo.dev) nodes: Ubuntu on a bpf-next kernel where only
BPF signed with your key can load.

[![Terraform](https://img.shields.io/badge/Terraform-%3E%3D1.10.1-844FBA?style=flat-square&logo=terraform)](https://terraform.io)&nbsp;&nbsp;
[![OpenTofu](https://img.shields.io/badge/OpenTofu-Compatible-FFDA18?style=flat-square&logo=opentofu)](https://opentofu.org)&nbsp;&nbsp;
[![License](https://img.shields.io/github/license/victorlane/hetzner-shirudo-kubernetes?style=flat-square&color=blue)](LICENSE)

---

## Features

- **k3s or RKE2**, with one or three control planes, agent pools across locations, and Cluster Autoscaler pools.
- **Node OS per pool:** openSUSE Leap Micro (default), MicroOS, or `os = "shirudo"`.
- **shirudo nodes:** signed-BPF enforcement from the initrd, upatches measured into a TPM. Pre-release; see [shirudo/README.md](shirudo/README.md) for how it works and its limits.
- **Networking:** Flannel, Calico, or Cilium; private networks, NAT router, dual-stack, Tailscale transport, Gateway API.
- **Plan-time checks:** invalid combinations fail before anything is created.

## Quick Start

1. Install [OpenTofu](https://opentofu.org/docs/intro/install/) or [Terraform](https://developer.hashicorp.com/terraform/install), [Packer](https://developer.hashicorp.com/packer/install), [kubectl](https://kubernetes.io/docs/tasks/tools/), and [hcloud](https://github.com/hetznercloud/cli):

   ```sh
   brew install opentofu packer kubectl hcloud
   ```

2. Create a [Hetzner Cloud project](https://console.hetzner.cloud/) with a Read & Write API token, and an SSH key without a passphrase (`ssh-keygen -t ed25519`).

3. Run `createhsk`. It creates your project folder, `kube.tf`, and the Leap Micro images.

   Bash/Zsh:

   ```sh
   (tmp_script=$(mktemp) && trap 'rm -f "$tmp_script"' EXIT && curl -fsSL -o "$tmp_script" https://raw.githubusercontent.com/victorlane/hetzner-shirudo-kubernetes/main/scripts/create.sh && chmod +x "$tmp_script" && env -u HSK_SOURCE_DIRECTORY "$tmp_script")
   ```

   Fish:

   ```fish
   set tmp_script (mktemp); curl -fsSL -o "$tmp_script" https://raw.githubusercontent.com/victorlane/hetzner-shirudo-kubernetes/main/scripts/create.sh; and chmod +x "$tmp_script"; and env -u HSK_SOURCE_DIRECTORY bash "$tmp_script"; set run_status $status; rm -f "$tmp_script"; test $run_status -eq 0
   ```

4. Edit `kube.tf` and deploy:

   ```sh
   cd <your-project-folder>
   tofu init --upgrade
   tofu plan
   tofu apply
   ```

   Use `terraform` instead of `tofu` if that is what you installed. Every option is in the [generated configuration reference](docs/terraform.md).

## shirudo Nodes

Build the snapshot once, then set `os = "shirudo"` on a node pool and use Calico:

```hcl
cni_plugin = "calico"

agent_nodepools = [
  { name = "secure", server_type = "cx23", location = "fsn1", labels = [], taints = [], count = 2, os = "shirudo" },
]
```

[shirudo/README.md](shirudo/README.md) covers the signing keys, the snapshot build, and the trade-offs: x86 only, no Cilium, a software TPM, and containers without cgroup device isolation.

To run shirudo on standalone servers instead, see [hetzner-shirudo-packer](https://github.com/victorlane/hetzner-shirudo-packer).

## Documentation

| Task | Read |
| --- | --- |
| Configure a cluster | [`kube.tf.example`](kube.tf.example), [inputs and outputs](docs/terraform.md) |
| Pick a topology | [Topology recommendations](docs/topology-recommendations.md), [support matrix](docs/support-matrix.md) |
| Operate a cluster | [Operations](docs/operations.md), [SSH](docs/ssh.md), [backup and restore](docs/backup_restore.md) |
| Upgrade | [Upgrades](docs/upgrades.md) |
| Debug | [Troubleshooting](docs/troubleshooting.md) |
| Examples | [Recipes](docs/recipes.md), [`examples/`](examples/) |

[`docs/index.md`](docs/index.md) lists everything.

## Remove a Cluster

Run the destroy wrapper first. It handles known dependency races and reports leftover Hetzner resources without deleting them:

```sh
(tmp_script=$(mktemp) && trap 'rm -f "$tmp_script"' EXIT && curl -fsSL -o "$tmp_script" https://raw.githubusercontent.com/victorlane/hetzner-shirudo-kubernetes/main/scripts/destroy.sh && chmod +x "$tmp_script" && "$tmp_script")
```

Forceful cleanup fallback:

```sh
(tmp_script=$(mktemp) && trap 'rm -f "$tmp_script"' EXIT && curl -fsSL -o "$tmp_script" https://raw.githubusercontent.com/victorlane/hetzner-shirudo-kubernetes/main/scripts/cleanup.sh && chmod +x "$tmp_script" && "$tmp_script")
```

> [!WARNING]
> `cleanup.sh` treats the whole Hetzner project as belonging to the cluster. Review its dry run before you confirm with the cluster name.

<details>
<summary><strong>Fish shell version</strong></summary>

```fish
set tmp_script (mktemp); curl -fsSL -o "$tmp_script" https://raw.githubusercontent.com/victorlane/hetzner-shirudo-kubernetes/main/scripts/cleanup.sh; and chmod +x "$tmp_script"; and bash "$tmp_script"; set run_status $status; rm -f "$tmp_script"; test $run_status -eq 0
```

</details>

<details>
<summary><strong>Save as <code>cleanuphsk</code> (Bash/Zsh)</strong></summary>

```sh
cleanuphsk() { (tmp_script=$(mktemp) && trap 'rm -f "$tmp_script"' EXIT && curl -fsSL -o "$tmp_script" https://raw.githubusercontent.com/victorlane/hetzner-shirudo-kubernetes/main/scripts/cleanup.sh && chmod +x "$tmp_script" && "$tmp_script" "$@"); }
```

</details>

## Contributing

Issues and pull requests are welcome; questions go to [Discussions](https://github.com/victorlane/hetzner-shirudo-kubernetes/discussions). See [`CONTRIBUTING.md`](CONTRIBUTING.md).

## Credits

Forked from [kube-hetzner](https://github.com/kube-hetzner/terraform-hcloud-kube-hetzner) v3.2.1. Built on [shirudo](https://shirudo.dev), [k3s](https://k3s.io), [RKE2](https://docs.rke2.io), and [openSUSE](https://www.opensuse.org). Not affiliated with Hetzner.

## License

[MIT](LICENSE)
