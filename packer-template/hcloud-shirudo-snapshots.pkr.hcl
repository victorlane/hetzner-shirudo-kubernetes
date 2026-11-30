/*
 * Creates a shirudo node snapshot for Hetzner Shirudo Kubernetes: Ubuntu with the shirudo
 * bpf-next kernel, the shirudo target and a software TPM (Hetzner Cloud has
 * no vTPM). x86 only.
 *
 * Inputs come from this repository's GitHub releases, built by
 * .github/workflows/shirudo-kernel.yaml and shirudo-assets.yaml:
 *   packer build -var kernel_release_tag=shirudo-kernel-... \
 *                -var assets_release_tag=shirudo-assets-... \
 *                hcloud-shirudo-snapshots.pkr.hcl
 */
packer {
  required_version = ">= 1.16.0"

  required_plugins {
    hcloud = {
      version = "= 1.7.2"
      source  = "github.com/hetznercloud/hcloud"
    }
  }
}

variable "hcloud_token" {
  type      = string
  default   = env("HCLOUD_TOKEN")
  sensitive = true
}

variable "x86_server_type" {
  type    = string
  default = "cx23"
}

variable "x86_location" {
  type    = string
  default = "nbg1"
}

variable "ubuntu_image" {
  type        = string
  default     = "ubuntu-26.04"
  description = "Hetzner system image to start from. Needs systemd 256 or newer and dracut."
}

variable "github_repository" {
  type        = string
  default     = "victorlane/hetzner-shirudo-kubernetes"
  description = "Repository whose releases hold the kernel and shirudo assets."

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "The repository must be owner/name."
  }
}

variable "kernel_release_tag" {
  type        = string
  description = "Release from the shirudo-kernel workflow, e.g. shirudo-kernel-7.4-shirudo-hetzner-x86-64-<run>."

  validation {
    condition     = can(regex("^shirudo-kernel-[A-Za-z0-9._-]+$", var.kernel_release_tag))
    error_message = "The kernel release tag must start with shirudo-kernel-."
  }
}

variable "assets_release_tag" {
  type        = string
  description = "Release from the shirudo-assets workflow, e.g. shirudo-assets-<ref>-<run>."

  validation {
    condition     = can(regex("^shirudo-assets-[A-Za-z0-9._-]+$", var.assets_release_tag))
    error_message = "The assets release tag must start with shirudo-assets-."
  }
}

variable "runc_release_tag" {
  type        = string
  description = "Release from the shirudo-runc workflow, e.g. shirudo-runc-v1.4.2-<run>."

  validation {
    condition     = can(regex("^shirudo-runc-[A-Za-z0-9._-]+$", var.runc_release_tag))
    error_message = "The runc release tag must start with shirudo-runc-."
  }
}

variable "ssh_bastion_host" {
  type        = string
  default     = ""
  description = "Optional jump host for Packer's SSH, for networks that block outbound SSH to Hetzner."
}

variable "ssh_bastion_username" {
  type    = string
  default = "root"
}

variable "ssh_bastion_private_key_file" {
  type    = string
  default = ""
}

variable "packages_to_install" {
  type    = list(string)
  default = []
}

variable "timezone" {
  type    = string
  default = "UTC"

  validation {
    condition     = can(regex("^[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*$", var.timezone))
    error_message = "The timezone must be a zoneinfo name such as UTC or Europe/Amsterdam."
  }
}

locals {
  snapshot_build_timestamp = formatdate("YYYYMMDD-hhmmss", timestamp())
  snapshot_build_id        = substr(replace(uuidv4(), "-", ""), 0, 12)
  release_base_url         = "https://github.com/${var.github_repository}/releases/download"
}

source "hcloud" "shirudo-x86-snapshot" {
  image       = var.ubuntu_image
  location    = var.x86_location
  server_type = var.x86_server_type
  snapshot_labels = {
    shirudo-snapshot                      = "yes"
    creator                               = "hetzner-shirudo-kubernetes"
    "hetzner-shirudo-kubernetes/os"       = "shirudo"
    "hetzner-shirudo-kubernetes/arch"     = "x86"
    "hetzner-shirudo-kubernetes/built-at" = local.snapshot_build_timestamp
    "hetzner-shirudo-kubernetes/build-id" = local.snapshot_build_id
  }
  snapshot_name = "Ubuntu shirudo x86 ${local.snapshot_build_timestamp}-${local.snapshot_build_id} by Hetzner Shirudo Kubernetes"
  ssh_username  = "root"
  # Ubuntu 26.04 sshd: use an Ed25519 key, and allow for a slow first boot.
  temporary_key_pair_type      = "ed25519"
  ssh_timeout                  = "15m"
  ssh_bastion_host             = var.ssh_bastion_host
  ssh_bastion_username         = var.ssh_bastion_username
  ssh_bastion_private_key_file = var.ssh_bastion_private_key_file
  ssh_bastion_agent_auth       = var.ssh_bastion_private_key_file == ""
  token                        = var.hcloud_token
}

build {
  sources = ["source.hcloud.shirudo-x86-snapshot"]

  provisioner "shell" {
    environment_vars = [
      "RELEASE_BASE_URL=${local.release_base_url}",
      "KERNEL_RELEASE_TAG=${var.kernel_release_tag}",
    ]
    script  = "${path.root}/scripts/shirudo/install-kernel.sh"
    timeout = "30m"
  }

  provisioner "shell" {
    inline            = ["reboot"]
    expect_disconnect = true
    skip_clean        = true
  }

  provisioner "file" {
    pause_before = "60s"
    # No trailing slash: uploads the directory itself as /tmp/image.
    source      = "${path.root}/../shirudo/image"
    destination = "/tmp"
  }

  provisioner "shell" {
    environment_vars = [
      "RELEASE_BASE_URL=${local.release_base_url}",
      "ASSETS_RELEASE_TAG=${var.assets_release_tag}",
      "RUNC_RELEASE_TAG=${var.runc_release_tag}",
      "IMAGE_DIR=/tmp/image",
      "EXTRA_PACKAGES=${join(" ", var.packages_to_install)}",
      "TIMEZONE=${var.timezone}",
    ]
    script  = "${path.root}/scripts/shirudo/configure-node.sh"
    timeout = "30m"
  }

  provisioner "shell" {
    script = "${path.root}/scripts/shirudo/cleanup.sh"
  }
}
