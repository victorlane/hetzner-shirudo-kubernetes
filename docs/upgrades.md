# Upgrades

Module, Kubernetes, and OS upgrades.

[Documentation index](index.md)

## Before you apply: no-destroy plan gate

Save the plan and check that it replaces no protected infrastructure:

```bash
terraform plan -out=upgrade.tfplan
terraform show -json upgrade.tfplan \
  | jq -r '
      .resource_changes[]?
      | select(.type as $type | [
          "hcloud_server",
          "hcloud_network",
          "hcloud_network_subnet",
          "hcloud_load_balancer",
          "hcloud_volume",
          "hcloud_primary_ip",
          "hcloud_placement_group",
          "hcloud_firewall"
        ] | index($type))
      | select(.change.actions | index("delete"))
      | "\(.address): \(.type) \(.change.actions | join(","))"
    '
```

No output means the gate passed. Any output is a stop condition: do not apply
until you understand why the plan destroys or replaces that resource. Still
review every other action in the full plan.

## Kubernetes and OS upgrades

### OS Upgrades (Leap Micro / MicroOS)

Handled by [Kured](https://github.com/kubereboot/kured)—safe, HA-aware reboots. Configure timeframes via [Kured options](https://kured.dev/docs/configuration/).
Set `enable_kured = false` only when reboot orchestration is managed externally;
`automatically_upgrade_os` controls the host update timer, not Kured deployment.

### K3s Upgrades

Managed by [system-upgrade-controller](https://github.com/rancher/system-upgrade-controller). Customize the [upgrade plan template](../templates/plans.yaml.tpl).
Set `enable_system_upgrade_controller = false` only when the controller and plans
are managed externally; `automatically_upgrade_kubernetes` controls upgrade
activity, not system-upgrade-controller deployment.

### Disable Automatic Upgrades

```tf
# Disable OS upgrades (required for <3 control planes)
automatically_upgrade_os = false

# Disable k3s upgrades
automatically_upgrade_kubernetes = false
```

<details>
<summary><strong>Manual upgrade commands</strong></summary>

**Selective k3s upgrade:**
```sh
kubectl label --overwrite node <node-name> k3s_upgrade=true
kubectl label node <node-name> k3s_upgrade-  # disable
```

**Or delete upgrade plans:**
```sh
kubectl delete plan k3s-agent -n system-upgrade
kubectl delete plan k3s-server -n system-upgrade
```

**Manual OS upgrade:**
```sh
kubectl drain <node-name>
ssh root@<node-ip>
systemctl start transactional-update.service
reboot
```
</details>

### Component Upgrades

Use the `kustomization_backup.yaml` file created during installation:

1. Copy to `kustomization.yaml`
2. Update source URLs to latest versions
3. Apply: `kubectl apply -k ./`

---

## Module version upgrades

Pin the module to a release with `?ref=<tag>` on its `source`, update the tag,
then run `terraform init -upgrade`, the plan gate above, and `terraform apply`.

## shirudo nodes

shirudo nodes hold their kernel and get no automatic OS upgrades. Rebuild the
snapshot with `packer-template/hcloud-shirudo-snapshots.pkr.hcl` and replace
the nodes. See [shirudo/README.md](../shirudo/README.md).
