# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

This repository manages a single-node Talos Linux Kubernetes cluster (`k8s-control-1`, VIP `192.168.10.200`) using GitOps via FluxCD. It was bootstrapped with [TrueForge ForgeTool](https://trueforge.org/). The recommended development environment is the provided devcontainer, which pre-installs all required tools (`talhelper`, `flux`, `sops`, `talosctl`, `kubectl`).

## Key Files

- `clusters/main/clusterenv.yaml` — The single source of truth for all cluster variables. **SOPS-encrypted in Git.** Edit this to change IPs, credentials, or add new variables.
- `clusters/main/talos/talconfig.yaml` — Talos machine configuration template; references `${VAR}` variables from `clusterenv.yaml`.
- `clusters/main/talos/generated/` — Generated Talos machine configs and `talosconfig`. Do not edit manually.
- `.sops.yaml` — Defines which files and fields SOPS encrypts.
- `age.agekey` — Local age private key for SOPS decryption (never commit changes to this pattern of file).

## Secret Management (SOPS + age)

All secrets are encrypted with SOPS using age. The rules in `.sops.yaml`:
- `clusterenv.yaml` and `talsecret.yaml` → fully encrypted
- `*.secret.yaml` files in `clusters/main/kubernetes/` → fields matching the sensitive-field regex encrypted
- `authelia-config.yaml` → fully encrypted
- `values-sec.yaml` files → fully encrypted

```bash
# Encrypt a file in-place
sops --encrypt --in-place <file>

# Edit a SOPS-encrypted file
sops <file>

# Decrypt to stdout (without modifying the file)
sops --decrypt <file>
```

The age key must be available at `SOPS_AGE_KEY_FILE` or `~/.config/sops/age/keys.txt`.

## Talos Configuration

Talos machine configs are generated via `talhelper`:

```bash
talhelper genconfig \
  -c clusters/main/talos/talconfig.yaml \
  -s clusters/main/talos/generated/talsecret.yaml \
  -e clusters/main/clusterenv.yaml \
  -o clusters/main/talos/generated/
```

After generating, apply configs with:
```bash
talosctl apply-config --insecure --nodes <NODE_IP> --file clusters/main/talos/generated/<hostname>.yaml
```

## GitOps Architecture (FluxCD)

Flux watches this Git repo and reconciles all resources under `clusters/main/kubernetes/`. Variables in manifests use `${VAR}` syntax — Flux resolves them at runtime from the `cluster-config` ConfigMap (sourced from `clustersettings.secret.yaml`).

The Kubernetes directory is layered with explicit dependencies:

| Layer | Path | Purpose |
|---|---|---|
| `flux-system` | `kubernetes/flux-system/` | FluxCD bootstrap, SOPS secret, GitRepository |
| `kube-system` | `kubernetes/kube-system/` | Core components: Cilium CNI, metrics-server, descheduler, kubelet-csr-approver |
| `system` | `kubernetes/system/` | Platform infra: cert-manager, CloudNative-PG, Flux Operator (web UI `flux.${DOMAIN_0}`), MetalLB, kube-prometheus-stack, Spegel, truenas-csi (default StorageClass `truenas-iscsi`), VolSync |
| `core` | `kubernetes/core/` | Cluster services: Blocky DNS, ClusterIssuers, MetalLB config, system-upgrade-controller |
| `networking` | `kubernetes/networking/` | Envoy Gateway (internal and external Gateway), Tailscale |
| `apps` | `kubernetes/apps/` | User applications: Authelia, LLDAP, Grafana, Vaultwarden, etc. |

## Adding a New Application

Each app follows this structure:
```
clusters/main/kubernetes/apps/<app-name>/
  ks.yaml               # FluxCD Kustomization (entry point)
  app/
    kustomization.yaml  # Kustomize config
    namespace.yaml      # Namespace (if needed)
    helm-release.yaml   # HelmRelease resource
    values-sec.yaml     # SOPS-encrypted Helm values (if sensitive)
```

1. Create `ks.yaml` pointing to `clusters/main/kubernetes/apps/<app-name>/app`
2. Reference it in `clusters/main/kubernetes/apps/kustomization.yaml`
3. If the app needs secrets, use `${VAR}` substitution from `clusterenv.yaml` or create a `values-sec.yaml` (must be SOPS-encrypted)

## Cluster Variables (conventions)

The repo is public: IPs, NAS paths, hostnames, e-mail addresses and group names go into `clusterenv.yaml`
(SOPS) and are referenced as `${VAR}` in manifests. Never hardcode them.

- Domains: `<app>.${DOMAIN_0}`
- MetalLB IPs: `<APP>_IP` (e.g. `PLEX_IP`, `ADGUARD_IP`, `ENVOY_INTERNAL_IP`)
- NFS: `server: ${NFS_SERVER_0}`, `path: ${NFS_PATH_<APP>_<VOLUME>}` (shared paths: `NFS_PATH_DOWNLOAD_CACHE`, `NFS_PATH_MEDIA_*`)
- Networks: `PODNET`, `SVCNET`, `LAN_NET`
- CNPG S3 backups: `credentials.mys3` from `${CNPG_BACKUP_AWS_S3_*}`
- App secrets: `values-sec.yaml` (SOPS) via `valuesFrom`

A new variable must be added to both `clusters/main/clusterenv.yaml` and
`clusters/main/kubernetes/flux-system/flux/clustersettings.secret.yaml` (the `cluster-config` ConfigMap that Flux
substitutes from; substitution is strict, a missing variable breaks the whole Kustomization).

## File Conventions

- `.ct` suffix — ForgeTool-managed cluster template files. **Do not edit these directly**; they are regenerated from `clusterenv.yaml`. The comment "DO NOT ALTER THIS FILE, CHANGE DO NOT PERSIST" confirms this.
- `values-sec.yaml` — Fully SOPS-encrypted Helm values for secrets.
- `*.secret.yaml` — SOPS-encrypted Kubernetes Secret manifests.
- Keep lists sorted alphabetically: `kustomization.yaml` resources, namespace/group lists, hosts, Authelia domains.
- Prefer the simplest setup that works; maintainability beats fine-grained tightness.
- Every values change of a TrueCharts app is a Helm upgrade. The chart puts the label `helm-revision` into the pod
  template, so each upgrade restarts all pods of the app, whatever changed. Apps with iSCSI volumes then stage their
  volumes again, and many parallel stagings block each other (csi-lib-iscsi: max. 3 s per `iscsiadm` call).
  A change to many apps with volumes must roll out in steps of max. 2 apps. Prefer plain manifests (for example
  HTTPRoutes) when they avoid a Helm upgrade.

## Writing Style (ASD-STE100)

Write all text for this repo in Simplified Technical English (ASD-STE100): chat replies, PR descriptions, commit
messages, code comments, and notes in `migration/`. If the `asd-ste100` skill is available, use it.

- Use the STE-flavored mode for replies, PR descriptions, commit messages, comments and notes.
- Use the strict mode for procedures, instructions and error text.
- Use short sentences: max. 20 words for instructions, max. 25 words for descriptions.
- Use active voice and simple tenses. Do not use semicolons or phrasal verbs.
- Write one instruction per sentence. Use a list for 3 or more steps or conditions.
- Keep all numbers, conditions, scope and hedges ("may", "could"). Do not add facts.

## NetworkPolicies (policy groups)

Ingress-only policies that reference **namespace labels `policy-group/<group>: "true"` only**, never namespace names.
Every app allows its own namespace plus `cnpg-operator`, `ingress` and `monitoring` (+ app-specific groups / LoadBalancer ports).

| Group | Members (callers) | Allowed into |
|---|---|---|
| `cnpg-operator` | cloudnative-pg | all apps |
| `ingress` | envoy-gateway-system (Envoy proxies) | all apps |
| `ingress-internal` | envoy-gateway-system (Envoy proxies) | internal-only apps (headlamp), Paperless web, Flux web UI |
| `ldap-clients` | authelia, jellyfin, syncthing | lldap |
| `media` | apps that call other media apps (*arr, Seerr, Tautulli, Kometa, ...; not qbittorrent/flaresolverr/plex/jellyfin/tdarr) | media apps |
| `monitoring` | gatus, kube-prometheus-stack | all apps |
| `ntfy-clients` | apps that send notifications | ntfy |
| `tailscale` | tailscale | LoadBalancer ports |

To add an app or caller: put the namespace into the group (label in its `namespace.yaml`) and list the group for the target.

## Gateways (Envoy Gateway, Gateway API, no Ingresses)

Envoy Gateway (`networking/envoy-gateway/`, GatewayClass `envoy`) runs two Gateways in `envoy-gateway-system`, each
with its own proxy and LoadBalancer IP. TLS by the wildcard certificate on the Gateway listeners. A ClientTrafficPolicy
per Gateway drops client-supplied `X-Forwarded-For` and `Remote-*` headers and sets HSTS, nosniff and Referrer-Policy.

- `internal` (`ENVOY_INTERNAL_IP`): LAN-only, never port-forward. Blocky `customDNS` maps the domain to this IP.
  TrueCharts apps attach with `route.envoy` (`gateway: internal`, `gatewayNamespace: envoy-gateway-system`).
- `external` (`ENVOY_EXTERNAL_IP`): Internet-facing, the router forwards WAN 443 to this IP on port 443.
  **Opt-in**: only namespaces labelled `gateway/external: "true"` (in their `namespace.yaml`) can attach routes.
  Routes are plain HTTPRoutes in `networking/envoy-gateway/app/routes-external.yaml` (no Helm upgrade of the app).
  A route in an unlabelled namespace shows `Accepted: False` (`NotAllowedByListeners`).
- A public app needs both: the `gateway/external` namespace label and a route in `routes-external.yaml`.
- Authelia: a SecurityPolicy per route (`integrations.envoy.securityPolicy`, or written out for plain routes), with
  the `auth.type: authelia` settings plus `x-forwarded-for`. The policy lives in the route's namespace. The
  ReferenceGrants in `networking/envoy-gateway/app/referencegrant.yaml` must list that namespace (max. 16 per grant).

## Notes and Plans (Obsidian)

`migration/` is a gitignored symlink to a clone of the private repo `madchr1st/talos-notes`. On the laptop, the clone
is the `Talos` folder in the user's Obsidian vault. In the `claude-code` pod, it is `~/talos-notes`.

- In the pod, run `git -C migration pull --rebase` before you read or change notes. After a change, commit only the
  changed notes and push them. If a rebase conflict occurs, stop and tell the user.
- On the laptop, the Obsidian Git plugin commits, pulls and pushes. Do not commit notes there.
- Write all plans, designs, specs, reviews and notes to `migration/`. This also applies to skills that have a
  different default path (for example `docs/superpowers/`).
- Only `CLAUDE.md` and `README.md` stay in the repo as Markdown files.
- Keep the notes flat in `migration/`. Manifests refer to them by path.
- Start each note with the properties `type` (`plan`, `review`, `log`, `reference`), `status` (`idea`, `planned`,
  `active`, `done`) and `area` (`apps`, `network`, `platform`, `security`, `storage`). `Home.md` lists the notes by status.
- Update `status` when the work starts or is complete.
- Do not put secrets into notes. The notes sync to GitHub and other devices.
- Put scripts, logs and dumps into `migration-work/` (gitignored, local only).

## Resources

Set requests from the real use (Grafana, `kubectl top`). No CPU limit (`limits.cpu: 0` on TrueForge charts): CPU is
compressible. Memory request = peak + 15 %. Memory limit = max(request, a floor for rare peaks).

## Talos and Kubernetes Upgrades

Renovate sets the versions in `talconfig.yaml` and `flux-system/flux/upgradesettings.yaml`.

- Kubernetes: automatic. The system-upgrade-controller Plan `kubernetes` runs `talosctl upgrade-k8s` after the merge.
- Talos: manual (there is no Talos Plan). After the merge, do the procedure "Talos upgrade" below.
- Do not use `clustertool talos upgrade` of ClusterTool 4. It also runs `talosctl upgrade-k8s` without `--to`, and its
  default version can downgrade Kubernetes (2026-12-22: v1.36.8 to v1.36.2).
- If you run `talosctl upgrade-k8s` by hand, always set `--to <version>`.
- Upgrade Kubernetes before Talos. The `kubernetes` Plan only selects nodes that run `TALOS_VERSION`.
- Before an upgrade, make sure that no pod hangs in `ContainerCreating` (see "Stuck iSCSI staging").
- Do not add PodDisruptionBudgets that need an available pod. On a single node, they block the drain, and the Talos
  upgrade stops before the reboot. Set `singleNode: true` for each CNPG cluster of a TrueCharts app.
- If the kube-apiserver does not start again during `upgrade-k8s` (kubelet: hostPath mounts fail with
  `context deadline exceeded`), restart the kubelet: `talosctl service kubelet restart`. Running pods stay up.
- An upgrade Job stops after 15 min (`DeadlineExceeded`). To try again, delete the failed Job and restart the
  `system-upgrade-controller` Deployment. The controller reads the Plans only every 15 min.

### Talos upgrade

All apps and Blocky DNS are down during the upgrade. Use a `talosctl` that has the new Talos version.

1. Make sure that all pods and all CNPG clusters are ready.
2. Read the schematic ID: `talosctl -n <NodeIP> get extensions` (the version of the extension `schematic`).
3. Cordon the node: `kubectl cordon k8s-control-1`.
4. Stop all databases: `kubectl delete pod -A -l cnpg.io/podRole=instance`. Wait until the command is complete.
5. Start the upgrade. Always set the full image, because the default image does not contain the extensions:
   `talosctl -n <NodeIP> upgrade --image factory.talos.dev/metal-installer/<schematic ID>:<version> --drain-timeout 10m`.
6. Make sure that the node is `Ready` and not cordoned.
7. Make sure that all pods are ready, and that `ContinuousArchiving` is `True` for all CNPG clusters.

Steps 3 and 4 prevent a deadlock. The drain stops CoreDNS and the databases at the same time. PostgreSQL does not stop
before it has uploaded its last WAL files to S3, and without DNS the upload fails. CNPG waits up to 30 min
(`stopDelay`), but the drain stops before that. The node then does not reboot. The TrueCharts chart has no value for
`stopDelay`.

If database pods hang in `Terminating` during the drain, delete them again with `--grace-period=30`. Do not use
`--force`, and do not uncordon the node. If the upgrade command stopped with a drain error, run it again.

## Stuck iSCSI staging

Symptom: pods with iSCSI volumes hang in `ContainerCreating` for a long time. The events show `failed to create the
iSCSI node record` or `removing the node database entry failed` with `context deadline exceeded`.

The sidecar `iscsi-lock-cleaner` in the `truenas-csi-node` pod deletes a stale lock after 15 s. Its log shows each
deletion. After a mass restart, the lock can get stuck more than one time, so wait some minutes first.

If the pods still hang, examine the lock by hand:

1. Show the lock: `talosctl -n <NodeIP> ls -l /run/lock/iscsi`. A `lock.write` file that stays is a stale lock.
2. Delete only `lock.write`, not `lock`:
   `kubectl -n truenas-csi exec ds/truenas-csi-node -c csi-node -- rm /host/run/lock/iscsi/lock.write`.
3. Do step 1 again after 1 minute. Repeat step 2 if the lock is stuck again.

The lock is on the host (`/run/lock/iscsi`). The driver runs the `iscsiadm` of the host, so a new `truenas-csi-node` pod
does not clear the lock. Scaling the apps down does not clear it.

Cause: many pods with iSCSI volumes start at the same time (for example, after a node drain, a reboot or a CNPG operator
upgrade). The driver does not limit the parallel `iscsiadm` calls and kills each call after 10 s. A killed call can leave
the lock behind, and `iscsiadm` does not detect a stale lock.

Prevention: the CNPG operator updates instances in place and restarts max. one cluster per minute (`config.data` in
`system/cloudnative-pg/app/helm-release.yaml`). Renovate updates for `cloudnative-pg` and `truenas-csi` need approval in
the Renovate Dashboard. The `csi-node` container has no CPU limit.

## Dependency Update Automation

Renovate is configured via `.github/renovate.json5` extending `github>trueforge-org/renovate-config`. Renovate merges its own patch, minor, digest, pin and lockfile PRs (`automergeType: pr`) after the placeholder CI
passes. Major updates need approval in the Renovate Dashboard.
