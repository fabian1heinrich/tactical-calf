# Tactical Calf

Tactical Calf is a proof of concept for installing air-gapped AMD64 Talos
clusters over PXE. The bootstrap services run in K3s on Colima, and Zarf
packages the images and artifacts needed offline.

The provisioning network is `172.29.231.0/24`. The Mac uses `172.29.231.1`,
Colima uses `172.29.231.2`, DHCP leases `172.29.231.200-239`, and Talos nodes
use static addresses from `172.29.231.20`. See
[manifests/README.md](manifests/README.md) for the fixed ports, addresses, and
schematic IDs.

## Clusters

Each cluster, such as `herd-zero`, has a directory in `talos/clusters/`:
`topf.yaml` lists its nodes, `secrets.sops.yaml` holds its Talos identity, and
`mise.toml` pins its `talosctl` and sets `TALOSCONFIG`, `TALOS_KUBECONFIG`, and
`TALOS_NODE`. Run its commands from there after `mise trust`. Its `patchesDir`
selects `talos/patches/talos-<minor>/`, whose `all/`, role, and `node/<host>/`
patches use that minor's schema; `node/<host>/hardware.sops.yaml` sets the
install disk and the NIC, whose MAC is encrypted (`sops edit` it).

A new `talosVersion` first needs a release package (fixing `kubernetesVersion`),
a patch tree, and an Image Factory in `zarf.yaml` that supports it.

## Prepare and package

Set the operator age key path in the ignored `mise.local.toml`. Only for a new
cluster, run `topf secrets --confirm=false > /dev/null` in its directory.

```toml
[env]
SOPS_AGE_KEY_FILE = "/absolute/path/to/operator.agekey"
```

Configure the PXE interface and `COLIMA_HOME` as in
[architecture](docs/architecture.md). `KUBECONFIG` points to Colima; use
`KUBECONFIG="$TALOS_KUBECONFIG"` for Talos.

```bash
# Create the Colima profile and start the bootstrap cluster.
mkdir -p "$COLIMA_HOME/tactical-calf-bootstrap"
cp config/colima/tactical-calf-bootstrap.yaml "$COLIMA_HOME/tactical-calf-bootstrap/colima.yaml"
colima start tactical-calf-bootstrap
# Initialize Zarf in K3s with the credential used by Talos, then build the packages.
zarf init --architecture amd64 --components=-git-server \
    --registry-pull-username zarf-pull \
    --registry-pull-password tactical-calf
for p in . packages/talos-v*; do zarf package create "$p" --architecture amd64 --confirm --skip-sbom; done
```

## Deploy

```bash
cd talos/clusters/herd-zero
# Render and check the Talos machine and client configuration.
topf render --output clusterconfig
topf talosconfig > clusterconfig/talosconfig
talosctl validate --config clusterconfig/herd-zero-control-plane-1.yaml --mode metal --strict
# Deploy the services for one node, which PXE boots its cluster's Talos version,
# then that version's release package once.
TALOS_NODE_MAC="$(sops decrypt --extract '["machine"]["network"]["interfaces"][0]["deviceSelector"]["hardwareAddr"]' \
    ../../patches/talos-1.13/node/herd-zero-control-plane-1/hardware.sops.yaml)"
zarf package deploy ../../../zarf-package-tactical-calf-amd64-0.1.0.tar.zst \
    --set-variables TALOS_NODE_MAC="$TALOS_NODE_MAC" \
    --set-variables TALOS_NODE_MAC_ID="${TALOS_NODE_MAC//:/-}" \
    --set-variables TALOS_NODE_IP="$TALOS_NODE" \
    --set-variables TALOS_VERSION="$(sed -n 's/^talosVersion: //p' topf.yaml)" \
    --set-variables TALOS_MACHINE_CONFIG=clusterconfig/herd-zero-control-plane-1.yaml \
    --confirm
zarf package deploy ../../../zarf-package-tactical-calf-talos-v1-13-4-amd64-0.1.0.tar.zst --confirm
```

## Install and bootstrap

PXE boot the target; Remote Config serves the machine configuration only to the
known MAC address. When Talos is reachable, optionally watch it with
`talosctl dashboard --nodes "$TALOS_NODE"`, then bootstrap the cluster once.

```bash
talosctl bootstrap --nodes "$TALOS_NODE"
talosctl kubeconfig "$TALOS_KUBECONFIG" --nodes "$TALOS_NODE" --merge=false --force
KUBECONFIG="$TALOS_KUBECONFIG" kubectl get nodes -o wide
```

## Recovery and maintenance

A clean reinstall deletes the Talos and Kubernetes state; after the reset, use
the firmware's one-time boot menu to PXE boot and let Remote Config reinstall
the node, then bootstrap and fetch the kubeconfig as above.

```bash
talosctl reset --nodes "$TALOS_NODE" --system-labels-to-wipe STATE,EPHEMERAL --graceful=false --reboot
```

Delete the Colima bootstrap VM and all of its data without prompting:

```bash
colima delete tactical-calf-bootstrap -df
```
