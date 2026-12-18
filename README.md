# Tactical Calf

Tactical Calf is a proof of concept for installing air-gapped AMD64 Talos
clusters over PXE. The bootstrap services run in K3s on Colima, and Zarf
packages the images and artifacts needed offline.

The provisioning network is `172.29.231.0/24`: the Mac uses `172.29.231.1`,
Colima `172.29.231.2`, DHCP leases `172.29.231.200-239`, and Talos nodes static
addresses from `172.29.231.20`; the [bootstrap package](packages/bootstrap/)
lists the fixed ports, addresses, and schematic IDs.

## Clusters

Each cluster, such as `herd-zero`, has a directory in `clusters/`:
`topf.yaml` declares its versions and nodes, each node's MAC encrypted in
`data.mac` (`sops edit` it), `secrets.sops.yaml` holds its Talos identity, and
`mise.toml` pins its `talosctl` and sets `TALOSCONFIG` and `KUBECONFIG`;
run `topf` and `talosctl` there after `mise trust`. `zarf.yaml` and
`machine-configs.yaml` build its cluster package. `patchesDir` names its
minor's tree in `patches/`, shared by every cluster on that minor; templates in
its `all/` fill in each node's hostname and its `data.mac` and `data.disk`.

## Prepare and package

Set `SOPS_AGE_KEY_FILE` to the operator age key's absolute path in the ignored
`mise.local.toml`, and configure the PXE interface as in
[architecture](docs/architecture.md). A new cluster first needs
`topf secrets --confirm=false > /dev/null` in its directory.

```bash
# From the repository root, create the Colima profile and start the bootstrap cluster.
mkdir -p "$COLIMA_HOME/tactical-calf-bootstrap"
cp config/colima/tactical-calf-bootstrap.yaml "$COLIMA_HOME/tactical-calf-bootstrap/colima.yaml"
colima start tactical-calf-bootstrap
# Colima writes the PXE address into the kubeconfig at every start; use the forwarded port.
kubectl config set-cluster colima-tactical-calf-bootstrap --server https://127.0.0.1:6443
# Initialize Zarf with the pull credential Talos uses (zarf-config.yaml), then build the packages.
zarf init
zarf package create packages/bootstrap --confirm
zarf package create packages/talos/v1.13.4 --confirm
zarf package create packages/talos/v1.14.8 --confirm
zarf package create packages/kubernetes/v1.36.1 --confirm
zarf package create packages/kubernetes/v1.37.1 --confirm
```

## Deploy

Render the configuration and deploy the cluster package, the bootstrap package
with the cluster's values for Booter, DHCP, and Remote Config, and the releases.

```bash
cd clusters/herd-zero
topf render --output clusterconfig
topf talosconfig > clusterconfig/talosconfig
sops decrypt topf.yaml > clusterconfig/topf.yaml
talosctl validate --config clusterconfig/herd-zero-control-plane-1.yaml --mode metal --strict
cd ../..
zarf package create clusters/herd-zero --confirm
zarf package deploy zarf-package-tactical-calf-herd-zero-amd64-talos-1.13.4-kubernetes-1.36.1.tar.zst --confirm
zarf package deploy zarf-package-tactical-calf-amd64-0.1.0.tar.zst --confirm \
    --values clusters/herd-zero/clusterconfig/topf.yaml
zarf package deploy zarf-package-tactical-calf-talos-v1-13-4-amd64-0.1.0.tar.zst --confirm
zarf package deploy zarf-package-tactical-calf-talos-v1-14-8-amd64-0.1.0.tar.zst --confirm
zarf package deploy zarf-package-tactical-calf-kubernetes-v1-36-1-amd64-0.1.0.tar.zst --confirm
zarf package deploy zarf-package-tactical-calf-kubernetes-v1-37-1-amd64-0.1.0.tar.zst --confirm
```

## Install and bootstrap

```bash
cd clusters/herd-zero # mise sets TALOSCONFIG (naming the nodes) and KUBECONFIG.
# PXE boot the nodes, watch them install, quit the dashboard, then bootstrap once.
talosctl dashboard
talosctl bootstrap
talosctl kubeconfig "$KUBECONFIG" --merge=false --force
talosctl health
cd ../..
```

## Upgrade and reconfigure

After changing `topf.yaml` or a patch, render again and run `topf apply`. A new
`talosVersion` needs `packages/talos/v*`, a patch tree for its minor, Image
Factory support in `packages/bootstrap/zarf.yaml`, and the cluster's `mise.toml`
pin; a new `kubernetesVersion` needs `packages/kubernetes/v*`; both go into the
cluster package's `version`. Deploy as above, then upgrade:

```bash
zarf package deploy zarf-package-tactical-calf-herd-zero-amd64-talos-1.13.4-kubernetes-1.36.1.tar.zst --confirm --components talos-upgrade,kubernetes-upgrade
```

## Recovery and maintenance

```bash
# Reinstall: deploy as above, wipe the node, power it on with network boot, and bootstrap.
cd clusters/herd-zero
talosctl reset --system-labels-to-wipe STATE,EPHEMERAL --graceful=false
# Delete the Colima bootstrap VM and all of its data without prompting.
colima delete tactical-calf-bootstrap -df
```
