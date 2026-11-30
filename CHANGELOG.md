# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `os = "shirudo"` nodes: an Ubuntu snapshot on a shirudo bpf-next kernel with
  signed-BPF enforcement and a software TPM, with workflows that build the kernel
  and the signed runtime and config images. See [shirudo/README.md](shirudo/README.md).

### Changed

- Forked from kube-hetzner v3.2.1 (upstream commit 17e4746) and renamed to
  hetzner-shirudo-kubernetes, including Hetzner label keys (`hetzner-shirudo-kubernetes/os`,
  `/arch`, `/k8s-distro`, `/built-at`, `/build-id`), on-node paths and unit names.
  Snapshots and clusters created with kube-hetzner are not recognized; rebuild
  snapshots with the templates in `packer-template/`.

For history before the fork, see the
[kube-hetzner changelog](https://github.com/kube-hetzner/terraform-hcloud-kube-hetzner/blob/master/CHANGELOG.md).
