# KPlan engine

KPlan lets application developers package an application **once**, without knowing anything about
the clusters it will run on. Platform operators describe their platform separately, and a KCL
*engine* combines both into Kubernetes manifests, ready for a GitOps tool such as Argo CD.

This repository contains the reference engine and everything needed to develop and test it:

| Directory   | Layer | Content |
|-------------|-------|---------|
| `engine/`   | 4 — engine    | The reference engine: turns an `Application` plus `PlatformSettings` into manifests (published module) |
| `examples/platform/` | 3 — platform  | Example platform settings used by the examples and tests |
| `examples/packages/` | 2 — packages  | Example application packages (`hello`, `shop`, `media`, `example`, `mosquitto`), a directory each with its `kplan.yaml`, as in a package library |
| `examples/apps/`     | 1 — instances | Example instances of those packages, a directory each (`main.k`) |
| `tests/`    | —             | Test suite, golden files and consistency checker |
| `docs/`     | —             | Guides, concepts and references |

The KCL schemas shared by packages, platforms and engines (layer 5 — contract: `Application`,
`PlatformSettings`, ...) live in the separate **schema repository**. Clone it into `schema/` (ignored by this
repository), or use the [kplan wrapper](https://github.com/kplan-k8s/kplan), which sets this up;
`engine/kplan.yaml` pins the schema version. Real packages and instances live in their owners' repositories and depend on the
published `schema` and `engine` modules.

The engine decides labels, naming, probe timing, sizing, secrets and routing, so packages stay
small. For other policies, [build your own engine](docs/guides/building-an-engine.md).

## What a package looks like

<!-- snippet: examples/packages/hello/hello.k -->
```kcl
# Identity and requirements of the package, also for instance owners (kplan describe).
metadata = schema.Metadata {
    name = "hello"
    owner = "team-a"
    images = {
        hello = {
            repository = "nginxdemos/hello"
            tag = "0.4"
        }
    }
}

# The application model, separate from rendering so tests can inspect it (see tests/examples_test.k).
application = lambda config: HelloConfig -> schema.Application {
    _app = schema.Application {
        metadata = metadata
        components = {
            hello = schema.ComponentService {
                units = {
                    hello = schema.ServiceUnit {
                        image = metadata.images.hello
                        ports = {
                            http = { port = 80 }
                        }
                        env = {
                            GREETING = { value = config.greeting or "Hello" }
                        }
                        health = {
                            readiness = { http = "/" }
                        }
                    }
                }
            }
        }
    }
    _app
}
```

From this, the engine generates a ServiceAccount, a Deployment, a Service and a Gateway API
HTTPRoute for `hello.<platform domain>`. Replica counts, resources, probe timing, labels,
time zone and the gateway all come from the platform settings.

## Quick start

Prerequisites: [KCL](https://www.kcl-lang.io/docs/user_docs/getting-started/install) 0.13.x,
network access to `ghcr.io` (the `k8s` KCL module is downloaded on first use) and the schema
repository checked out as `schema/`.

```bash
git clone https://github.com/kplan-k8s/schema schema
cd examples/apps
kcl run hello/main.k   # print the manifests of the `hello` instance
kcl run shop/main.k    # a larger example: workers, cron job, secrets, database, Redis, storage
```

Continue with the [getting started guide](docs/getting-started.md).

## Documentation

- [Getting started](docs/getting-started.md): render, customise and create a package
- [Architecture](docs/concepts/architecture.md) and [configuration model](docs/concepts/configuration-model.md)
- [Package authoring guide](docs/guides/package-authoring.md): how-tos for common tasks
- [Platform settings](https://github.com/kplan-k8s/platform-template/blob/main/docs/settings.md) and [handlers](https://github.com/kplan-k8s/platform-template/blob/main/docs/handlers.md): for platform operators, in the [platform repository](https://github.com/kplan-k8s/platform-template), a template for your own platform
- [Troubleshooting](docs/guides/troubleshooting.md): error messages and their fixes
- [Engine reference](docs/reference/engine.md) and [schema reference](https://github.com/kplan-k8s/schema/blob/main/docs/reference.md) (in the schema repository)
- [Compatibility](docs/compatibility.md) and [changelog](CHANGELOG.md)

## Supported versions

| Component | Version |
|-----------|---------|
| KCL | 0.13.x (tested with 0.13.1) |
| Kubernetes API (`k8s` KCL module) | 1.35 |
| Gateway API | `gateway.networking.k8s.io/v1` |
| External Secrets Operator | `external-secrets.io/v1` |

Details and stability guarantees: [compatibility](docs/compatibility.md).

## Contributing

`make check` runs the test suite, golden-file comparison, lint and documentation checks;
`make validate` additionally validates the generated manifests with kubeconform. See
[CONTRIBUTING.md](CONTRIBUTING.md) and the [development guide](docs/contributing/development.md).

## License

Apache-2.0, see [LICENSE](LICENSE). Copyright The KPlan authors.
