# Architecture

Tactical Calf provisions an air-gapped AMD64 Talos node from K3s on macOS.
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
keeps this link from becoming the VM's default route. `.envrc` gives
`COLIMA_HOME` a path short enough for the macOS socket limit.

## Provisioning network

The VM bridges `col0` to the adapter as `172.29.231.2/24`. Provisioning Pods
use the host network, making DHCP, TFTP, DNS, NTP, Booter, Image Factory,
Remote Config, and the Zarf registry directly reachable by the physical node.
The subnet must not overlap a local or VPN route.

The declared node keeps its MAC reservation at `172.29.231.20`; changing
address between PXE and installation could interrupt an installer pull.
Unknown machines receive temporary leases from `172.29.231.200-239` but no
machine configuration. The Kubernetes API remains separately reachable at
`127.0.0.1:6443`, independent of the PXE cable.

## Offline images and registry names

Zarf's internal registry is the only registry. The package includes every
bootstrap image, Image Factory source artifact, and Kubernetes startup image,
all pinned by digest.

Zarf rewrites upstream references into internal repository names and imports
their pinned manifests by digest. Image Factory and Talos instead request some
of them by version tag, so `registry-setup` adds tags to those exact digests:

```text
ghcr.io/siderolabs/imager:v1.13.4@sha256:...
  -> <Zarf registry>/siderolabs/imager@sha256:...
  -> <Zarf registry>/siderolabs/imager:v1.13.4

registry.k8s.io/coredns/coredns:v1.14.2@sha256:...
  -> <Zarf registry>/coredns/coredns@sha256:...
  -> <Zarf registry>/coredns/coredns:v1.14.2
```

These are local aliases, not upstream pulls or unpinned replacements. Talos
mirrors `ghcr.io` and `registry.k8s.io` to `172.29.231.2:31999` with fallback
disabled; their internal paths match Zarf's rewritten names.

After the aliases exist, separate content-addressed PXE and installer
schematics are registered with Image Factory. Only the PXE schematic carries
the Remote Config argument. Before PXE boot, the warm-up Job builds the
installer and pushes `siderolabs/metal-installer/<schematic-id>:v1.13.4`, the
reference used by the machine configuration.

The fixed proof-of-concept pull credential is supplied during Zarf
initialization and included in the Talos machine configuration; it is not
treated as a secret. Zarf keeps its generated push credential in cluster state
and injects registry credentials into component Secrets at deployment, so they
are not embedded in the package. K3s encrypts Secrets at rest with `secretbox`.

SOPS protects the site-specific inputs: `talenv.sops.yaml` contains the hardware
identifiers, while `talsecret.sops.yaml` contains the Talos cluster secrets and
certificates. The operator age key remains outside the repository.

## PXE configuration and bootstrap

Booter adds the Remote Config URL to the PXE kernel command line:

```text
talos.config=http://172.29.231.2:50085/metadata?h=${hostname}&m=${mac}&s=${serial}&u=${uuid}
```

Talos expands the URL placeholders from hardware metadata. `talhelper`
generates the complete configuration locally, and deployment passes it as a
sensitive file variable into a Secret keyed by MAC address. Remote Config
serves the matching entry; an unknown MAC receives HTTP 404. Plaintext machine
configuration is neither committed nor included in the package.

Talos receives the complete configuration during PXE boot, saves it in the
`STATE` partition, and reboots. There is no separate `talosctl apply-config`
step. `talosctl bootstrap` remains an explicit, one-time operation after
installation; Remote Config does not bootstrap Kubernetes.

Remote Config uses unauthenticated HTTP because the node initially has no
credentials. The disconnected provisioning network is therefore the trust
boundary: the served configuration contains the registry pull credential.
