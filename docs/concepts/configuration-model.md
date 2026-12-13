# Configuration model

An `Application` has five parts. All of them are maps: the key is a name you choose, and the
name ends up in the names of generated resources.

```text
Application
├── metadata        name, owner, category, storage requirements (persistence)
├── components      workloads ── units (containers) ── ports, env, storage, health, sizing
├── data            configuration values, secrets, storage
├── services        databases, mail, LDAP, OIDC (platform) · Redis, Memcached, NetTool (deployed)
└── security        Kubernetes API permissions
```

## Components and units

A **component** is one workload; its **units** are the containers in its pods.

| Component | Generates | Units allowed |
|-----------|-----------|---------------|
| `ComponentService` | Deployment (StatefulSet if `stateful`), Services, HTTPRoutes | `InitUnit`, `ExecutableUnit`, `ServiceUnit` (at least one with ports) |
| `ComponentWorker` | Deployment (StatefulSet if `stateful`) | `ExecutableUnit` |
| `ComponentTask` | Job, or CronJob if `schedule` is set | `ExecutableUnit` |
| `ComponentDaemon` | DaemonSet (+ Services/HTTPRoutes for service units) | all |

| Unit | Container kind | Can have |
|------|----------------|----------|
| `InitUnit` | init container | image, command, args, env, storage |
| `ExecutableUnit` | container | + sizing, health (`command` probes only) |
| `ServiceUnit` | container with ports | + ports, `http`/`socket` probes |

## Data and how units use it

`data` items are defined once and referenced by name:

| Item | Generates | Use in a unit |
|------|-----------|---------------|
| `Configuration` | ConfigMap entry | `env = { X = { ref = "<name>" } }`, `env` attribute on the item, or mount via `storage` |
| `SecretValue` | Secret entry (value in Git, base64) | same as Configuration |
| `Secret` | ExternalSecret entry (value from the secret store) | same; mounting requires `volume` |
| `SecretReference` | nothing (Secret exists already) | `ref` or `env` attribute; mounting requires `volume` |
| `Certificate` | cert-manager Certificate (issuer from the platform) | mount via `storage` |
| `Persistence` | PVC for `VolumeRequest`; pod volume for the others | `storage = { <name> = { mountPath = "..." } }` |

Items apply to all components unless `component = [...]` restricts them.

## Defaults and overrides

Values are resolved in this order; later layers can only override what the earlier layer exposes:

1. **Schema defaults**, e.g. `Port.protocol = "http"`, `ComponentBase.criticality = "normal"`.
2. **Package values**: everything the package sets explicitly.
3. **Instance settings**: only what the package exposes in its config schema (for example
   `logLevel` in `examples/packages/shop/shop.k`). Instances cannot override other package values.
4. **Platform policy**: probe timing, sizing numbers, labels, time zone, storage classes,
   gateways. These are not overridable by packages.
5. **Render-time overrides** of instance identity: the KCL options `instanceName`,
   `instanceNamespace` and `instanceStage` (`kcl run -D instanceName=x ...`), or the ArgoCD
   variables `ARGOCD_APP_NAME` / `ARGOCD_APP_NAMESPACE`.

Absent, empty and default values are distinct:

- An **absent** optional attribute generates nothing, e.g. no `sizing` means no `resources`.
- An **empty list** is not the same as an absent one: `component = []` selects *no* component,
  an absent `component` selects *all* components.
- A **default** is applied by the schema and visible in the generated reference.

## Names

The instance name is `metadata.name` (plus `-<suffix>`), unless overridden at render time.
Resource names derive from it:

| Resource | Name |
|----------|------|
| ServiceAccount, Role "access", ConfigMap, Secret, ExternalSecret | `<instance>` |
| Workload | `<instance>` with one component, otherwise `<instance>-<component>` |
| Service | see the [engine reference](../reference/engine.md#naming) |
| PVC | `<instance>` with one claim, otherwise `<instance>-<data name>` |

Because names are derived, component, unit and port names have to be valid Kubernetes names;
the schema checks this.

## Composition

Packages are ordinary KCL, so the usual composition tools apply:

- **Lambdas** for repeated parts, e.g. `_image = lambda name: str -> schema.Image {...}` in
  `examples/packages/shop/shop.k`.
- **Config schemas** derived from `schema.InstanceConfig` define what instances may change.
- **Separate `application` and `pkg` lambdas** keep the model testable: tests can call
  `engine.renderResources(engine.instantiate(application(config), config), settings)`
  and inspect individual resources
  (see `tests/examples_test.k`).
