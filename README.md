# Tactical Calf

Tactical Calf is a proof of concept for installing an air-gapped AMD64 Talos
node over PXE. The bootstrap services run in K3s on Colima, and Zarf packages
the images and artifacts needed offline.

The provisioning network is `172.29.231.0/24`. The Mac uses `172.29.231.1`,
Colima uses `172.29.231.2`, DHCP leases `172.29.231.200-239`, and the Talos node
uses `172.29.231.20`. Talos installs to `/dev/nvme0n1` and matches the NIC by
MAC address. See [manifests/README.md](manifests/README.md) for the fixed ports,
addresses, and schematic IDs.

## Prepare and package

Load the operator age key and keep the recovery key offline. Configure the PXE
interface and `COLIMA_HOME` as described in [architecture](docs/architecture.md).
`KUBECONFIG` points to the bootstrap cluster. Use
`KUBECONFIG="$TALOS_KUBECONFIG"` for commands against the Talos cluster.
Run `zarf init` and `zarf package create` while connected; deployment is offline.

```bash
# Create the Colima profile and start the bootstrap cluster.
mkdir -p "$COLIMA_HOME/tactical-calf-bootstrap"
cp config/colima/tactical-calf-bootstrap.yaml "$COLIMA_HOME/tactical-calf-bootstrap/colima.yaml"
colima start tactical-calf-bootstrap
# Initialize Zarf in K3s and build the AMD64 package.
zarf init --architecture amd64 --components=-git-server
zarf package create . --architecture amd64 --confirm --skip-sbom
```

## Deploy

```bash
# Generate the Talos machine configuration.
talhelper genconfig --config-file talos/talconfig.yaml --offline-mode --env-file "$TACTICAL_CALF_ENV_FILE" --secret-file talos/talsecret.sops.yaml --out-dir clusterconfig
# Check the generated configuration.
talosctl validate --config clusterconfig/tactical-calf-tactical-calf-control-plane-1.yaml --mode metal --strict
# Load the registry credentials from the encrypted environment file.
sops exec-env "$TACTICAL_CALF_ENV_FILE" 'zarf tools update-creds registry \
    --registry-push-username zarf-push \
    --registry-push-password "$ZARF_INIT_REGISTRY_PUSH_PASSWORD" \
    --registry-pull-username zarf-pull \
    --registry-pull-password "$ZARF_INIT_REGISTRY_PULL_PASSWORD" \
    --confirm'
# Deploy the services with the encrypted hardware identity and machine configuration.
sops exec-env "$TACTICAL_CALF_ENV_FILE" 'zarf package deploy zarf-package-tactical-calf-amd64-0.1.0.tar.zst \
    --set-variables TALOS_NODE_MAC="$TALOS_NODE_MAC" \
    --set-variables TALOS_NODE_MAC_ID="$TALOS_NODE_MAC_ID" \
    --set-variables TALOS_MACHINE_CONFIG=clusterconfig/tactical-calf-tactical-calf-control-plane-1.yaml \
    --confirm'
# Wait for the bootstrap Jobs.
kubectl -n talos-bootstrap wait --for=condition=complete job --all --timeout=30m
```

## Install and bootstrap

PXE boot the target. Remote Config serves the machine configuration only to the
known MAC address. When Talos is reachable, open the dashboard if needed, then
exit it with Ctrl-C and bootstrap the cluster once.

```bash
# Inspect the configured node before Kubernetes is bootstrapped.
talosctl dashboard --nodes "$TALOS_NODE"
# Bootstrap Kubernetes, save its kubeconfig, and check the node.
talosctl bootstrap --nodes "$TALOS_NODE"
talosctl kubeconfig "$TALOS_KUBECONFIG" --nodes "$TALOS_NODE" --merge=false --force
KUBECONFIG="$TALOS_KUBECONFIG" kubectl get nodes -o wide
```

## Recovery and maintenance

A clean reinstall deletes the Talos and Kubernetes state; after the reset, use
the firmware's one-time boot menu to PXE boot and let Remote Config reinstall
the node.

```bash
# Delete the machine configuration, etcd, and runtime data, then reboot.
talosctl reset --nodes "$TALOS_NODE" --system-labels-to-wipe STATE,EPHEMERAL --graceful=false --reboot
# Bootstrap once the reinstalled Talos API is reachable.
talosctl bootstrap --nodes "$TALOS_NODE"
# Replace the local kubeconfig.
talosctl kubeconfig "$TALOS_KUBECONFIG" --nodes "$TALOS_NODE" --merge=false --force
```

Delete the Colima bootstrap VM and all of its data without prompting:

```bash
colima delete tactical-calf-bootstrap -df
```
