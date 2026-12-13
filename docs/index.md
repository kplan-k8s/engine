# KPlan documentation

| You are… | Start with |
|----------|-----------|
| new to KPlan | [Getting started](getting-started.md) |
| running an instance of a package (service owner) | [Tutorial: running an MQTT broker](tutorials/service-owner.md) |
| writing an application package | [Tutorial: packaging an MQTT broker](tutorials/package-author.md), [package authoring guide](guides/package-authoring.md), [configuration model](concepts/configuration-model.md) |
| operating a platform | The [platform repository](https://github.com/kplan-k8s/platform-template): a template for your platform, with its [settings](https://github.com/kplan-k8s/platform-template/blob/main/docs/settings.md) and [handlers](https://github.com/kplan-k8s/platform-template/blob/main/docs/handlers.md) |
| publishing a package, platform or instance | [Makefile for module repositories](guides/module-makefile.md) |
| extending the engine for custom resources | [Custom resource handlers](guides/custom-resource-handlers.md) |
| building your own engine | [Building an engine](guides/building-an-engine.md), [architecture](concepts/architecture.md) |
| looking up a field or behaviour | [Schema reference](https://github.com/kplan-k8s/schema/blob/main/docs/reference.md) (schema repository), [engine reference](reference/engine.md) |
| setting up the repository of your instances (Renovate, lock files, Gitea) | [The application specs repository](guides/application-repository.md) |
| running KPlan on Gitea or with a private registry | [Delivery](concepts/architecture.md#delivery-from-registry-to-cluster), [troubleshooting](guides/troubleshooting.md#ci-registries-and-gitea) |
| stuck on an error | [Troubleshooting](guides/troubleshooting.md) |
| maintaining this repository | [Development guide](contributing/development.md), [compatibility](compatibility.md) |
