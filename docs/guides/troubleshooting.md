# Troubleshooting

Errors appear in one of three phases. The phase tells you where to look.

| Phase | Looks like | Typical cause |
|-------|-----------|---------------|
| Compile time (type check) | `error[E2G22]: TypeError`, `error[E2L23]: CompileError` | wrong attribute name, wrong type, invalid enum value |
| Schema check | `EvaluationError … Instance check failed … Check failed on the condition: …` | invalid names, broken references inside the application |
| Engine check | `EvaluationError … <message>` from a file in `engine/` | the platform lacks something the package needs |

KCL prints a chain of locations. The **first** location usually points at your package, and the
**last** line contains the message.

## Compile-time errors

**Misspelled attribute**

```text
error[E2L23]: CompileError
25 |                         portz = {
   |                         ^ Cannot add member 'portz' to schema 'ServiceUnit', did you mean '["ports"]'?
```

Fix the attribute name. The [schema reference](https://github.com/kplan-k8s/schema/blob/main/docs/reference.md) lists all attributes.

**Invalid enum value**

```text
error[E2G22]: TypeError
26 |                             http = { port = 80, expose = "public" }
   |                                                 ^ expected str(no) | str(ingress) | str(direct) | str(hidden), got str(public)
```

**Wrong type**

```text
   |                                      ^ expected int, got str(80)
```

Write numbers without quotes (`port = 80`).

**`Cannot add member 'x' to 'schemas ["InitUnit", "ExecutableUnit", "ServiceUnit"]'`**

The value is typed as a union of schemas (`units`, `components`, `data`). KCL cannot tell which
schema a plain `{...}` is meant to be. Name the schema explicitly:
`web = schema.ServiceUnit { ... }` instead of `web = { ... }`.

**`expected one of ["identifier"] got .` on a line starting with `schema.`**

Inside a lambda, a statement that begins with `schema.` is parsed as a schema declaration.
Assign it instead: `_app = schema.Application {...}` and return `_app`.

## Schema check errors

| Message | Fix |
|---------|-----|
| `metadata.name 'Hello_App' is not a valid Kubernetes name …` | lowercase letters, digits, `-`; start with a letter; at most 63 characters |
| `component name 'Web' is not a valid Kubernetes name …` / `unit name …` | same rules (may start with a digit) |
| `port name '…' is not valid …` | at most 15 characters, lowercase, at least one letter |
| `port must be between 1 and 65535` / `svcPort must be …` | fix the number |
| `schedule '…' is not a valid cron expression …` | five fields such as `0 3 * * *`, or `@daily` |
| ``storage 'x' of unit 'u' (component 'c') does not reference an item in `data` or a `volume` of one …`` | add a data item named `x`, use the `volume` name of a Configuration/Secret, mount a `subpath`, or fix the key in `storage` |
| ``storage 'x' … uses subpath volume 'v', which is not an item in `data` …`` | `subpath.volume` must name a data item or a `volume` of one |
| `uid and gid must not be negative` | use 0 (root) or a positive id |
| `capabilities CAP_NET_ADMIN are not valid …` | upper case names without `CAP_` prefix, e.g. `NET_ADMIN` |
| `security 'caps' adds capabilities NET_ADMIN to component 'c', which runs as non-root …` | capabilities of level "privileged" are only effective for root: set `uid = 0` on the component, or limit the entry with `component` |
| ``env 'X' of unit 'u' (component 'c') references data item 'y', which is not defined in `data` `` | add the item or fix `ref` |
| `data 'x' lists unknown component 'c'` / `service 's' lists unknown component 'c'` / `security 's' lists unknown component 'c'` | use names from `components` |
| `security 's' lists unit 'u', which is not a unit of …` | use unit names of the components selected by `component` |
| `ComponentService must have at least one ServiceUnit with ports` | add ports, or use `ComponentWorker` |
| `Exactly one of http, command, or socket must be defined` | each probe has exactly one handler |
| `Readiness socket probe references undefined port 'admin'; defined ports: http` | use one of the listed port names |
| `… http probe does not define which port to use …` | with several ports use `http = { path = "/", port = "<name>" }` |
| `The 'http' or 'socket' options require a port and can only be used with a 'ServiceUnit'` | use a `command` probe or a `ServiceUnit` |
| `application must contain at least one component or data item` | add a component |

## Engine errors

| Message | Fix |
|---------|-----|
| `platform settings: networking.ingress has no entry for stage 'dev' and no 'eval' fallback` | the platform operator adds a gateway for the stage; or render with `-D instanceStage=<stage with gateway>` |
| `no size for volume 'files': …` | set `size` on the `VolumeRequest` (instance) or in `metadata.persistence` (package) |
| `unknown resolve code 'hostname'; supported codes: …` | use a listed code |
| `database type 'mongodb' is not provided by the platform (available: …)` | choose an available type, or ask the platform operator |
| ``A `Secret` data item does not set `provider` and the platform settings define no `secretProviders` …`` | set `provider`, or configure a secret store |
| `Secret demo (vault, aws) would be populated by more than one secret provider …` | use one provider per Secret, or give items different `name`s |
| `Service name(s) … exceed the Kubernetes limit of 63 characters …` | shorten names |
| `component 'c' requires security level 'baseline' (it runs as root (uid = 0)), but the platform only allows 'restricted' in namespace 'apps'` | run the image as non-root (see [security levels](package-authoring.md#security-levels)), drop capabilities, deploy to a namespace with a higher limit, or ask the platform operator |

## Instance configuration errors

| Message | Fix |
|---------|-----|
| `InstanceConfig.persistence binds 'x', which the package does not declare …` | use a name listed in the message |
| `storage requirement 'x' of the package is not bound …` | add `persistence = { x = schema.VolumeRequest {} }` (or another volume) to the instance configuration |
| `data item 'x' has the name of a storage requirement …` | package: remove `x` from `data`; the instance binds it |
| `volume 'x' (500Mi < 1Gi) is smaller than the minSize …` | request at least `minSize` |
| `storage requirement 'x' takes several volumes: bind a schema.VolumeSet …` | bind `x = schema.VolumeSet { volumes = {...} }` |
| `storage requirement 'x' takes one volume, not a VolumeSet …` | bind a single volume; only `multiple` requirements take sets |
| `storage requirement 'x' is not optional: its VolumeSet needs at least one volume` | add a volume to the set |
| `volume 'x-y' of a VolumeSet has the same name as a data item …` | rename volume `y` in the set |
| `storage 'x' of unit … mounts a VolumeSet and must not set subpath` | package: remove `subpath` from the storage entry |
| `InstanceConfig.criticality sets 'x', which is not a service or worker component …` | use a listed component |
| `InstanceConfig.sizing sets 'c.u', which is not a unit with sizing …` | use a listed `component.unit`; init units have no sizing |
| `size '10GB' is not a valid quantity …` | Kubernetes quantities such as `10Gi` or `500M` |

## The manifests are generated but something is wrong

| Symptom | Explanation |
|---------|-------------|
| Instance name or namespace is unexpected | `ARGOCD_APP_NAME` / `ARGOCD_APP_NAMESPACE` or `-D instanceName=…` override them |
| A field has no effect | the engine may not support it; see [fields this engine does not use](../reference/engine.md#schema-fields-this-engine-does-not-use) |
| `TZ` is not your value | the platform sets `TZ`; package values are ignored |
| Service is named `<i>-http-metrics` | a unit with several ports and no ingress port; see [naming](../reference/engine.md#naming) |
| Pod does not start: `container has runAsNonRoot and image will run as root` (or `non-numeric user`) | set `uid`/`gid` to the numeric user of the image, see [security levels](package-authoring.md#security-levels) |
| Container fails with permission errors on a volume | set `uid`/`gid` to the user of the image (volumes are writable for `gid`); for storage with a fixed group, set `volumeGid` in the instance configuration |
| Application cannot reach the Kubernetes API (no token) | add a `SecurityAccess` to create `Role` and `RoleBinding` |
| Deployment uses `Recreate` | `rolling = False` or a `VolumeExisting` is used |
| Argo CD sync fails on a `runOnDeploy` Job (`DeadlineExceeded`, `BackoffLimitExceeded`) | the Job's pods show why: image pull, missing secret, unschedulable, or the job itself failed (logs of its pods; they stay until the next sync). A migration that needs longer than 600 seconds sets `timeout` |
| Argo CD sync hangs on a hook Job | `argocd app terminate-op <app>`, then `kubectl delete job <job>`; if the Job stays (`Terminating`), remove its finalizer: `kubectl patch job <job> --type=json -p '[{"op":"remove","path":"/metadata/finalizers"}]'` |

## Tooling problems

| Symptom | Fix |
|---------|-----|
| `mkdir …/kcl/modules/k8s_1.35: read-only file system` | set `KCL_PKG_PATH` to a writable directory |
| `failed to fetch the manifest of 'k8s'` | allow access to `ghcr.io`, pre-populate the module cache, or (kplan) set `KPLAN_KCL_OCI` to a mirror |
| `kcl test` fails with `name 'test_…' is not defined` in `_kcl_test_N.k` | a previous run with compile errors left runner files behind; `make test` removes them |

## CI, registries and Gitea

Problems of the lock workflow (service owners), the package library's workflows and Argo CD's
plugin, as they show on Gitea in particular. The workflows are in [the application specs
repository](application-repository.md) and the
[package library template](https://github.com/kplan-k8s/package-template/blob/main/docs/setup.md).

| Symptom | Fix |
|---------|-----|
| `container options, volumes and credentials are not supported on Kubernetes` | a Gitea runner on Kubernetes: remove `options:` (e.g. `--user root`) from the job's `container` |
| `apt-get`: permission denied, or `make: not found` | the job runs without root: drop the step that installs packages; the cmp image has `make` |
| `kplan resolve` hangs, or times out reaching `ghcr.io` | the runner (or Argo CD) cannot reach `ghcr.io`: mirror the modules; name the schema and engine with their mirror URLs in the platform's `kplan.yaml`, or set `KPLAN_SCHEMA_OCI` and `KPLAN_KCL_OCI` where `resolve` runs |
| `401 Unauthorized` / `unauthorized` from a registry | no or wrong credentials: write a Docker config with an `auths` entry for the registry and set `DOCKER_CONFIG` (workflows: from the repository's secrets; Argo CD: a mounted pull secret, see [argocd-cmp](https://github.com/kplan-k8s/argocd-cmp#usage)) |
| The lock workflow's checkout fails with `401` | the job's token may not read the repository: give the checkout an access token (secret `LOCK_TOKEN`) |
| The lock workflow ends without a "Lock files" commit | "Resolve and render" failed (its comment on the pull request names the applications, its log the module), or no spec with an application below it changed (the log lists the directories) |
| A pull request cannot be merged: the required check `lock / resolve` (Gitea) or `resolve` (GitHub) is expected but never reports | the workflow has a `paths` filter (remove it: it runs for every pull request), or the "Lock files" commit was pushed with the workflow's own token, which starts no workflow (set the secret `LOCK_TOKEN`) |
| The lock workflow posts no comment | nothing changed for the instances and everything rendered, or the token may not comment (GitHub: `pull-requests: write`; Gitea: `LOCK_TOKEN` with the scope "issue") |
| The workflow does not run for a pull request opened before it was added | Gitea runs a pull request's workflows as they are on its branch: let Renovate rebase it, or merge the default branch into it |
| Gitea: `Merge Failed: While generating the merge, the head was updated` | a workflow (lock files, release label) pushed to the pull request while you merged: wait for its commit, then merge again |
| `the label release-merge needs the secret RELEASE_TOKEN` | set the secret `RELEASE_TOKEN` (see the template's setup guide), or use the label `release` and merge yourself |
| a pull request with the label `release-merge` was merged before its checks ran | the default branch has no required checks: make the check workflow a required check (GitHub: Settings → Branches; Gitea: a branch protection rule with status checks) |
| `the event names no base branch` | the release label or lock workflow ran for an event without a pull request's base branch: run it for a pull request |
| A tag `<id>/<version>` does not start the publish workflow | check the tag filter of the workflow for tags with `/`, and push tags in small batches (GitHub ignores pushes of more than three tags) |

