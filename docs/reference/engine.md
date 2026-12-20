# Engine reference

What the reference engine (`engine/`) generates from an `Application` and `PlatformSettings`.
Attribute types and defaults are in the [schema reference](https://github.com/kplan-k8s/schema/blob/main/docs/reference.md). Behaviour
described here is covered by the tests in `tests/`.

## Public API

| Name | Signature | Purpose |
|------|-----------|---------|
| `render` | `(app: schema.Application, settings: PlatformSettings, instance_config: any) -> str` | Sets `metadata.config` (if given), applies the instance configuration (storage bindings, `volumeGid`, probe timing, criticality and sizing overrides, see [`InstanceConfig`](https://github.com/kplan-k8s/schema/blob/main/docs/reference.md#instanceconfig)), renders all resources and emits them as YAML stream (`manifests.yaml_stream`). Use it as the last expression of an instance. |
| `instantiate` | `(app, instance_config) -> schema.Application` | Sets `metadata.config` (if given) as `render` does; use it in tests together with `renderResources`. |
| `renderResources` | `(app, settings) -> [any]` | Returns the list of resources without emitting them; use it in tests. Checks that storage keys of units reference a data item, a volume of one or a storage requirement. |

| `instanceName` | `() -> str` | Instance name override from option `instanceName` or `ARGOCD_APP_NAME` (empty if unset). |
| `InstanceData` | schema | Resolved instance identity (name, namespace, stage, labels). |
| `RESOLVE_CODES` | `[str]` | Supported `ValueResolver.code` values. |

Custom resource handlers call the [engine API](../guides/custom-resource-handlers.md#engine-api)
(`resourceName`, `selectorLabels`, `serviceName`, …; handler API version 1).

### Render-time options

| Option (`kcl run -D key=value`) | Environment fallback | Default |
|---------------------------------|----------------------|---------|
| `instanceName` | `ARGOCD_APP_NAME` | `metadata.name` or `<metadata.name>-<metadata.suffix>` |
| `instanceNamespace` | `ARGOCD_APP_NAMESPACE` | `settings.defaultNamespace` |
| `instanceStage` | — | `settings.stage` |

The environment fallbacks are set by Argo CD.
Elsewhere, e.g. `kplan run` or the check render of a lock workflow on GitHub or Gitea, they are
unset: names and namespace then come from the defaults, which may differ from the deployed ones.

## Generated resources

Resources are emitted in this order:

| # | Kind | API version | When |
|---|------|-------------|------|
| 1 | ServiceAccount | v1 | the application has components |
| 2 | Role / ClusterRole | rbac.authorization.k8s.io/v1 | per `security` entry of type `SecurityAccess` |
| 3 | RoleBinding / ClusterRoleBinding | rbac.authorization.k8s.io/v1 | same |
| 4 | ConfigMap | v1 | `Configuration` data items |
| 5 | Secret | v1 | `SecretValue` data items |
| 6 | ExternalSecret | external-secrets.io/v1 | `Secret` data items, and credentials of database/Redis/LDAP/mail/OIDC services |
| 7 | Certificate | cert-manager.io/v1 | `Certificate` data items |
| 8 | PersistentVolumeClaim | v1 | `Persistence` items with `VolumeRequest` |
| 9 | any | from the package or handler | `Application.customResources` (by the platform's [handler](../guides/custom-resource-handlers.md) for the kind, else generically), then the deprecated `Application.advancedList` (unchanged) |
| 10 | Service | v1 | ports of service units with `expose` ≠ `hidden` |
| 11 | HTTPRoute | gateway.networking.k8s.io/v1 | `http`/`https` ports with `expose = "ingress"` |
| 12 | DaemonSet | apps/v1 | `ComponentDaemon` |
| 13 | StatefulSet | apps/v1 | `ComponentService`/`ComponentWorker` with `stateful` |
| 14 | Deployment | apps/v1 | `ComponentService`/`ComponentWorker`, Redis, Memcached, NetTool (worker mode) |
| 15 | CronJob | batch/v1 | `ComponentTask` with `schedule` |
| 16 | Job | batch/v1 | `ComponentTask` without `schedule` |

## Naming

`<i>` is the instance name.

| Resource | Rule |
|----------|------|
| ServiceAccount | `<i>` |
| Workload | `<i>` if there is one component (managed services count) or the component is named like the instance; otherwise `<i>-<component>` |
| Role, bindings | `<i>` for the entry named `access`, otherwise `<i>-<entry>` |
| ConfigMap | `<i>`; items with `volume` go to `<name or i>-<volume>`; an explicit `name` is used as given (plus `-<volume>`) |
| Secret, ExternalSecret target | `name` of the item, default `<i>`; with several secret providers the ExternalSecret is `<target>-<provider>` |
| Certificate and its Secret | `<i>-<data name>` (`_` → `-`) |
| PVC | `VolumeRequest.name`; else `<i>` if exactly one Persistence item uses `VolumeRequest`, `VolumeExisting` or `VolumeRemote` (volumes of a `VolumeSet` do not count); else `<i>-<suffix>` or `<i>-<data name>` |
| Pod volume | `volume` of the item; else the data name with `_` → `-`. A mounted Configuration item without `volume` gets a volume of its own, holding only its key |
| Pod volume of a `VolumeSet` volume | `<requirement>-<volume name>`, mounted at `<mountPath>/<volume name>` |
| HTTPRoute | as workload |
| Custom resource | `CustomResourceExpert.name`, else `<i>-<key>` |

Service names have two parts, a base and a suffix:

- **Base:** if the application has several service/daemon components and this component is not
  named like the instance, the base is `<i>-<component>`, or `<i>-<component>-<unit>` when unit
  and component names differ. Otherwise it is `<i>` if the component has one service unit, else
  `<i>-<unit>`.
- **Suffix:** ports are grouped into one Service per `dnsSuffix` and type (ClusterIP for
  `ingress`/`no`, LoadBalancer for `direct`). The suffix is `-<dnsSuffix>` if set. Otherwise it
  is empty when the group contains an `ingress` port or the unit has a single port, and
  `-<port names joined by '-'>` in all remaining cases.

Generated Service names longer than 63 characters are rejected.

`Port.sessionAffinity = "ClientIP"` sets `sessionAffinity: ClientIP` on the port's Service
(Kubernetes' default timeout, 3 hours). The ports of one Service must agree; give ports with
different values their own `dnsSuffix`. Traffic through the gateway (`ingress` ports) usually bypasses the Service and its
affinity.

## Labels and annotations

| Label | Value | On |
|-------|-------|----|
| `app` | instance name | all; selector |
| `app.kubernetes.io/name` | `metadata.name` | all; selector |
| `app.kubernetes.io/instance` | instance name | all; selector |
| `<vendorLabel>/environment` | stage | all; selector |
| `app.kubernetes.io/component` | component name | workloads, pods, Services of apps with more than one component; selector |
| `app.kubernetes.io/version` | image tag of the component's first unit | workloads and pods |
| `<vendorLabel>/intended_stage` | `metadata.intendedStage` | all |
| platform `commonLabels` | | all |
| `<vendorLabel>/jobs` | instance name | CronJob pods |

| Annotation | On |
|------------|----|
| platform `commonAnnotations` | all |
| `kplan.io/config` | workloads, if `render` received an instance config |
| `<keyLBAllocation>` | LoadBalancer Services with `lbAllocation` |
| `<keyDNSAllocation>` | Services with `dnsSuffix` (`<instance>-<suffix>.<domain>`); the LoadBalancer Service of direct ports without one (`<instance>.<domain>`), if it is the application's only one and the application has no `http`/`https` port on the gateway |
| `argocd.argoproj.io/hook: Sync`, `argocd.argoproj.io/hook-delete-policy: BeforeHookCreation` | Jobs with `runOnDeploy` |

## Pods and containers

Every pod gets `serviceAccountName: <i>`, `dnsPolicy: ClusterFirst` and
`enableServiceLinks: false` (no `<SERVICE>_PORT` variables of other Services; use resolve codes). `automountServiceAccountToken` is `true` only if the application has a
`SecurityAccess` entry. Every container gets `imagePullPolicy: IfNotPresent` and `TZ` from
`settings.timezone`. Package values for `TZ` are ignored.

Security contexts follow the component's `uid` (see
[compatibility](../compatibility.md#security-defaults)):

| `uid` | Pod `securityContext` | Container `securityContext` |
|-------|-----------------------|-----------------------------|
| not 0 (default 1000) | `runAsNonRoot: true`, `runAsUser`/`runAsGroup` from `uid`/`gid`, `fsGroup` from `gid`, `seccompProfile: RuntimeDefault` | `allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]`, `capabilities.add` from the `SecurityCapabilities` that select the unit |
| 0 | `runAsUser: 0`, `runAsGroup` from `gid`, `seccompProfile: RuntimeDefault` | `capabilities.add` from `SecurityCapabilities`, if any |

`InstanceConfig.volumeGid` replaces the `fsGroup` of every pod (`fsGroupChangePolicy:
OnRootMismatch`), `readOnlyRootFilesystem` of a unit into the container's.
A `securityContext` in `advancedDict` replaces the generated one.

The required Pod Security Standard level of a component is the highest of: "baseline" for
`uid = 0` or a NetTool sidecar (which runs as root in its own container), and the level of the
capabilities of its units ("restricted" for NET_BIND_SERVICE, "baseline" for those of the baseline standard,
else "privileged"). It must not exceed the limit for the instance's namespace: the first entry of
`settings.security.namespaces` whose pattern matches the whole namespace, else
`settings.security.level`.

| Setting | Source |
|---------|--------|
| replicas | `criticality`: low/normal 1, high 2, critical 3 |
| pod anti-affinity (required, per hostname) | `criticality` high or critical (not for daemons) |
| strategy | `Recreate` if `rolling = False` or any `VolumeExisting` is used, else `RollingUpdate` |
| `revisionHistoryLimit` | platform |
| `imagePullSecrets` | `image.secret` of the component's units: a name only; the secret must exist in the namespace |
| resources | `sizing` through `sizingCPU`/`sizingRAM` |
| probes | readiness and liveness: `periodSeconds`/`timeoutSeconds`/`failureThreshold`/`initialDelaySeconds` from `settings.probes.normal`, overridden attribute by attribute by `settings.probes[probeTiming]` of the instance configuration if the platform has that profile; liveness `periodSeconds` is `livenessInterval`, else `interval`. Startup probes run every second with `failureThreshold = budget`, 2 s initial delay and the timeout of `settings.probes.normal` |
| Job pods | `restartPolicy: OnFailure` |
| Job with `runOnDeploy` | an Argo CD Sync hook: runs on every sync, the previous run deleted before; `activeDeadlineSeconds` from `timeout` (default 600), `backoffLimit: 2`, pods `restartPolicy: Never` |
| Job or CronJob with `timeout` | `activeDeadlineSeconds` (CronJob: in `jobTemplate`) |
| CronJob | `concurrencyPolicy: Forbid`, history limits 3/1 |

## Resolve codes

Used in `env = { X = { resolve = { code = ..., param = ..., format = ... } } }`.

| Code | `param` | Result |
|------|---------|--------|
| `url` | path to append | `https://<i>.<domain><param>` |
| `fqdn` | host suffix | `<i>[-<param>].<domain>` |
| `incluster` | host suffix | `<i>[-<param>]` |
| `component-url` | `<component>` (its only http/https port) or `<component>.<port>` | URL of a component's http/https port, e.g. `http://<i>-<component>`: the Service's name, the port's scheme, the Service port if not the scheme's default |
| `domain` | number of leading labels to drop (default 1) | domain part of `<i>.<domain>` |
| `port` | port name (default: first port) | container port number (ServiceUnit only) |
| `net-range` | `hosts` or `services` | CIDR from the platform |
| `tz` | — | platform time zone |
| `name` | — | instance name |
| `namespace` | — | namespace |
| `clusterDomain` | — | cluster DNS domain |
| `defaultSenderDomain` | — | platform mail sender domain |

`format` is applied with Python-style `{}` placeholders; a nested `value` resolver fills a second
placeholder. `<domain>` is the gateway domain of the stage (falling back to the `eval` gateway).

## Managed services

| Service | env values | Credentials (ExternalSecret keys) |
|---------|------------|-----------------------------------|
| `Database` | `server`, `port`, `server:port` (platform `databases[type]`; of several, the first with all `extensions`), `database` (default `<i>` with `_`), `type`, `username`, `password`, `url` | `dbUser`, `dbPassword`, `dbURL` |
| `Redis` | `server`, `port` (6379), `url` (`redis://<host>:6379`); `username`, `password` are left out (no authentication) | — |
| `Memcached` | `server`, `port` (11211), `memory`, `connections` | — |
| `LDAPSettings` | `host`, `port`, `url` (`ldap(s)://host:port/`), `tls`, `username`, `password` | `ldapUser`, `ldapPassword` (platform credentials as default) |
| `EMailSettings` | `server`/`host`, `port`, `sender`, `sender_email`, `sender_name`, `sender_domain`, `sender_username`, `username`/`password` (only if the platform defines credentials) | `smtpUser`, `smtpPassword` |
| `AuthenticationSettings` | `issuer`, `scopes` (separated by `,`), `scopes_space` (by spaces), `clientId`, `clientSecret` | `clientId`, `clientSecret` |
| `NetTool` | — | — |

Redis, Memcached and NetTool are deployed as additional components named after their key in
`services`; NetTool with `component` is added as sidecar container instead.

`issuer` of `AuthenticationSettings`: its own `issuer`, else the platform's `authentication.issuer`
with `{applicationId}` replaced by `applicationId` (default: the instance name), else
`authentication.issuerBase` followed by it.

`AuthenticationSettings` with `upfront` (no `env`): only if the instance sets `requireLogin`, the
engine adds a `GatewayAuthentication` custom resource, keyed by the service's name, for the
platform's handler of `kplan.io/v1alpha1/GatewayAuthentication`: issuer, endpoints, scopes, the
client id (`clientId`, default: the application id) and the name of the client secret in the
store (`clientSecret`), which the handler fetches. Without `requireLogin` the application is
public.

## Schema fields this engine does not use

The schema is shared by all engines; this engine accepts but ignores the following fields.
Setting them has no effect on the output.

| Field | Note |
|-------|------|
| `DataResource.path` | for Configuration / SecretValue items |
| `PersistenceSpecs.subpath` | information for the instance owner |
| `Redis.layout`, `stateful`, `secure`, `compatibility` | always a single, non-persistent instance |
| `LDAPSettings.baseDN`, `templateBindUser`, `templateBindPassword` | not available as env value |
| `NetTool.env` | |
| `TLS.start`, `TLS.checkCert` | |
| `GrpcRoute`, `TcpRoute`, `UdpRoute` | only `HttpRoute` rules are generated |
| `SecurityNetwork` | no NetworkPolicies are generated |
| `VolumeConfigmap`, `VolumeSecret` | not part of `DataTypes` |
| `InstanceConfig.owner`, `contact`, `stage` | not used |
| `Metadata.owner`, `category`, `description`, `developmentStatus`, `tags` | informational |
| `Application.advancedDict` | use `Application.customResources` for extra resources |

## Errors raised by the engine

| Message starts with | Cause |
|---------------------|-------|
| `platform settings: networking.ingress has no entry for stage` | no gateway for the stage and no `eval` fallback |
| `no size for volume` | `VolumeRequest` without size in instance or package |
| `InstanceConfig.persistence binds '…', which the package does not declare` | binding for a name not in `metadata.persistence` |
| `storage requirement '…' of the package is not bound` | requirement without binding and not `optional` |
| `data item '…' has the name of a storage requirement` | package binds a requirement itself in `data` |
| `volume '…' (… < …) is smaller than the minSize the package requires` | `VolumeRequest.size` below `PersistenceSpecs.minSize` |
| `storage requirement '…' takes several volumes` / `takes one volume, not a VolumeSet` | `VolumeSet` bound to a requirement without `multiple`, or the reverse |
| `storage requirement '…' is not optional: its VolumeSet needs at least one volume` | empty set for a required requirement |
| `volume '…' of a VolumeSet has the same name as a data item or storage requirement` | `<requirement>-<volume name>` collides |
| `volume '…' of a VolumeSet: '<requirement>-<volume name>' must not exceed 63 characters` | pod volume name too long |
| `storage '…' of unit '…' (component '…') mounts a VolumeSet and must not set subpath` | `Storage.subpath` on a set entry |
| `component '…': pod volume '…' is defined more than once` | two data items lead to the same pod volume name (e.g. `my_conf` and `my-conf`, or a `volume` equal to a data name) |
| `component '…': pod volume '…' is not a valid Kubernetes name` | data name with uppercase letters or other characters than letters, digits, `-` and `_` |
| `component '…': configuration items of volume '…' must all be in the same ConfigMap` | items of one `volume` with different `name` |
| `InstanceConfig.criticality sets '…', which is not a service or worker component` | unknown or wrong component type |
| `InstanceConfig.sizing sets '…', which is not a unit with sizing` | unknown component/unit, or an init unit |
| `unknown resolve code` | typo in `resolve.code` |
| `resolve code 'port' can only be used in a ServiceUnit` | |
| `database type '…' is not provided by the platform` | `Database.type` missing in `settings.databases` |
| `requireLogin is set, but the package has no upfront AuthenticationSettings` | the package logs users in itself, or offers no login at the gateway |
| `requireLogin is set, but the platform has no handler for kplan.io/v1alpha1/GatewayAuthentication` | the platform installs no handler for logins at the gateway |
| `no database server of the platform provides the extensions required by service …` | no server of the type lists all of `Database.extensions` in its `extensions` |
| ``A `Secret` data item does not set `provider` `` | platform without `secretProviders` |
| `Secret … would be populated by more than one secret provider` | items of one Secret use different providers |
| `Service name(s) … exceed the Kubernetes limit of 63 characters` | long instance/component/unit/port names |
| `custom resource handler '…' (API …) is not supported by this engine` | handler built for another handler API version |
| `platform settings: several custom resource handlers for …` | two handlers claim a kind; restrict `kinds` |
| `platform settings: customResources '…': … not supported by the handler` | `kinds` lists kinds the handler does not render |
| `platform settings: invalid settings of custom resource handler '…'` | `checkSettings` of the handler failed |
| `custom resource '…' (…) needs a custom resource handler, but the platform has none for the kind` | the package uses the schema of a handler the platform does not install or restricts to other kinds; the message lists `metadata.customResourceHandlers` |
| `custom resource '…': the handler returned a resource without apiVersion or kind` | handler bug |
| `custom resource name '…' exceeds 63 characters` | long instance name or `customResources` key |
| `resource '<kind>/<name>' is generated more than once` | a custom resource has the kind and name of another resource |
| `component '…' requires security level '…' (…), but the platform only allows '…' in namespace '…'` | `settings.security` for the namespace |

Schema-level errors are listed in [troubleshooting](../guides/troubleshooting.md).
