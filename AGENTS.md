# AGENTS.md

## Project context

- Tactical Calf is a proof of concept for provisioning air-gapped AMD64 Talos
  clusters over PXE from a macOS-hosted Colima/K3s bootstrap cluster.
- The implementation uses an x86_64 Colima VM and AMD64 Zarf artifacts. Do not
  silently switch architectures; an ARM64 bootstrap is only a possible future.
- Bootstrap workloads run in the `talos-bootstrap` namespace. `tactical-calf`
  names the project and Colima profile; clusters are `herd-zero`, `herd-one`.
- The intended path is: build the packages, deploy them to Colima, PXE boot
  the target, let Talos Remote Config deliver the full machine configuration,
  then run `talosctl bootstrap` once; later, `topf apply` and Jobs change it.

## Non-negotiable constraints

- Do not bump Zarf package versions, except to match a cluster's versions.
- Use Zarf actions only to wait for a Job to complete, which health checks miss.
- Preserve the air-gap. Runtime workloads must not require upstream network
  access; package every image and artifact, pinned by digest or release tag.
- Do not reset, recreate, or otherwise mutate the Colima VM or the Talos node
  unless the user explicitly asks. Preserve working state by default.
- Keep `*.sops.yaml` files and each `topf.yaml`'s MACs encrypted. Never
  commit generated `clusterconfig`, kubeconfigs, age keys, package artifacts,
  or runtime data, and never store a private key inside the repository.

## Implementation style

- Keep the proof of concept small, direct, and declarative. Prefer Kubernetes
  manifests, Kustomize, Zarf components, and in-cluster Jobs over host scripts.
- Do not add generators, wrapper scripts, task runners, or Zarf actions for a
  workflow that can be expressed directly in configuration or a few commands.
- Keep commands simple and allow useful failures to surface. Avoid elaborate
  preflight checks, retries, fallback paths, and compatibility code unless a
  demonstrated failure requires them.
- Minimize YAML churn and duplicated configuration. Keep each package in
  `packages/` (each service in its own `bootstrap/<component>/`, imports in
  `components/`), shared files in `config/`, each cluster in `clusters/`.
  Each Talos minor has one complete `patches/talos-<minor>/` tree without
  cluster data; `all/*.yaml.tpl` fill in `topf.yaml` node data.

## Documentation

- This repository is meant to be published. Prefer deleting information over
  qualifying it: no changelogs, no superseded alternatives, no idle detail.
- Keep the root README at most 100 lines and this file under 80. `docs/` holds
  only `architecture.md`; recovery procedures belong in the README.
- Explain hardcoded addresses, ports, and identifiers once, in the nearest
  README, not as comments in every file. Add a YAML comment only for behavior a
  reader cannot infer from the surrounding keys.

## Workflow and verification

- Each cluster has its own single-context kubeconfig and talosconfig. mise
  points `KUBECONFIG` at Colima at the repository root and at the cluster's
  kubeconfig in its directory. Never add a context-switching step that
  outlives a single command. Run Zarf from the repository root, and `topf`,
  `talosctl`, and the cluster's `kubectl` in the cluster's directory.
- Diagnose from current evidence: inspect pods, events, logs, rendered
  manifests, listening ports, and network reachability before editing.
- For fixes, make the smallest change that addresses the observed cause and
  test that workflow directly. Report a result as working only after verifying
  it; if hardware is unavailable, say which checks were static only.
- Run `zarf dev lint` per package and `git diff --check`. Render templates with
  `zarf dev inspect manifests`, the bootstrap package with a cluster's values,
  and changed Kustomizations with `kubectl kustomize` (with `--load-restrictor
  LoadRestrictionsNone` for `config/`). Check live when hardware is available.

## Architecture invariants

- Remote Config configures an installing node, selected by MAC address;
  running nodes change only through `topf apply` and the upgrade Jobs.
- The dnsmasq reservation and Remote Config are complementary: DHCP keeps the
  node address stable during installation; Remote Config serves its config.
- `talosctl bootstrap` is intentionally a separate, one-time operation after
  installation; neither Remote Config nor a cluster package runs it.
- A cluster's Talos and Kubernetes versions need their packages deployed first.
  Use only the Zarf internal registry; no second registry or host-side image
  retagging without a design change.
