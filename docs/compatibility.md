# Compatibility

## Verified versions

| Component | Version | How it is verified |
|-----------|---------|--------------------|
| KCL | 0.13.1 | test suite, golden files (CI pins this version) |
| `k8s` KCL module | 1.35 | engine dependency (`engine/kcl.mod`) |
| Kubernetes API schemas | 1.35.0 | `make validate` (kubeconform, strict) |
| Gateway API | `gateway.networking.k8s.io/v1` HTTPRoute | `make validate` with the CRD catalog schema |
| External Secrets | `external-secrets.io/v1` ExternalSecret | `make validate` with the CRD catalog schema |

Other versions are not verified. Generated resources only use GA APIs (`v1`, `apps/v1`,
`batch/v1`, `rbac.authorization.k8s.io/v1`), so older clusters likely work, but this is not tested.
Schema validation does not prove that resources work in a cluster: gateways, secret stores,
storage classes and platform services must exist (see
[platform settings](https://github.com/kplan-k8s/platform-template/blob/main/docs/settings.md#prerequisites-in-the-cluster) in the platform repository).

## Delivery tooling

The workflows of the templates and of [the application specs
repository](guides/application-repository.md) are used with GitHub Actions and with Gitea Actions
(a runner on Kubernetes, Harbor). They run in the cmp image, which pins kcl and kplan.

## Stability

The project is pre-1.0. Until 1.0:

- **Schema:** each release declares how far back it is compatible, for packages and for
  platform settings (`schema/kplan.yaml`, see the schema's README); kplan chooses a
  platform's toolchain by it ([schema compatibility](concepts/schema-compatibility.md)). Removing
  or renaming attributes, or tightening validation, raises the bound and is announced in the
  schema's changelog as breaking.
- **Engine output:** names of generated resources are treated as stable, because renaming
  resources makes GitOps tools delete and recreate them. Other output changes are listed in the
  changelog; golden files make every change visible in review.
- **Engine API:** `render`, `instantiate` and `renderResources` keep their signatures. The
  functions for custom resource handlers are stable within a handler API version
  (`HANDLER_API_VERSIONS`); a new version is added before an old one is dropped. The schemas of a
  handler are an API for packages; handlers version them like the schema (see above). Names starting with `_` are
  internal and may change at any time.

## Security defaults

Pods meet the "restricted" Pod Security Standard by default:

- **Images that must start as root fail** (containers run as user and group 1000 by default).
  Set the component's `uid`/`gid` to the numeric user of the image; volumes are writable for that
  group. Only if the image must start as root, set `uid = 0`. See
  [security levels](guides/package-authoring.md#security-levels).
- **Applications calling the Kubernetes API need a `SecurityAccess` entry**, which also
  documents the permissions they need.
- `SecretValue` items store their content in Git; use `Secret` (secret store) for
  credentials.
