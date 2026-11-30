# hetzner-shirudo-kubernetes

> Generated from `README.md` by `scripts/sync_docs_site.py`.

# Hetzner Shirudo Kubernetes

A Terraform/OpenTofu module for k3s or RKE2 clusters on [Hetzner Cloud](https://hetzner.com),
with optional [shirudo](https://shirudo.dev) nodes: Ubuntu on a bpf-next kernel where only
BPF signed with your key can load.


---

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

   Use `terraform` instead of `tofu` if that is what you installed. Every option is in the [generated configuration reference](https://github.com/victorlane/hetzner-shirudo-kubernetes/blob/main/docs/terraform.md).
