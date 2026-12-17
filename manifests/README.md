# Tactical Calf Kubernetes manifests

Each directory contains one Zarf component of the base package and is a
separate Kustomize entry point. Zarf can therefore deploy and check each
component independently. Each release package, `packages/talos-<version>/`, is
a single `zarf.yaml`: its images, its version as constants, and an import of
`packages/installer-warmup`, which fills the version into the warm-up Job.

Service configuration lives under `config/` and is included in the relevant
ConfigMap. Remote Config is the exception. Its machine configuration is passed
as a sensitive Zarf file variable during deployment and written to the
`talos-machine-configs` Secret.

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
  `config/image-factory/config.yaml` and `talos/`; those files are rendered
  outside Zarf templating.
- Readiness probes target `172.29.231.2` so a deploy fails if PXE clients
  cannot reach the service; liveness probes target `127.0.0.1` to check only
  the process.

The node's MAC forms, decrypted from its `hardware.sops.yaml`, and its address
are passed as Zarf variables for the dnsmasq reservation and the Remote Config
Secret key; the MAC forms are sensitive.
Schematic IDs are content-addressed. Changing a kernel argument or port also
changes the IDs in `manifests/schematic-registration/job.yaml`,
`packages/installer-warmup/job.yaml`, and `manifests/booter`. `topf` computes
the installer ID in the machine configuration from `config/schematics/`.
