# Tactical Calf Kubernetes manifests

Each directory contains one Zarf component and is a separate Kustomize entry
point. Zarf can therefore deploy and check each component independently.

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
- Service ports are defined as `ZARF_CONST_*` values in `zarf.yaml`. Each
  `containerPort` also contains the literal port number because Kustomize
  renders a templated `containerPort` as `null`. Probes refer to these ports by
  name. Keep both values in sync, as well as any matching values in
  `config/image-factory/config.yaml` and `talos/talconfig.yaml`; talhelper
  renders those files outside Zarf templating.
- Readiness probes target `172.29.231.2` so a deploy fails if PXE clients
  cannot reach the service; liveness probes target `127.0.0.1` to check only
  the process.

Node MAC forms are passed from encrypted site configuration as sensitive Zarf
variables for the dnsmasq reservation and Remote Config Secret key.
Schematic IDs are content-addressed. Changing a kernel argument or port also
changes the IDs in `manifests/schematic-registration/job.yaml` and
`manifests/booter`.
