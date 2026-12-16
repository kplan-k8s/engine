# Custom resource handlers

For handler developers; platform operators install handlers as described in the platform
repository's [handlers](https://github.com/kplan-k8s/platform-template/blob/main/docs/handlers.md) page. A handler teaches the engine a kind of
[custom resource](package-authoring.md#custom-resources): it provides a schema packages write
the resource in, validates the resource and renders it, with access to the application and the
instance. Kinds without a handler can only be written in the plain form (`schema.CustomResourceExpert`)
and are rendered generically (`spec` as given, metadata from the engine).

`examples/handlers/monitoring` is a complete handler for ServiceMonitors of the Prometheus
operator, installed in `examples/platform/settings.k` and used by the `shop` example.

| Role | Does |
|------|------|
| handler developer | writes and versions the handler module: schemas, rendering, kinds |
| platform operator | lists handlers in the platform's `kplan.yaml`, configures their settings ([handlers](https://github.com/kplan-k8s/platform-template/blob/main/docs/handlers.md)) |
| package author | uses the schemas from the generated module `crs`; no import of the handler; names the handlers in `metadata.customResourceHandlers` |

## Writing a handler

A handler is a KCL module that depends on `engine` and `schema`. It exports one schema per kind
for packages, extending `schema.CustomResource` (`name`, `labels`, `annotations`) with
`apiVersion` and `kind` fixed:

<!-- snippet: examples/handlers/monitoring/schemas.k -->
```kcl
schema ServiceMonitor(schema.CustomResource):
```

<!-- snippet: examples/handlers/monitoring/schemas.k -->
```kcl
    apiVersion = "monitoring.coreos.com/v1"
    kind = "ServiceMonitor"
    component: str
    unit?: str
    port: str
    path: str = "/metrics"
    interval: str = "30s"
```

Add what the kind needs, e.g. an `advancedDict` if the renderer passes further fields through.
The schemas are an API for packages: packages compile against the version of the handler their
platform installed, so within a major version only add optional attributes. Name schemas after
the kind; the preparation tool aliases all schemas of all handlers in one module.

The module also exports `handler`, a lambda returning the handler's functions by name:

<!-- snippet: examples/handlers/monitoring/handler.k -->
```kcl
handler = lambda -> {str:} {
    {
        getAPI = lambda -> int { 1 }
        kinds = lambda -> [str] { ["monitoring.coreos.com/v1/ServiceMonitor"] }
        render = _render
        checkSettings = _checkSettings
    }
}
```

Handler API version 1:

| Function | Required | Contract |
|----------|----------|----------|
| `getAPI() -> int` | yes | handler API version the handler is built against; the engine rejects versions it does not support |
| `kinds() -> [str]` | yes | kinds the handler renders, as `<apiVersion>/<kind>` |
| `render(instance, app, key, resource, settings) -> [{str:}]` | yes | resources for custom resource `key` of the application; see below |
| `checkSettings(settings) -> bool` | no | validates the operator's settings; called on every render, also if no application uses the kinds |

`render` receives:

| Parameter | Type | Content |
|-----------|------|---------|
| `instance` | `engine.InstanceData` | instance name, namespace, stage, common and selector labels, annotations, platform settings |
| `app` | `schema.Application` | the application with the instance configuration applied (bound storage, overrides, managed services) |
| `key` | `str` | key of the custom resource in `customResources` |
| `resource` | the handler's schema or `schema.CustomResourceExpert` | the custom resource as written by the package |
| `settings` | `{str:}` | the operator's settings of the handler |

`render` receives the plain form too, for packages that do not use the handler's schema. Declare
`resource` as `any` and build the schema from `spec`; then check references into the
application, with messages that name the custom resource:

<!-- snippet: examples/handlers/monitoring/handler.k -->
```kcl
    _s = resource if typeof( resource ) == "ServiceMonitor" else ServiceMonitor {
        **(resource.spec or {})
        name = resource.name
        labels = resource.labels
        annotations = resource.annotations
    }
    _cfg = Settings { **settings }
    _unit = _s.unit or _s.component
    assert _s.component in app.components, \
        "ServiceMonitor '${key}': component '${_s.component}' does not exist (available: ${', '.join( [n for n, _ in app.components] )})"
```

The engine completes every resource `render` returns: it sets the namespace of the instance,
adds the common labels and annotations (they take precedence), and names resources without a
name `<instance>-<key>`. A handler may return several resources; each needs `apiVersion` and
`kind`. Rendering fails if two resources of the output have the same kind and name.

### Handler manifest

Like the other modules, a handler has a `kplan.yaml` at its root:

<!-- snippet: examples/handlers/monitoring/kplan.yaml -->
```yaml
kind: KPlanHandler
version: 0.0.1
spec:
  schema:
    version: 0.1.17
```

<!-- snippet: examples/handlers/monitoring/kplan.yaml -->
```yaml
  handlerAPI: 1
  # schemas for packages, aliased in the generated crs module
  schemas: [ServiceMonitor]
```

| Field | Content |
|-------|---------|
| `version` | version of the handler, as in its `kcl.mod` |
| `spec.schema.version` | schema version the handler is built against: like a package's, it must lie in the range the toolchain renders |
| `spec.handlerAPI` | the version `getAPI()` returns; must be in the engine's `spec.handlerAPIs` |
| `spec.schemas` | the schemas for packages (extending `schema.CustomResource`); kplan aliases them in `crs` |
| `spec.dependencies` | optional KCL modules the handler needs, in the format of the engine's |

The handler's name, its key in the platform's `spec.handlers`, is imported in KCL: use letters,
digits and `_`. In this repository, `make manifests-check` verifies the manifest against the
module (version, `getAPI()`, schemas).

### Engine API

Handlers call these functions of the engine; they are stable within a handler API version:

| Function | Returns |
|----------|---------|
| `resourceName(instance, key)` | `<instance>-<key>` |
| `selectorLabels(instance, app, component)` | labels selecting the pods and Services of a component |
| `serviceName(instance, app, component, unit)` | name of the Service of a unit (ports without `dnsSuffix`) |
| `configMapName(instance, app, dataName)` | ConfigMap of a `Configuration` item |
| `secretName(instance, app, dataName)` | Secret of a `Secret`/`SecretValue`/`SecretReference` item |
| `hostName(instance, suffix)` | public host name on the ingress gateway |
| `instanceConfig(app)` | the instance configuration (`InstanceConfig` or a package schema extending it) |
| `genericResource(instance, key, resource)` | a `schema.CustomResourceExpert` as rendered without handler, to start from |
| `externalSecret(instance, name, keys)` | an ExternalSecret filling Secret `name` from the instance's secret store; `keys` maps keys of the Secret to names in the store |
| `HANDLER_API_VERSIONS` | handler API versions the engine supports |

Everything starting with `_` is internal and may change at any time.

### GatewayAuthentication

One kind is not written by packages but created by the engine: `kplan.io/v1alpha1/GatewayAuthentication`
(`schema.GatewayAuthentication`), for applications whose users log in at the gateway
(`AuthenticationSettings.upfront`, `InstanceConfig.requireLogin`). A handler that claims the kind
renders what the platform's gateway or identity-aware proxy needs, e.g. a policy attached to the
routes. `render` receives it with the key of the authentication service; it holds:

| Attribute | Content |
|-----------|---------|
| `routes`, `hosts` | names and host names of the instance's HTTPRoutes |
| `issuer`, `applicationId`, `scopes` | OpenID Connect issuer, the application's id, the scopes (without "openid") |
| `endpoints` | authorization, token and JWKS URIs, if the platform names them (`authentication.endpoints`) |
| `clientId` | the client id |
| `clientSecret` | name of the client secret in the instance's secret store; the value is never rendered |

A handler gets the client secret into a Secret of the form its gateway expects with
`engine.externalSecret`, e.g. `engine.externalSecret( instance, "<instance>-<key>", { "client.secret" = resource.clientSecret } )`.

Without such a handler, instances that require a login fail to render.

## Installed in a platform

The operator lists handlers in the platform's `kplan.yaml` and configures them in the platform
settings ([handlers](https://github.com/kplan-k8s/platform-template/blob/main/docs/handlers.md) in the platform repository). `kplan resolve` downloads
them, checks each against the platform (schema version, `handlerAPI`, unique schema names) and
writes them to the lock file.

From the handlers, kplan generates two files (not committed): `render` and `run` write them
into their workspace; in a checkout, `resolve --platform DIR --crs DIR` writes them, or
`prepare` from an existing lock (`--check` reports stale files):

- `handlers.k` in the platform module, for the engine (below);
- the module `crs` with one alias per handler schema, for packages:

<!-- snippet: examples/crs/crs.k -->
```kcl
import monitoring

type ServiceMonitor = monitoring.ServiceMonitor
```

Aliases keep the handler's type, so `render` receives a `ServiceMonitor` of its own module.
`handlers.k` has one import and one entry per handler, and
a function `customResources` taking the operator's configuration per handler:

<!-- snippet: examples/platform/handlers.k -->
```kcl
customResources = lambda config: {str: {str:}} -> {str: schema.CustomResourceHandler} {
    {
        monitoring = schema.CustomResourceHandler {
            handler = monitoring.handler
            if config?.monitoring?.kinds:
                kinds = config.monitoring.kinds
            settings = config?.monitoring?.settings or {}
        }
    }
}
```

The platform settings call it with the settings of each handler, here those of the example
platform:

<!-- snippet: examples/platform/settings.k -->
```kcl
    customResources = handlers.customResources( {
        monitoring.settings.selectorLabels = { release = "kube-prometheus" }
    } )
```

`kinds` restricts a handler to some of its kinds, e.g. when two handlers support the same kind;
rendering fails if several handlers claim a kind, and if a package uses the schema of a handler
for a kind the platform has no handler for. The error lists the handlers the package names in
`metadata.customResourceHandlers`. Handlers run with the same rights as the engine; document
their settings and what they render, so that operators can decide whether to trust them.

## Testing

Package authors test against the platform and `crs` of their checkout (`examples/platform` and
`examples/crs` here), so handler validation applies in their tests without importing the
handler. Handler developers test
`render` through the engine, e.g. as in `tests/custom_resource_test.k`:

- `renderResources` with an application using the kinds, and assertions on the output;
- `runtime.catch` for the validation messages;
- `renderWith(app, { customResources = ... })` to install a handler with other settings.

KCL checks function types loosely: a handler with a wrong signature fails when the engine calls
it, not when the platform registers it. Rendering one application per kind in the handler's
tests catches this.
