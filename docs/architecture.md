# Architecture

Tactical Calf provisions air-gapped AMD64 Talos clusters from K3s on macOS.
Commands are in the [README](../README.md); fixed addresses and ports are in
[manifests/README.md](../manifests/README.md).

## AMD64 bootstrap on macOS

Colima uses QEMU to emulate an `x86_64` VM, including on Apple Silicon. The
target, Zarf package, Talos artifacts, and bootstrap workloads are all AMD64.
Using one architecture keeps the air-gap inventory small and lets Image Factory
run the packaged AMD64 tooling.

The profile selects the dedicated USB PXE adapter by its macOS interface name,
currently `en5`; Colima cannot select it by MAC address. Verify the name with
`networksetup -listallhardwareports` and configure the Mac as
`172.29.231.1/24`, without a router or DNS server. `preferredRoute: false`
keeps this link from becoming the VM's default route. `mise.toml` gives
`COLIMA_HOME` a path short enough for the macOS socket limit.

## Provisioning network

The VM bridges `col0` to the adapter as `172.29.231.2/24`. Provisioning Pods
use the host network, making DHCP, TFTP, DNS, NTP, Booter, Image Factory,
Remote Config, and the Zarf registry directly reachable by the physical node.
The subnet must not overlap a local or VPN route.

The deployed node keeps its MAC reservation at its static address; changing
address between PXE and installation could interrupt an installer pull.
Unknown machines receive temporary leases from `172.29.231.200-239` but no
machine configuration. The Kubernetes API remains separately reachable at
`127.0.0.1:6443`, independent of the PXE cable.

## Offline images and registry names

Zarf's internal registry is the only registry. Two kinds of package fill it.
The base package in the repository root carries the bootstrap services and is
deployed for each node. A release package in `packages/talos-<version>/`
carries one Talos version's Image Factory source artifacts and Kubernetes
startup images, and builds its installer; release packages for several versions
can be deployed side by side, after the base.

Base images are pinned by digest. Release images are referenced by release tag
instead, because Image Factory and Talos request them by tag and Zarf drops the
tag when it pushes a digest-pinned image. Zarf pushes a tagged image under its
tag and an additional `-zarf-<crc>` tag, which Image Factory ignores:

```text
ghcr.io/siderolabs/imager:v1.13.4
  -> <Zarf registry>/siderolabs/imager:v1.13.4

registry.k8s.io/coredns/coredns:v1.14.2
  -> <Zarf registry>/coredns/coredns:v1.14.2
```

The release tags are resolved once, when the package is built; the deployed
content cannot change afterwards. Talos mirrors `ghcr.io` and `registry.k8s.io`
to `172.29.231.2:31999` with fallback disabled; their internal paths match
Zarf's rewritten names. Installed nodes keep pulling from this registry, so a
cluster's Talos version needs its release package deployed for as long as the
cluster runs it.

The base package registers separate content-addressed PXE and installer
schematics with Image Factory. Only the PXE schematic carries the Remote Config
argument. Before PXE boot, each release's warm-up Job, a component shared by all
releases, builds the installer and pushes
`siderolabs/metal-installer/<schematic-id>:<version>`, the reference used by the
machine configuration.

The fixed proof-of-concept pull credential is supplied during Zarf
initialization and included in the Talos machine configuration; it is not
treated as a secret. Zarf keeps its generated push credential in cluster state
and injects registry credentials into component Secrets at deployment, so they
are not embedded in any package. K3s encrypts Secrets at rest with `secretbox`.

SOPS protects the site-specific inputs: each node's
`talos/patches/talos-<minor>/node/<host>/hardware.sops.yaml` encrypts its MAC
address, and each cluster's `talos/clusters/<cluster>/secrets.sops.yaml`
contains its Talos secrets and certificates. The operator age key remains
outside the repository.

## PXE configuration and bootstrap

Booter PXE boots the `talosVersion` of the deployed node's cluster, set at
deploy time, so the maintenance system that reads the machine configuration
matches the installed version. It adds the Remote Config URL to the PXE kernel
command line:

```text
talos.config=http://172.29.231.2:50085/metadata?h=${hostname}&m=${mac}&s=${serial}&u=${uuid}
```

Talos expands the URL placeholders from hardware metadata. `topf` renders the
complete configuration locally from the node list and the patch tree of the
cluster's Talos minor, decrypting SOPS files itself. Each minor has its own
complete tree because its schema can move settings to new documents: Talos 1.14
generates them and rejects deprecated v1alpha1 fields beside them, while 1.13
does not know them. Upgrading a cluster moves its node patches to the new tree;
a tree no cluster uses is deleted.

Deployment passes the configuration as a sensitive file variable into a Secret
keyed by MAC address. Remote Config serves the matching entry; an unknown MAC
receives HTTP 404. Plaintext machine configuration is neither committed nor
included in the package.

Talos receives the complete configuration during PXE boot, saves it in the
`STATE` partition, and reboots. There is no separate `talosctl apply-config`
step. `talosctl bootstrap` remains an explicit, one-time operation after
installation; Remote Config does not bootstrap Kubernetes.

Remote Config uses unauthenticated HTTP because the node initially has no
credentials. The disconnected provisioning network is therefore the trust
boundary: the served configuration contains the registry pull credential.
