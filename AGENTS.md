# AGENTS.md

## Project context

- Tactical Calf is a proof of concept for provisioning an air-gapped AMD64
  Talos node over PXE from a macOS-hosted Colima/K3s bootstrap cluster.
- The implementation uses an x86_64 Colima VM and AMD64 Zarf artifacts. Do not
  silently switch architectures; an ARM64 bootstrap is only a possible future.
- Bootstrap workloads run in the `talos-bootstrap` namespace. Keep
  `tactical-calf` branding for the project, cluster, nodes, and Colima profile.
- The intended path is: build the package, deploy it to Colima, PXE boot
  the target, let Talos Remote Config deliver the full machine configuration,
  then run `talosctl bootstrap` once.

## Non-negotiable constraints

- Do not bump Zarf package versions.
- Do not use Zarf actions unless explicitly requested.
- Preserve the air-gap. Runtime workloads must not require upstream network
  access; include and pin every required image or artifact in the package.
- Do not reset, recreate, or otherwise mutate the Colima VM or the Talos node
  unless the user explicitly asks. Preserve working state by default.
- Keep the files under `talos/` that end in `.sops.yaml` encrypted. Never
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
- Minimize YAML churn and duplicated configuration. Keep each service in its
  own `manifests/<component>/` directory and as its own Zarf component; keep
  non-manifest configuration under `config/`.
- Keep hardware identifiers out of plaintext tracked files and only in encrypted
  `talos/talenv.sops.yaml`; do not add a custom inventory generator.

## Documentation

- This repository is meant to be published. Prefer deleting information over
  qualifying it: no changelogs, no superseded alternatives, no idle detail.
- Keep the root README at most 100 lines and this file under 80. `docs/` holds
  only `architecture.md`; recovery procedures belong in the README.
- Explain hardcoded addresses, ports, and identifiers once, in the nearest
  README, not as comments in every file. Add a YAML comment only for behavior a
  reader cannot infer from the surrounding keys.

## Workflow and verification

- Each cluster has its own single-context kubeconfig. `KUBECONFIG` already
  points at the Colima bootstrap cluster for Zarf and bootstrap services; run
  Talos workload commands as `KUBECONFIG="$TALOS_KUBECONFIG" kubectl ...`.
  Never add a context-switching step that outlives a single command.
- Diagnose from current evidence: inspect pods, events, logs, rendered
  manifests, listening ports, and network reachability before editing.
- For fixes, make the smallest change that addresses the observed cause and
  test that workflow directly. Report a result as working only after verifying
  it; if hardware is unavailable, say which checks were static only.
- Run `zarf dev lint .`, render every changed Kustomization with
  `kubectl kustomize`, and run `git diff --check`. Components generating
  ConfigMaps from `config/` need `--load-restrictor LoadRestrictionsNone`; see
  `manifests/README.md`. Add live checks when the hardware is available.

## Architecture invariants

- Talos Remote Config serves the complete machine configuration selected by
  MAC address. Do not reintroduce a separate `talosctl apply-config` step.
- The dnsmasq reservation and Remote Config are complementary: DHCP keeps the
  node address stable during installation; Remote Config serves its config.
- `talosctl bootstrap` is intentionally a separate, one-time operation after
  installation; Remote Config does not bootstrap Kubernetes.
- Use the Zarf internal registry and the existing declarative registry alias
  setup. Do not add a second registry or host-side aliasing workflow without an
  explicit design change.
