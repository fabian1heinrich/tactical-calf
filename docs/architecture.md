# Architecture

Tactical Calf provisions air-gapped AMD64 Talos clusters from K3s on macOS.
Commands are in the [README](../README.md); fixed addresses and ports are in
[packages/bootstrap/README.md](../packages/bootstrap/README.md).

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

Zarf's internal registry is the only registry. Three kinds of package fill it.
The bootstrap package, `packages/bootstrap/`, carries the bootstrap services. It
is deployed with one cluster's values and serves that cluster's nodes until it
is deployed for another, so a cluster's values are deployed again before one of
its nodes is reinstalled. A Talos package in `packages/talos/v<version>/`
carries one Talos version's Image Factory source artifacts, its `talosctl`
image, and the startup images that version pins, such as etcd, CoreDNS, and
Flannel, and builds its installer. A Kubernetes package in
`packages/kubernetes/v<version>/` carries one Kubernetes version's kubelet,
control plane, and kube-proxy images. These release packages can be deployed
side by side, after the bootstrap package, so a cluster upgrades Talos and
Kubernetes separately.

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
cluster's Talos and Kubernetes versions need their packages deployed for as
long as the cluster runs them.

The bootstrap package registers separate content-addressed PXE and installer
schematics with Image Factory. Only the PXE schematic carries the Remote Config
argument. Before PXE boot, each release's warm-up Job, a component shared by all
releases, builds the installer and pushes
`siderolabs/metal-installer/<schematic-id>:<version>`, the reference used by the
machine configuration. Zarf health checks pass once a Job's Pod runs, so Zarf
`wait` actions hold each deployment until its Jobs complete.

The fixed proof-of-concept pull credential is supplied during Zarf
initialization and included in the Talos machine configuration; it is not
treated as a secret. Zarf keeps its generated push credential in cluster state
and injects registry credentials into component Secrets at deployment, so they
are not embedded in any package. K3s encrypts Secrets at rest with `secretbox`.

SOPS protects the site-specific inputs: each cluster's `topf.yaml` encrypts its
nodes' MAC addresses, and its `secrets.sops.yaml` contains its Talos secrets and
certificates. The operator age key remains outside the repository.

## PXE configuration and bootstrap

Booter PXE boots the `talosVersion` of the cluster the bootstrap package serves,
so the maintenance system that reads the machine configuration matches the
installed version. It adds the Remote Config URL to the PXE kernel command line:

```text
talos.config=http://172.29.231.2:50085/metadata?h=${hostname}&m=${mac}&s=${serial}&u=${uuid}
```

Talos expands the URL placeholders from hardware metadata. `topf` renders the
complete configuration locally from the node list and the patch tree of the
cluster's Talos minor, decrypting SOPS files itself. Each minor has its own
complete tree because its schema can move settings to new documents: Talos 1.14
generates them and rejects deprecated v1alpha1 fields beside them, while 1.13
does not know them. A tree holds no cluster data: per-node values are node data
in `topf.yaml`, filled in by its `all/*.yaml.tpl` templates, so upgrading a
cluster only changes its `patchesDir`; a tree no cluster uses is deleted.

Each MAC is stored once, as node data in `topf.yaml`. The minor tree's
`all/network.yaml.tpl` selects the NIC by it, and a decrypted copy of
`topf.yaml` next to the rendered configuration is the bootstrap package's
values. Zarf renders them into Go templates: Booter's version, a DHCP
reservation per node, and Remote Config's volume, which projects each node's
configuration from the cluster package's Secret to `m/<mac>.yaml`, so the
cluster package is deployed first. An unknown MAC receives HTTP 404. The cluster
package passes the configurations as sensitive file variables, so plaintext
machine configuration is neither committed nor included in a package.

Talos receives the complete configuration during PXE boot, saves it in the
`STATE` partition, and reboots. Installation needs no separate
`talosctl apply-config` step. `talosctl bootstrap` remains an explicit,
one-time operation after installation; Remote Config does not bootstrap
Kubernetes.

Remote Config uses unauthenticated HTTP because the node initially has no
credentials. The disconnected provisioning network is therefore the trust
boundary: the served configuration contains the registry pull credential.

## Upgrades and configuration changes

`topf apply` converges running nodes to the rendered configuration, one
control-plane node at a time. Each cluster's package,
`clusters/<cluster>/zarf.yaml`, stores the talosconfig and the configurations,
and upgrades versions with two optional components from
`packages/components/cluster-upgrades`, templated from its `topf.yaml`. A Job
named by Talos version runs `talosctl upgrade` with the warmed-up installer on
each node in turn; an upgrade always reinstalls and reboots, so it runs once per
version, including once on its first deployment. A Job named by Kubernetes
version then runs `talosctl upgrade-k8s`. Zarf waits for each Job to complete; a
failed Job fails the deployment when its wait times out. The Jobs run the target
release's `talosctl` image, so its Talos package and installer warm-up must be
deployed first. After a Talos minor upgrade, `topf apply` moves the nodes to the
new minor's patch tree.

The Jobs run in the bootstrap cluster, which stays reachable while a node
reboots. `talosctl bootstrap` remains manual: running it again after one
control-plane node is reset would start a second etcd cluster instead of
rejoining the first.
