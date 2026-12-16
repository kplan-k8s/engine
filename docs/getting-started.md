# Getting started

This tutorial renders an example application, customises it, shows what an error looks like and
ends with your own package. It takes about 15 minutes.

## 1. Prerequisites

- [KCL](https://www.kcl-lang.io/docs/user_docs/getting-started/install) 0.13.x (`kcl --version`)
- Network access to `ghcr.io`: the engine depends on the `k8s` KCL module, which `kcl` downloads
  into its module cache on first use. If the default cache directory is not writable, point
  `KCL_PKG_PATH` to a writable directory.

## 2. The repository layout

The directories used here:

```text
examples/apps/      instances, a directory each: package, platform, settings   (service owner)
examples/packages/  application packages, a directory each                     (application developer)
examples/platform/  platform settings                                          (platform operator)
schema/             the shared schema (separate repository, cloned for development)
```

`examples/apps/kcl.mod` declares the other directories as dependencies, so `kcl` resolves the imports.

## 3. Render your first manifests

The `hello` package defines one web container:

<!-- snippet: examples/packages/hello/hello.k -->
```kcl
schema HelloConfig(schema.InstanceConfig):
    greeting?: str
```

and an instance of it chooses the platform and a greeting:

<!-- snippet: examples/apps/hello/main.k -->
```kcl
import packages.hello as pkg
import platform

pkg.pkg( pkg.HelloConfig {
    greeting = "Grüezi"
}, platform.settings )
```

Render it:

```bash
cd examples/apps
kcl run hello/main.k
```

The output is a YAML stream with a `ServiceAccount`, a `Service`, an `HTTPRoute` and a `Deployment`.
An excerpt of the Deployment:

```yaml
kind: Deployment
metadata:
  name: hello
  namespace: apps
  labels:
    example.com/managed-by: kplan
    example.com/intended_stage: dev
    app: hello
    app.kubernetes.io/name: hello
    app.kubernetes.io/instance: hello
    example.com/environment: prod
    app.kubernetes.io/version: '0.4'
  annotations:
    kplan.io/config: greeting = "Grüezi"
spec:
  replicas: 1
  ...
      containers:
      - name: hello
        image: nginxdemos/hello:0.4
        imagePullPolicy: IfNotPresent
        env:
        - name: GREETING
          value: Grüezi
        - name: TZ
          value: Europe/Zurich
        ports:
        - name: http
          containerPort: 80
          protocol: TCP
        readinessProbe:
          periodSeconds: 10
          ...
```

Where did everything come from?

| Output | Source |
|--------|--------|
| `name: hello`, labels `app*` | `metadata.name` of the package |
| `namespace: apps`, `example.com/*` labels, `TZ` | platform settings (`examples/platform/settings.k`) |
| `replicas: 1` | `criticality = "normal"` (default) |
| probe timing | platform `probes` settings; the package only says *what* to probe, the instance may pick a profile (`probeTiming`) |
| `HTTPRoute` for `hello.apps.example.com` | port `http` has `expose = "ingress"` (default) and protocol `http` |
| `kplan.io/config` annotation | the instance settings, for traceability |

## 4. Customise

Try these changes in `examples/packages/hello/hello.k` and render again after each one:

1. **Scale for availability.** Add `criticality = "high"` to the component:
   ```kcl
   hello = schema.ComponentService {
       criticality = "high"
       units = { ... }
   }
   ```
   The Deployment now has 2 replicas and a pod anti-affinity rule.

2. **Size the container.** Add `sizing = { memory = "medium", speed = "normal" }` to the unit. The
   platform turns the classes into CPU and memory requests and limits.

3. **Add configuration.** Add a `data` section to the application and reference it from `env`:
   ```kcl
   data = {
       motd = schema.Configuration { value = "Have a nice day" }
   }
   ```
   and in the unit: `MOTD = { ref = "motd" }`. A ConfigMap is generated and the variable reads it
   with `configMapKeyRef`.

## 5. Make a mistake

Change the reference to `ref = "mtod"` and render again. The engine stops before generating
anything and points at your package:

```text
EvaluationError
  --> examples/packages/hello/hello.k:11:12
   |
11 |     _app = schema.Application {
   |            ^ Instance check failed
...
Check failed on the condition: env 'MOTD' of unit 'hello' (component 'hello') references data item 'mtod', which is not defined in `data`. Add the data item or fix `ref`.
```

More messages and their fixes are listed in [troubleshooting](guides/troubleshooting.md).

## 6. Your own package

1. Create `examples/packages/myapp/myapp.k`. Start from `examples/packages/hello/hello.k`: define a config schema
   (extending `schema.InstanceConfig`), an `application` lambda and a `pkg` lambda.
2. Create `examples/apps/myapp/main.k` that imports `packages.myapp` and calls `pkg` with a config and
   `platform.settings`.
3. Run `kcl run myapp/main.k` in `examples/apps/`.
4. Run `make golden-update` in the repository root to record the output as a golden file and
   `make check` to run all checks.

The [package authoring guide](guides/package-authoring.md) covers services, workers, cron jobs,
storage, secrets, databases and more. `examples/packages/shop/shop.k` combines most of them.

## Common first-use problems

| Symptom | Cause / fix |
|---------|-------------|
| `mkdir .../kcl/modules/k8s_1.35: read-only file system` | The KCL module cache is not writable. Set `KCL_PKG_PATH` to a writable directory. |
| `failed to fetch the manifest of 'k8s'` | No access to `ghcr.io`. Allow it, or pre-populate the module cache; with kplan, `KPLAN_KCL_OCI` names a mirror. |
| Names or namespace differ from this tutorial | `ARGOCD_APP_NAME` / `ARGOCD_APP_NAMESPACE` are set in your shell; they override instance name and namespace. |
