# Package authoring guide

Task-oriented recipes for application developers. Snippets are taken from
`examples/packages/shop/shop.k`.
Field details are in the [schema reference](https://github.com/kplan-k8s/schema/blob/main/docs/reference.md); what the engine generates
from them is in the [engine reference](../reference/engine.md).

- [Structure of a package](#structure-of-a-package)
- [Run a web service](#run-a-web-service)
- [Expose ports](#expose-ports)
- [Route paths on the gateway](#route-paths-on-the-gateway)
- [Health probes](#health-probes)
- [CPU and memory](#cpu-and-memory)
- [Environment variables](#environment-variables)
- [Configuration files](#configuration-files)
- [Secrets](#secrets)
- [Persistent storage](#persistent-storage)
- [Instance overrides](#instance-overrides)
- [Background workers, jobs and cron jobs](#background-workers-jobs-and-cron-jobs)
- [Databases and other platform services](#databases-and-other-platform-services)
- [Redis and Memcached](#redis-and-memcached)
- [Kubernetes API access](#kubernetes-api-access)
- [Private registries](#private-registries)
- [Availability](#availability)
- [Escape hatches](#escape-hatches)
- [Images and release notes](#images-and-release-notes)
- [Testing a package](#testing-a-package)

## Structure of a package

A package is a directory in `examples/packages/`, as in a
[package library](https://github.com/kplan-k8s/package-template): its `kplan.yaml` (name, version, schema
version) and a KCL file with four parts:

<!-- snippet: examples/packages/shop/shop.k -->
```kcl
schema ShopConfig(schema.InstanceConfig):
    # log level: the shop's own values
    logLevel: "debug" | "info" | "warn" = "info"
    # a new volume of the default size unless the instance binds another one
    persistence?: {str: schema.PersistenceVolumeTypes} = { uploads = schema.VolumeRequest {} }
```

1. A **config schema** listing what instances may change (with defaults). `schema.InstanceConfig`
   already lets instances bind storage, set the volume group and probe timing and override
   criticality and sizing (see [instance overrides](#instance-overrides)); add the application's own settings.
2. The **metadata** at the top level of the module, `metadata = schema.Metadata {...}`: name,
   owner and `contact`, description, the images with their release notes (`images`, see
   [images and release notes](#images-and-release-notes)), the storage requirements (`persistence`, see
   [persistent storage](#persistent-storage)) and the custom
   resource handlers the package was developed with. The `application` uses it
   (`metadata = metadata`). At the top level, it is known without an instance configuration:
   `kplan describe` shows it to service owners before they configure an instance, with the
   config schema.
3. An **`application` lambda** returning a `schema.Application`.
4. A **`pkg` lambda** calling `engine.render(application(config), settings, config)`. `render`
   stores the instance configuration in `metadata.config`; the package need not set it itself.

Comments above the config schema and its attributes are what `kplan describe` shows as the
package's configuration: write them for the service owner.

Type a setting with a fixed set of values as a union of them rather than `str`, like `logLevel`
above: `describe` shows the values, and KCL rejects others when the instance is rendered.

Inside lambdas, a statement may not start with `schema.`; KCL parses it as a schema
declaration. Assign to a variable instead (`_app = schema.Application {...}` and then `_app`).

## Run a web service

A `ComponentService` with one `ServiceUnit` is the minimal web application; see
`examples/packages/hello/hello.k`. Component and unit names are lowercase DNS labels (`web`, `api-v2`).

## Expose ports

```kcl
ports = {
    http = { port = 8080 }                                        # Service :80 + HTTPRoute "/"
    metrics = { port = 9090, protocol = "tcp", expose = "no" }    # Service :9090, no route
    smtp = { port = 2525, protocol = "tcp", expose = "direct", svcPort = 25, dnsSuffix = "mail" }  # LoadBalancer
    debug = { port = 5005, protocol = "tcp", expose = "hidden" }  # no Service
}
```

- `expose`: `ingress` (default) adds an HTTPRoute for `http`/`https` ports, `no` creates only a
  ClusterIP Service, `direct` a LoadBalancer, `hidden` nothing.
- Service ports default to 80 for `http`, 443 for `https`, otherwise the container port; set
  `svcPort` to change it.
- `dnsSuffix` moves a port into its own Service `<instance>-<suffix>`; the platform's DNS
  annotation then publishes `<instance>-<suffix>.<domain>`. Direct ports without one get the
  instance's own name, `<instance>.<domain>`, if the application publishes no `http`/`https`
  port on the gateway (its HTTP routes use that name) and no other unit has direct ports
  without a suffix.
- Port names: at most 15 characters, lowercase letters, digits and `-`.

## Route paths on the gateway

Without `ingress`, an `ingress` port gets a catch-all `/` rule. Custom rules:

<!-- snippet: examples/packages/shop/shop.k -->
```kcl
                            http = {
                                port = 8080
                                ingress = {
                                    api = schema.HttpRoute {
                                        prefix = "/api"
                                        backendPrefix = "/"
                                        timeout = 30
                                        headers = [{ action = "set", name = "X-Forwarded-Prefix", value = "/api" }]
                                    }
                                }
                            }
```

`backendPrefix` rewrites the matched prefix, `timeout` is in seconds, `redirectRoot = True`
redirects `/` to `prefix`. The hostname is always `<instance>.<gateway domain>`.

### Avoiding clashes between routes

All HTTPRoutes of an instance share the hostname `<instance>.<gateway domain>`, and every
`ingress` port without an `ingress` section matches `/`. **The package owner is responsible for
keeping host name and path combinations unique**: the gateway accepts overlapping routes but
sends each request to only one backend, so the other components are silently unreachable.

- An application with a single `ingress` port can rely on the default `/`.
- As soon as several components or units expose `ingress` ports, give each of them an `ingress`
  section with its own `HttpRoute.prefix`. At most one of them may keep `/` as catch-all.
- Use `backendPrefix` if the backend expects to be served from `/`, and `redirectRoot` to send
  visitors of `/` to the main component.

```kcl
ui = schema.ServiceUnit {
    ports = { http = { port = 8080 } }                      # catch-all "/"
}
api = schema.ServiceUnit {
    ports = { http = { port = 8081, ingress = {
        api = schema.HttpRoute { prefix = "/api", backendPrefix = "/" }
    } } }
}
```

## Health probes

<!-- snippet: examples/packages/shop/shop.k -->
```kcl
                        health = {
                            startup = { http = { path = "/healthz", port = "http" }, budget = 120 }
                            readiness = { http = { path = "/ready", port = "http" } }
                            liveness = { socket = "http" }
                        }
```

- Each probe sets exactly one of `http`, `socket` or `command`.
- `http = "/path"` is shorthand when the unit has a single port.
- `budget` is the startup time in seconds. Timing of the other probes comes from the platform.
- `http` and `socket` need ports, so they only work on a `ServiceUnit`.

Applications without a health endpoint often log every request, so an `http` probe on `/`
fills their log. Prefer `socket` there: it only checks that the port accepts connections and
leaves no log line. Where an HTTP probe is needed, the instance's `probeTiming = "relaxed"`
makes the lines rarer; mention it in the package's description, the service owner decides.
A liveness probe only restarts the container; leave it out unless the application can hang
while its process keeps running.

## CPU and memory

```kcl
sizing = { memory = "medium", speed = "normal" }
```

`memory` (tiny…xlarge, default small) and `speed` (economic…power, default economic) select
classes; the platform defines the numbers. Without
`sizing`, no requests or limits are set. For exact values use
`memory = "advanced"`/`speed = "advanced"` with
`advancedDict = { requests = { cpu, memory }, limits = { cpu, memory } }`.

## Environment variables

```kcl
env = {
    LOG_LEVEL = { value = "info" }                              # literal
    PUBLIC_URL = { resolve = { code = "url" } }                 # https://<instance>.<domain>
    WEB_URL = { resolve = { code = "component-url", param = "web" } }      # http://<Service of web>
    CACHE_HOST = { resolve = { code = "incluster", param = "cache" } }     # <instance>-cache
    FEATURES = { ref = "features" }                             # from data item "features"
}
```

Resolve codes are listed in the [engine reference](../reference/engine.md#resolve-codes). `TZ`
is always set by the platform.

## Configuration files

<!-- snippet: examples/packages/shop/shop.k -->
```kcl
            settings = schema.Configuration { value = "log_level = \"${config.logLevel}\"", key = "shop.toml", volume = "settings" }
```

and in the unit:

<!-- snippet: examples/packages/shop/shop.k -->
```kcl
                            settings = { mountPath = "/etc/shop", readOnly = True }
```

Items with `volume` get their own ConfigMap (`shop-settings`) and pod volume; a storage key of the
volume name (or of an item's data name) mounts all items of the volume. Items without `volume`
share the instance ConfigMap, but each mounted item gets a pod volume of its own that holds only
its file. The file name in the mount is `key` (default: the data name).

Pod volumes are named after their `volume`, or after the data item with '_' replaced by '-'
(`my_data` → `my-data`). Rendering fails if two items lead to the same pod volume name, or to one
that is not a valid Kubernetes name: rename the item or set `volume`.

## Secrets

| Use | Item |
|-----|------|
| Secret lives in the platform's secret store (recommended) | `schema.Secret { env = "API_KEY" }`: ExternalSecret reading `/<instance>/<name>` |
| Secret is created by someone else | `schema.SecretReference { name = "existing", key = "password", env = "PW" }` |
| Non-sensitive or test values | `schema.SecretValue { value = "<base64>" }`: the value is stored in Git |
| TLS certificate for the instance's host name | `schema.Certificate {}`: issued by the platform, see below |

`Secret` items share one Kubernetes Secret per `name` (default: the instance name). All items of
one Secret must use the same `provider`; otherwise rendering fails, because two ExternalSecrets
cannot own the same Secret. To mount a `Secret` or `SecretReference`, set `volume`; the items of
one volume become its files, e.g. the keys of a certificate Secret created elsewhere:

```kcl
data = {
    "tls.crt" = schema.SecretReference { name = _instance_config.tlsSecret, volume = "tls" }
    "tls.key" = schema.SecretReference { name = _instance_config.tlsSecret, volume = "tls" }
}
storage = { tls = { mountPath = "/etc/app/tls", readOnly = True } }
```

### Certificates

Protocols the gateway does not terminate, e.g. IMAP or MQTT on `direct` ports, need a certificate
in the application. A `Certificate` item asks the platform for one; the engine creates a
cert-manager Certificate `<instance>-<data name>` with the issuer of the platform settings
(`certificates`) and mounts its Secret read-only: `tls.crt`, `tls.key` and, if the issuer
provides it, `ca.crt`.

```kcl
ports = { imaps = { port = 993, protocol = "tcp", expose = "direct", dnsSuffix = "mail" } }
storage = { tls = { mountPath = "/etc/app/tls" } }
...
data = { tls = schema.Certificate { dnsSuffix = "mail" } }
```

The certificate names the host name of the direct ports with the item's `dnsSuffix`
(`<instance>-mail.<domain>`), without it the instance's host name. Renewals replace the files in
place: an application that reads them only at start needs a reload or restart. Rendering fails on
platforms without `certificates`.

## Persistent storage

The package declares *what* it needs; the instance decides *where* it lives:

```kcl
# package: the requirements in its metadata, mounted by units
metadata = schema.Metadata {
    ...
    persistence = { uploads = schema.PersistenceSpecs { pattern = "objects", size = "10Gi", minSize = "1Gi" } }
}
storage = { uploads = { mountPath = "/data" } }

# instance
persistence = { uploads = schema.VolumeRequest { size = "50Gi" } }
```

The engine adds a `Persistence` data item for every binding in `InstanceConfig.persistence`.
Rendering fails if the instance binds a name the package does not declare, leaves a requirement
unbound that is not `optional`, or requests less than `minSize`. Units do not mount optional
requirements the instance leaves unbound. Do not add requirements to `data` yourself; use
`Persistence` items in `data` only for volumes the package defines, e.g. a `VolumeEmpty` for
temporary files. `subpath` on a requirement tells the instance owner which path must exist on
the volume.

| Volume | Result |
|--------|--------|
| `VolumeRequest` | new PVC; storage class from the platform for `pattern` |
| `VolumeExisting { claim }` | existing PVC; Deployments switch to `Recreate` |
| `VolumeRemote { type = "nfs", server, path }` | NFS volume |
| `VolumeEmpty { maxSize }` | `emptyDir` |
| `VolumeSubpath { parent, path }` | sub directory of another Persistence item |

Rendering fails if no size is known for a `VolumeRequest`.

### Sets of volumes

Some applications use any number of volumes of one kind, e.g. the libraries of a media server.
Declare the requirement `multiple`; the instance binds a `VolumeSet`, and units mount each of
its volumes at "<mountPath>/<volume name>" (see `examples/packages/media/media.k`):

```kcl
# package: in its metadata
persistence = { music = schema.PersistenceSpecs { pattern = "import", multiple = True, optional = True } }
storage = { music = { mountPath = "/media/music", readOnly = True } }

# instance: mounted at /media/music/jazz and /media/music/classic
persistence = {
    music = schema.VolumeSet {
        volumes = {
            jazz = schema.VolumeRemote { type = "nfs", server = "nas.example.com", path = "/export/jazz" }
            classic = schema.VolumeExisting { claim = "media-classic" }
        }
    }
}
```

A set holds `VolumeExisting`, `VolumeRemote` and `VolumeAdvanced` volumes (e.g. a CSI driver
for SMB); the pod volumes are named "<requirement>-<volume name>". A set that is not `optional`
needs at least one volume; `size`, `minSize` and the storage entry's `subpath` do not apply. If
all media sit on one share, an ordinary requirement mounted at the base directory is simpler.

## Instance overrides

Besides storage, `schema.InstanceConfig` lets the instance owner adapt operational settings
without changes to the package:

```kcl
config = MyConfig {
    volumeGid = 1000                                    # group owning mounted volumes
    criticality = { web = "low" }                       # per service or worker component
    sizing = { web = { web = { memory = "large" } } }   # per component and unit
    probeTiming = "relaxed"                             # timing profile of all probes
}
```

Sizing attributes set by the instance replace those of the unit; the others are kept. Rendering
fails for names that are not components (criticality: services and workers) or units with
sizing (not init units). Engine-managed components (Redis, Memcached) can be overridden by their
key in `services`.

## Background workers, jobs and cron jobs

<!-- snippet: examples/packages/shop/shop.k -->
```kcl
            cleanup = schema.ComponentTask {
                schedule = "30 2 * * *"
                units = {
                    cleanup = schema.ExecutableUnit {
                        image = metadata.images.worker
                        args = ["cleanup", "--older-than=30d"]
                    }
                }
            }
```

`ComponentWorker` runs continuously without ports. `ComponentTask` without `schedule` is a Job.
Schedules use five cron fields or macros such as `@daily`.

A Job that has to run with every deployment, such as database migrations, sets `runOnDeploy`:

<!-- snippet: examples/packages/shop/shop.k -->
```kcl
            migrate = schema.ComponentTask {
                runOnDeploy = True
                units = {
                    migrate = schema.ExecutableUnit {
                        image = metadata.images.worker
                        args = ["migrate"]
                    }
                }
            }
```

The engine makes it an Argo CD Sync hook: each sync deletes the previous run and starts the Job
again, so a new image tag runs the migrations of the new version (a plain Job fails on syncs
that change it). The hook runs alongside the other resources, not before them (the database may not
exist yet before the first sync): the application has to wait for the migrations or tolerate
them, e.g. by retrying until the schema is there. Migrations must be safe to run again;
the Job also runs on syncs without a new version.

The sync waits for the Job, so it always ends: 600 seconds after its start (also if its pod never
starts), or after 3 failed attempts; then the sync fails. Each attempt has its own pod, which stays with its logs until the next sync. A
longer migration sets `timeout = 3600` (seconds). Other tasks run without a limit unless they set
`timeout`; for a CronJob it applies to each run, so that a stuck run does not hold up the next
ones (`concurrencyPolicy: Forbid`).

## Databases and other platform services

<!-- snippet: examples/packages/shop/shop.k -->
```kcl
            db = schema.Database {
                type = "postgresql"
                env = { DB_HOST = "server", DB_PORT = "port", DB_NAME = "database", DB_USER = "username", DB_PASSWORD = "password" }
                component = ["web", "worker", "cleanup"]
            }
```

`env` maps variable names to values the platform knows. Credentials are fetched from the secret
store (`/<instance>/dbUser`, `/<instance>/dbPassword` by default). The same pattern applies to
`EMailSettings`, `LDAPSettings` and `AuthenticationSettings`; see the
[engine reference](../reference/engine.md#managed-services) for the available values.

A database that needs extensions names them; the engine connects to a server of the platform that
provides them all, and rendering fails if there is none:

```kcl
db = schema.Database { type = "postgresql", extensions = ["vector"], env = { … } }
```

## Login at the gateway

An application without a login of its own can leave it to the gateway in front of it:

```kcl
services = {
    login = schema.AuthenticationSettings { upfront = True }
}
```

Instances that set `requireLogin = True` are protected: users log in through the platform's
identity provider before their requests reach the application. Other instances are public. The
identity provider's client has the instance name as id (`clientId` sets another); the instance
owner stores its secret as `clientSecret`. The platform needs a handler for `GatewayAuthentication`
([custom resource handlers](custom-resource-handlers.md#gatewayauthentication)).

## Redis and Memcached

```kcl
cache = schema.Redis { env = { REDIS_URL = "url" } }
```

The engine deploys the service as an extra component (Deployment + Service, image from the
platform) and points the variables at the generated Service. It runs without authentication: the
codes `username` and `password` are left out.

## Kubernetes API access

<!-- snippet: examples/packages/shop/shop.k -->
```kcl
            access = schema.SecurityAccess {
                resources = ["configmaps"]
                actions = ["get", "list", "watch"]
            }
```

Creates a Role and RoleBinding for the instance's service account; `namespaced = False` creates
cluster-scoped ones. Also causes the service account token to be mounted into the pods.

## Custom resources

Resources the engine does not generate, e.g. monitors or alerting rules of an operator. The
platform's [handlers](custom-resource-handlers.md) provide a schema per kind in the module
`crs` (`import crs`, dependency `crs` in `kcl.mod`; kplan adds it to a `kcl.mod` it writes),
which kplan generates from the platform's handlers when it renders (`kplan run`, `render`):

<!-- snippet: examples/packages/shop/shop.k -->
```kcl
            metrics = crs.ServiceMonitor { component = "web", port = "metrics" }
```

The schema checks the attributes when the package compiles; the handler checks references into
the application (here the component and port) and renders the resource, e.g. finds the Service
of the port. The engine sets `metadata` as for its own resources: name `<instance>-<key>` (here
`shop-metrics`), the instance's namespace, the common labels and annotations. All schemas have
`labels` and `annotations` to add to them, e.g. the label an operator selects on or an Argo CD
sync wave, and `name` for a fixed name; it then collides when several instances share a
namespace.

A package using the schema of a handler compiles only where `crs` has it, and rendering fails on
platforms that do not use the handler for the kind. Name the handlers the package was developed
with in the metadata, so that instance owners know what to ask their platform operator for; the
engine shows them in that error but does not check them:

<!-- snippet: examples/packages/shop/shop.k -->
```kcl
    customResourceHandlers = {
        monitoring = { version = "0.0.1", url = "https://example.com/kplan/handlers/monitoring" }
    }
```

### Plain form (expert feature)

For kinds without handler, `schema.CustomResourceExpert` takes the resource as raw values: `spec`,
and in `advancedDict` other top-level fields such as `data`:

<!-- snippet: examples/packages/shop/shop.k -->
```kcl
            alerts = schema.CustomResourceExpert {
                apiVersion = "monitoring.coreos.com/v1"
                kind = "PrometheusRule"
                labels = { release = "prometheus" }
```

Nothing checks `spec` before the cluster does, and it cannot refer to generated names that
depend on the instance, such as Service names. If the platform has a handler for the kind, the
handler renders the resource, with its attributes in `spec`; `advancedDict` is then ignored.
Prefer the handler's schema wherever the platforms have the handler.

Only namespaced resources are supported. RBAC, NetworkPolicy and cluster-scoped kinds are
rejected; use `security` for permissions.

## Security levels

Pods meet the "restricted"
[Pod Security Standard](https://kubernetes.io/docs/concepts/security/pod-security-standards/)
by default: they run as user and group 1000 (`uid`/`gid` of the component) without privilege
escalation, with all capabilities dropped and the runtime's default seccomp profile. Many images
built for docker-compose start as root or declare a non-numeric `USER`; started as a non-root
user they may lack permissions on their files.

The level a component needs follows from its settings, there is no explicit level:

| Setting | Level |
|---------|-------|
| default, any `uid` but 0, capability NET_BIND_SERVICE | `restricted` |
| `uid = 0`, capabilities of the "baseline" standard (CHOWN, SETUID, ...) | `baseline` |
| other capabilities (NET_ADMIN, SYS_PTRACE, ...); requires `uid = 0` | `privileged` |

The platform limits the level per namespace; rendering fails if a component exceeds it. Work
through these steps in order and stop at the first one that works:

1. **Set the numeric user of the image** with `uid`/`gid` if it is not 1000. Most images that
   start as root only use it to switch to their own user, so they also run when started as that
   user directly. The pods remain "restricted". Volumes are writable for the component's `gid`
   (pod `fsGroup`); an instance whose storage needs another group sets `volumeGid`:

<!-- snippet: examples/apps/example/main.k -->
```kcl
_config = pkg.ConfigReitti {
    volumeGid = 1000
```

2. **Use a rootless variant of the image**, if one exists (e.g. `nginxinc/nginx-unprivileged`).
   Set `readOnlyRootFilesystem = True` on units that do not write to their image (mount a
   `VolumeEmpty` for paths that must stay writable).
3. **Run as root** (`uid = 0`, level "baseline") if the image must start as root. Containers
   then keep the runtime's default capabilities.

<!-- snippet: examples/packages/example/example.k -->
```kcl
                uid = 0
                gid = 0
```

### Capabilities

Request Linux capabilities with a `SecurityCapabilities` entry in `security`; `component` and
`unit` limit them to some components and units (default: all), so that sidecars keep dropping all
capabilities:

```kcl
security = {
    lowports = schema.SecurityCapabilities { capabilities = ["NET_BIND_SERVICE"], component = ["web"], unit = ["proxy"] }
}
```

A component requires the level of the capabilities of any of its units.

NET_BIND_SERVICE (ports below 1024) keeps the pods "restricted". Capabilities beyond those of the
"baseline" standard, such as NET_ADMIN, need level "privileged" and `uid = 0`. Expect platforms to allow "privileged" in a few namespaces only.

`advancedDict` remains available for anything else. If used to replace a `securityContext`, checks are disabled;
prefer the attributes above.

## Private registries

<!-- snippet: examples/packages/shop/shop.k -->
```kcl
        api = { repository = "registry.example.com/shop/api", tag = "2.3.1", secret = "registry-pull" }
```

`secret` names an existing pull secret in the namespace; it becomes `imagePullSecrets`.

## Availability

`criticality = "high"` gives 2 replicas, `"critical"` 3, both with a required pod anti-affinity
per node. `rolling = False` switches to the `Recreate` strategy.

## Escape hatches

When the schema lacks a setting, `advancedDict` merges raw, unchecked fields into the generated object:

| Where | Merged into |
|-------|-------------|
| component | pod spec (e.g. `priorityClassName`; a `securityContext` to replace the generated one) |
| unit | container (e.g. `lifecycle`; a `securityContext` to replace the generated one) |
| `Sizing` with `advanced` | resources |
| `VolumeAdvanced` | pod volume |
| `SecurityAccess.advancedList` | RBAC rules |
| `Application.advancedList` | deprecated: extra resources, emitted unchanged; use [custom resources](#custom-resources) |

Escape hatches are not validated. If you need one often, propose a schema extension.

## Images and release notes

Declare the images the package deploys in `metadata.images`, by name, and let the units take
them from there (`image = metadata.images.mosquitto`): each image and its tag are in one place,
where Renovate updates the tag, and `kplan describe` lists them. An image may name the
release notes of the application for the version it has:

<!-- snippet: examples/packages/mosquitto/mosquitto.k -->
```kcl
    images = {
        mosquitto = {
            repository = "eclipse-mosquitto"
            tag = "2.1.4-alpine"
            # the release notes of the Mosquitto version the image has
            releaseNotes = "https://github.com/eclipse-mosquitto/mosquitto/releases/tag/v{version}"
        }
    }
```

`{version}` stands for the version in the tag: its number, without a prefix of letters ("v",
"release-") and a suffix after '-', '_' or '+' (`v2.0.22-alpine` is 2.0.22); `{tag}` for the tag
as it is. `kplan describe` and the lock workflow's pull requests show the links. The URL must be `http://` or `https://`, without spaces,
quotes or angle brackets.

An image used by several units, or by a package with several images, is one entry each; an image
that has to have the same tag as another can take it from there (`tag =
metadata.images.reitti.tag`, see `examples/packages/example/example.k`).

## Testing a package

In a [package library](https://github.com/kplan-k8s/package-template), tests are `*_test.k` files in the
package's directory; they see its names (`application`, `metadata`, its config schema) and are
not published. `kplan package-test apps/<instance>` runs them with `kcl test`, against the
modules of a test instance of the package (`make check` does so for every package with tests):

```kcl
test_default_greeting = lambda {
    _app = application(HelloConfig {})
    assert _app.components.hello.units.hello.env.GREETING.value == "Hello", "the default greeting"
}
```

In this repository, keep `application` separate from `pkg`, then test the model with the engine's
`renderResources` and the consistency checker in `tests/helpers.k`. `engine.instantiate` adds
the instance configuration as `render` does; the storage requirements are in the application's
metadata already:

```kcl
test_shop_example = lambda {
    _config = shop.ShopConfig {}
    _rs = render(engine.instantiate(shop.application(_config), _config))
    assertConsistent(_rs)
}
```

Add an instance to `examples/apps/` and run `make golden-update` to record its output for review.

## Schema versions of packages

Each package of a library has its own schema version, in its `kplan.yaml`: the one it is written
for. A platform renders it with the newest of its toolchains whose schema is compatible with it
(see [schema compatibility](../concepts/schema-compatibility.md)), so a new schema version needs no
change to the packages. Raise a package's schema version when it needs something newer, and
publish a new version of it.

When a schema release breaks compatibility, adapt one package after the other: raise its schema
version, make it work, publish a new version of it. Platforms keep a toolchain for the older
schema while instances need it. Instances of a package that is not adapted yet need a platform
with such a toolchain.
In a repository where other instances move on, give them a platform of their own, in their
`kplan.yaml` next to the package ([overlays](https://github.com/kplan-k8s/cli#application-spec-kplanyaml)):

```yaml
# apps/broker/kplan.yaml: a platform for the old schema; the others use the one of apps/kplan.yaml
apiVersion: kplan.io/v1alpha1
kind: KPlan
spec:
  package: { type: oci, url: oci.example.com/packages/messaging/mosquitto, version: 2.1.4 }
  platform: { type: oci, url: oci.example.com/platform, version: 1.9.0 }
```

The same holds for the library's own test instances while a package is being adapted.
