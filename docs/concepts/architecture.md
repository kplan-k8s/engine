# Architecture

## Goal: packages that know nothing about the platform

KPlan moves platform decisions (storage classes, ingress, resource limits, labels) from the
package author to the people who own them.

```mermaid
flowchart TB
    A["1 · Instance (examples/apps/*/main.k)<br/>service owner"] -->|instance settings| P
    P["2 · Package (examples/packages/*/*.k)<br/>application developer"] -->|Application| E
    S["3 · Platform settings (examples/platform/*.k)<br/>platform operator"] -->|PlatformSettings| E
    E["4 · Engine (engine/)<br/>platform engineering"] -->|Kubernetes manifests| G[(Git / Argo CD)]
    C["5 · Schema (schema/)<br/>library team"] -.contract.-> A & P & S & E
```

| Layer | Owner | Decides | Knows nothing about |
|-------|-------|---------|---------------------|
| 1 Instance | service owner | which package, which platform, per-instance settings (log level, storage location) | how the package is built |
| 2 Package | application developer | containers, ports, probes, configuration, needed services | storage classes, gateways, sizing numbers, secret stores |
| 3 Platform settings | platform operator | gateways, storage classes, CPU/memory per size class, secret stores, databases | applications |
| 4 Engine | platform engineering | how an Application becomes Kubernetes resources: naming, labels, policies | individual applications |
| 5 Schema | library team | the vocabulary shared by all layers | — |

## Modules

| Module | Public API | Internal |
|--------|-----------|----------|
| `schema` | all schemas and type aliases (see the [schema reference](https://github.com/kplan-k8s/schema/blob/main/docs/reference.md)) | `_`-prefixed helpers in `validation.k` |
| `engine` | `render`, `renderResources`, `instanceName`, `InstanceData`, `RESOLVE_CODES` | every `_`-prefixed lambda |
| `platform` | `platform.settings` (example only) | — |

KCL hides `_`-prefixed names from importers, so the boundary is enforced by the language.

`engine/` files by responsibility:

| File | Generates / provides |
|------|----------------------|
| `main.k` | `render`, `renderResources`: orchestration, managed services, secret items for services |
| `instance.k` | `InstanceData`: instance name, namespace, stage, labels |
| `utils.k` | naming rules (`_serviceName`, `_pvcName`, `_configMapNames`, `_secretName`), gateway lookup |
| `deplyoment.k`, `job.k` | Deployment, StatefulSet, DaemonSet, Job, CronJob |
| `pod.k` | pod spec, containers, env, volumes, mounts, resolve codes |
| `probe.k` | probes |
| `service.k`, `httproute.k` | Services, HTTPRoutes |
| `configmap.k`, `secret.k`, `pvc.k` | ConfigMaps, Secrets and ExternalSecrets, PersistentVolumeClaims |
| `rbac.k`, `serviceaccount.k` | Role(Binding), ClusterRole(Binding), ServiceAccount |
| `svc_redis.k`, `svc_memcached.k`, `svc_nettool.k` | units for engine-deployed services |

## Rendering flow

```mermaid
sequenceDiagram
    participant I as examples/apps/x/main.k
    participant P as examples/packages/x/x.k
    participant E as engine.render
    participant R as renderResources
    I->>P: pkg(config, platform settings)
    P->>P: application(config) → schema.Application (schema checks run here)
    P->>E: render(app, settings, config)
    E->>R: renderResources(app, settings)
    R->>R: InstanceData (name, namespace, stage, labels)
    R->>R: add components for Redis / Memcached / NetTool services
    R->>R: generate resources per kind (engine checks run here)
    R-->>E: [resources]
    E-->>I: YAML stream (manifests.yaml_stream)
```

Validation happens in two places:

1. **Schema checks** (`check:` blocks) run when the package builds its `Application`. They cover
   everything that can be decided from the application alone: names, port ranges, cron syntax,
   references between components, units and data.
2. **Engine checks** (`assert`) run during rendering and cover everything that depends on the
   platform or on engine policy: missing gateways, storage sizes, database types, secret providers,
   resolve codes, name lengths.

## Delivery: from registry to cluster

The modules are published as OCI artifacts, each on its own: schema, engine, handlers, the
platform, and every package of a library. A service owner's repository holds only specs, lock
files and instance settings; the GitOps tool renders the instances from them.

```mermaid
flowchart LR
    L["package library<br/>(workflows publish packages)"] -->|OCI| R[(registry)]
    O["platform, engine, schema<br/>(make push / workflows)"] -->|OCI| R
    R -->|new versions| V["Renovate: pull request<br/>changing kplan.yaml"]
    V --> W["lock workflow:<br/>kplan resolve → kplan.lock.yaml"]
    W -->|review, merge| S["service owner's repository"]
    S --> A["Argo CD + cmp:<br/>kplan render from the lock"]
    R -->|by digest| A
```

- **The lock is what is deployed.** `resolve` pins every module by digest and records where it
  came from; `render` (the [argocd-cmp](https://github.com/kplan-k8s/argocd-cmp) plugin) fetches exactly that
  and fails on a missing or stale lock. A version change is therefore reviewed as a pull request
  with its lock file.
- **Hosting does not matter.** The same flow runs on GitHub with `ghcr.io` and on a private
  setup, e.g. Gitea Actions with Harbor; mirrors of the public modules are named in the
  platform's `kplan.yaml` (schema, engine) or through kplan's environment (KCL modules). See
  [the application specs repository](../guides/application-repository.md), the package
  template's [setup guide](https://github.com/kplan-k8s/package-template/blob/main/docs/setup.md)
  and [troubleshooting](../guides/troubleshooting.md#ci-registries-and-gitea).
