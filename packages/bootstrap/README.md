# Bootstrap package

`packages/` holds everything every cluster shares; each cluster's own package
is in `clusters/<cluster>/`. Each directory here contains one Zarf component of
the bootstrap package and is a separate Kustomize entry point, except Remote
Config, whose volume is a template loop. Zarf can therefore deploy and check
each component independently. Each release package is a single `zarf.yaml`. A
Talos package, `packages/talos/v<version>`, holds its images, its version as
constants, and an import of `packages/components/installer-warmup`, which fills
the version into the warm-up Job; a Kubernetes package,
`packages/kubernetes/v<version>`, holds only images.
`packages/components/cluster-upgrades` holds the upgrade Jobs, imported by each
cluster's package in `clusters/<cluster>/`; see
[architecture](../../docs/architecture.md).

Service configuration lives under `config/` and is included in the relevant
ConfigMap. The machine configurations are the exception: the cluster package
passes them as sensitive Zarf file variables into the `<cluster>-talos` Secret.

## Fixed addresses and ports

Provisioning Pods use `hostNetwork: true`. These are host addresses and ports,
not Kubernetes Service addresses:

- `172.29.231.2` is the Colima VM's bridge address on the provisioning network,
  fixed by `config/colima/tactical-calf-bootstrap.yaml`.
- `127.0.0.1:31999` is Zarf's default registry NodePort, reached over the
  node's loopback.
- Service ports are defined as `ZARF_CONST_*` values in each `zarf.yaml`. Each
  `containerPort` also contains the literal port number because Kustomize
  renders a templated `containerPort` as `null`. Probes refer to these ports by
  name. Keep both values in sync, as well as any matching values in
  `config/image-factory/config.yaml`, `clusters/`, and `patches/`; those files
  are rendered outside Zarf templating.
- Readiness probes target `172.29.231.2` so a deploy fails if PXE clients
  cannot reach the service; liveness probes target `127.0.0.1` to check only
  the process.

Booter, dnsmasq, and Remote Config are Go templates over the values the
bootstrap package is deployed with: the cluster's decrypted `topf.yaml`. They
are listed as `files`, because `zarf package deploy` does not template
Kustomizations. They fill Booter's Talos version, a dnsmasq `--dhcp-host` per
node, and Remote Config's `m/<mac>.yaml` file for each node's configuration.
Schematic IDs are content-addressed. Changing a kernel argument or port also
changes the IDs in `packages/bootstrap/schematic-registration/job.yaml`,
`packages/components/installer-warmup/job.yaml`,
`packages/components/cluster-upgrades/talos-upgrade.yaml`, and
`packages/bootstrap/booter`. `topf` computes the installer ID in the machine
configuration from `config/schematics/`.