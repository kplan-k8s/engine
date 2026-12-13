# Building your own engine

An engine of your own generates different manifests from the same packages, e.g. with Istio
instead of Gateway API, Vault Agent instead of External Secrets, or stricter security defaults.
This page lists what an engine must provide and what you can reuse.

## The contract

An engine is a KCL module that packages import as `engine` and that provides:

| Name | Required behaviour |
|------|--------------------|
| `render(app, settings, instance_config)` | emit all manifests as YAML stream; store `instance_config` in `app.metadata.config`; the storage requirements are in `app.metadata.persistence` |
| `instantiate(app, instance_config) -> schema.Application` | the metadata part of `render`, without rendering (used by tests) |
| `renderResources(app, settings) -> [any]` | return the resources as list (used by tests) |

Engines that support `PlatformSettings.customResources` implement the
[handler API](custom-resource-handlers.md): they call the handlers and offer the engine API
functions handlers use. Others render custom resources in the plain form (`schema.CustomResourceExpert`)
generically and must reject the schemas of handlers (other subtypes of `CustomResource`),
which cannot be rendered without their handler.

The schema does not check storage keys of units while `metadata.persistence` is unset (e.g. an
application built in a test without its requirements); `renderResources` must check them.

An engine **should**:

- support every field of the schema it does not explicitly reject, and document unsupported fields
  (like [this engine does](../reference/engine.md#schema-fields-this-engine-does-not-use));
- reject inputs it cannot render correctly with an `assert` that names the element and the fix,
  instead of emitting incomplete manifests;
- use one function per derived name (Service, ConfigMap, Secret, PVC) for both the resource and
  every reference to it;
- be deterministic: same inputs, same output.

## Getting started

1. Copy `engine/` to a new module and change `name` in its `kcl.mod`. Packages keep importing it as
   `engine` through the dependency key in their `kcl.mod`, e.g.
   `engine = { path = "../my-engine" }`.
2. Copy `tests/` and point its `kcl.mod` at your engine. The behaviour tests encode the
   reference engine's policies. Keep those you share, change those you deliberately differ on,
   and keep all `assertConsistent` calls.
3. Keep the consistency checker (`problems`/`assertConsistent` in `tests/helpers.k`) unchanged.
   It only checks engine-independent invariants: selectors match pod labels, mounts have volumes,
   env references point at generated keys, Services select pods with the named ports, HTTPRoutes
   point at existing Service ports, and no resource name is duplicated.
4. Render the example instances in `examples/apps/` with your engine, record golden files
   (`make golden-update`) and validate them (`make validate`).

## Where policy lives in this engine

| Policy | Location |
|--------|----------|
| labels and selectors | `instance.k`, `deplyoment.k`, `job.k`, `service.k` |
| naming | `utils.k` (`_resourceName`, `_serviceName`, `_pvcName`, `_configMapNames`, `_secretName`) |
| replicas, anti-affinity, update strategy | `utils.k` (`_nrReplicas`), `pod.k`, `deplyoment.k` |
| pod defaults (service account token, DNS, pull policy, TZ) | `pod.k` |
| probe timing | `probe.k` |
| ingress (Gateway API) | `httproute.k`, `utils.k` (`_gateway`, `_dnsName`) |
| secrets (External Secrets) | `secret.k`, credentials of managed services in `main.k` |
| storage | `pvc.k`, volumes and mounts in `pod.k` |
| engine-deployed services | `svc_*.k` and `renderResources` in `main.k` |

## Extending the schema

If your engine needs information that packages cannot express yet, propose an extension of the
schema rather than an engine-specific escape hatch. A schema change affects every engine and
package, so it should:

- be additive (new optional attribute with a default that keeps existing output);
- come with a docstring (it becomes the [schema reference](https://github.com/kplan-k8s/schema/blob/main/docs/reference.md));
- come with schema checks for invariants that do not depend on a platform;
- be listed in the changelog.
