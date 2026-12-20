# Changelog

Decisions about the reference engine, its examples and documentation, with their reasons; newest
first. Versions are those of `engine/kcl.mod`. Schema decisions are in the schema repository's
changelog.

## 2026-12-20

- A LoadBalancer Service of direct ports without `dnsSuffix` gets the platform's DNS annotation
  with the instance's host name, `<instance>.<domain>`, when the application has no `http`/`https`
  port on the gateway and no other unit has such direct ports. Before, only Services with a
  `dnsSuffix` got one, so a package with only direct ports (mosquitto) had no DNS name unless it
  chose a suffix, which changes the host name its clients use. The gateway's HTTP routes use
  `<instance>.<domain>`, hence the condition.

- The mosquitto example uses Mosquitto 2.1.4 (`2.1.4-alpine`: Docker Hub publishes 2.1 only with
  the suffix) without `per_listener_settings false`, deprecated in 2.1 and the default anyway.
- The mosquitto example's accounts list the topics to read and to write (`read`, `write`) instead
  of one `access` for all `topics`: an account reading everything but writing only `weather/#`
  could not be expressed. Mosquitto's ACL file allows it, with a line per topic and access.
- The mosquitto example's hub saves the retained messages when the instance binds the optional
  volume `retained`, so that they survive a restart of everything (Home Assistant relies on them
  for discovery and device states). Only the hub: it holds every retained message, and a broker
  restored from an old store would push outdated retained messages to it; the brokers start
  empty and get them back from the hub.
- The mosquitto example's init scripts write the password lines to stdout (`mosquitto_passwd -c
  -b -`): since 2.1, `-c` refuses an existing file, which broke the temporary file reused per
  account and a second run of the init container. Run as root (a platform with
  `security.enable = False`), they hand their files and the hub's volume to Mosquitto's user
  1883, which Mosquitto switches to; as 1883 they leave them, as a non-root `chown` of the volume
  would fail.
- The mosquitto example logs connections only with `log = "connections"`, and also every
  message, subscription and ping with `log = "messages"` (Mosquitto's `log_type all`; it logs
  messages only at debug level): the health checks connect every few seconds and otherwise
  filled the log; Mosquitto cannot leave out single addresses. One setting with three levels, as
  they build on each other (first `connectionLog`, a bool). `CONFIG` (was `ACCOUNTS`, the brokers only) carries a fingerprint of the whole
  configuration, so that brokers and hub restart when it changes.

## 2026-12-16

- Examples, tests and docs use `import platform` and `platform.settings` instead of
  `import platform.prod`; the example platform's settings are in `examples/platform/settings.k`
  (was `prod.k`), as in the platform template. The tutorials name the platform
  `ghcr.io/kplan-k8s/platforms/reference` 0.2.0.

## 2026-12-13

- The module Makefile guide recommends released schema and engine versions in a module's `kcl.mod`
  instead of paths to checkouts: `make check` then tests against what platforms run, in any
  directory layout and in CI without checkouts.
- `Makefile.module`: `make version` and `make release` also set the schema dependency of `kcl.mod`
  (if it has a tag) from `kplan.yaml`, and `make check` fails if they differ. It was a second copy
  of the schema version that nothing kept in sync: platform 0.1.20 still linted against schema
  0.1.17, which is not on ghcr.io.
- Examples and documentation no longer set `metadata.category`: deprecated since the category
  moved to the package's `kplan.yaml` (2026-10-28), where it names the registry path.
- The workflow `publish.yml` publishes a version tag to ghcr.io after the checks of `ci.yml`:
  official releases reach the registry only through the repository's workflows.
- Documentation and examples: kplan-cli is now `kplan` (kplan 0.12.0).
- Licence: Apache-2.0, copyright "The KPlan authors". The licence of what KPlan builds on
  (Kubernetes, Argo CD, KCL), permissive so that organisations can build private engines,
  packages and platforms on it, with a patent grant. The templates are MIT-0, the package library
  MPL-2.0. `docs/templates/Makefile.module` is MIT-0, as it is copied
  into other repositories.

## 2026-12-12

- 0.1.25: schema 0.1.18, the first with `kplan.yaml`: kplan-cli 0.11.0 renders packages written
  for 0.1.17 or 0.1.18 with this engine. The examples and docs keep schema 0.1.17, the version
  they are written for.

- Documentation: a package's schema version is the one it is written for, not the platform's;
  platforms choose a toolchain by it (kplan-cli 0.11.0, schema 0.1.18; design in
  `docs/concepts/schema-compatibility.md`). The tutorial's "new schema version" no longer moves
  every package, and `# kplan:hold` is gone.

- Certificates (schema 0.1.17): a cert-manager Certificate per `Certificate` item, named
  `<instance>-<item>` like its Secret, issued by `PlatformSettings.certificates`; cert-manager is
  the de facto standard, as external-secrets is for secrets, so no handler is involved. The
  Secret is mounted read-only with mode 0440 (it holds the private key). Rendering fails without
  an issuer rather than leaving the application without its certificate.
- `SecretReference` items with `volume` are mounted like `Secret` items.

- Login at the gateway (schema 0.1.15): applications without a login of their own declare an
  upfront `AuthenticationSettings`; instances choose with `requireLogin`, others stay public. The
  engine hands issuer, client and routes to the platform as a `GatewayAuthentication` custom
  resource, so that the platform's handler renders what its gateway or identity-aware proxy
  needs (e.g. Airlock Microgateway): how a gateway authenticates is the platform's business, and
  the handler mechanism already exists. `requireLogin` has no default, so that instances without
  it keep their `kplan.io/config` annotation and pods are not restarted.
- `GatewayAuthentication` carries the provider's endpoints, the client id and the name of the
  client secret in the store, rather than a Secret the engine fills: gateways such as Airlock
  Microgateway read no discovery document, take the client id as plain text and expect the secret
  under keys of their own. The engine API's `externalSecret` lets handlers fetch it exactly as the
  engine fetches secrets.

## 2026-12-11

- The resolve code `component-url`: the URL by which components of a package reach each other,
  built from the Service the engine creates. Before, packages wrote the scheme (and sometimes the
  container port) into `format`, which only works as long as the engine's Services listen on the
  scheme's default port; how Services are addressed is the engine's business. `incluster` stays
  for host names.
- Databases with extensions (schema 0.1.14): a package names the extensions it needs
  (`Database.extensions`), the platform lists those of each server, possibly several servers per
  type; the engine connects to the first server that provides them all and fails rendering if
  none does. Platforms run, e.g., one PostgreSQL with pgvector and one without.
- Redis is deployed without authentication, so the env codes `username` and `password` are left
  out, as is the credentials Secret: before, they referred to a Secret nobody needed to fill, and
  the pods could not start. The schema keeps the codes for engines that secure Redis.
- Pods get `enableServiceLinks: false`: Kubernetes' `<SERVICE>_PORT=tcp://…` variables clashed
  with applications' own variables (e.g. Uptime Kuma's `UPTIME_KUMA_PORT` in an instance named
  uptime-kuma); packages find other Services through resolve codes. Applications that relied on
  these variables need them as `env` now.
- Volumes are writable for the component's group: `fsGroup` defaults to its `gid` (non-root
  components); `InstanceConfig.volumeGid` overrides it. Before, a non-root application could not
  write to its volumes unless every instance set `volumeGid`.
- The env code `scopes_space` (schema 0.1.13): the scopes separated by spaces, as many
  applications expect (OAuth's form); `scopes` stays separated by ",".
- Documentation says what things are and how to use them; history, decisions and their reasons
  are kept here. The design documents (package versions, `kplan-cli run`) and the quality report
  of the first review are removed: their features are implemented and documented, their
  decisions recorded below and in kplan-cli's changelog. The engine principles moved to the
  development guide.
- The setup of the application specs repository (Renovate, the lock workflows for GitHub and
  Gitea, branch protection) is a guide of its own, `docs/guides/application-repository.md`; the
  service owner tutorial only points to it.

## 2026-12-10

- 0.1.19: a `runOnDeploy` Job always ends: `activeDeadlineSeconds` from `timeout` (default 600),
  `backoffLimit: 2`. Argo CD waits for the hook, and a pod that never started (image pull,
  unresolved secret, unschedulable) blocked the sync until someone removed the Job's finalizer by
  hand. Its pods use `restartPolicy: Never`: with `OnFailure`, the failed pod and its logs are
  deleted with the Job's failure. Plain Jobs and CronJobs get a limit only from `timeout`; a
  default could kill existing long batch jobs such as backups.
- 0.1.19: the issuer of `AuthenticationSettings` is the platform's `authentication.issuer` with
  `{applicationId}` filled in, else `issuerBase` + id; the application's own `issuer` wins.

## 2026-12-08

- The lock workflows' comment lists the release notes of the new package version first, as
  links, then the parts of `kplan-cli describe` that changed, as they are now, instead of a diff:
  a URL in a diff is not clickable, and the diff was hard to read.

## 2026-12-07

- The lock workflow on Gitea posts its comment with `LOCK_TOKEN`, which needs the scope "issue":
  Gitea treats pull request comments as issue comments.

## 2026-11-25

- 0.1.18: a Job with `runOnDeploy` is an Argo CD Sync hook with `hook-delete-policy:
  BeforeHookCreation`, so each sync replaces it. A Sync hook, not PreSync: before the first sync
  the database and the secrets don't exist yet.

## 2026-11-13

- 0.1.17: the examples take their images from `metadata.images`; the lock workflows list the
  release notes of all images of a package.

## 2026-11-07

- 0.1.15: a mounted Configuration item without `volume` gets a pod volume of its own, holding only
  its key; before, all such items shared one volume, and every mount showed all their files. Pod
  volume names replace `_` with `-`, which Kubernetes rejects.
- 0.1.13, 0.1.14: probe timing from the platform's profiles, chosen by the instance
  (`probeTiming`).

## 2026-10-31

- 0.1.9: `render(app, settings, instance_config)`: the storage requirements are in the package's
  metadata, no longer an argument, so that `kplan-cli describe` shows them. Packages define
  `metadata` at the top level of their module, where it is known without an instance
  configuration.
- The lock workflow comments on the pull request: the applications that don't render with the
  new versions, and what changed for the instances. It runs for every pull request, so that it
  can be a required check.

## 2026-10-25

- `Port.sessionAffinity` is emitted on the port's Service; ports sharing a Service must agree.

## 2026-10-24

- The Mosquitto example (highly available broker through bridges) and tutorials for its package
  author and its service owner.

## 2026-10-21

- Custom resource handlers: the engine calls the handlers the platform installs, checks their
  API version, conflicting kinds and settings, and completes their output; `engine/api.k` is the
  API handlers use. The engine can't know every CRD; handlers let operators add kinds without a
  new engine.

## 2026-10-20

- `customResources` without a handler are rendered generically, with the instance's metadata.

## 2026-10-19

- Storage requirements are bound by the instance, not the package (`InstanceConfig.persistence`).
- Pods meet the "restricted" Pod Security Standard by default; the level a component needs (from
  `uid`, capabilities, NetTool) is checked against the platform's limits. The service account
  token is mounted only with a `SecurityAccess` entry. Managed Redis and Memcached run with the
  numeric users of their official images.

## 2026-10-18

- First review of the engine. Defects fixed, among them HTTPRoute `parentRefs` with the wrong
  field, references to ConfigMaps, Secrets and Services that were not generated, and duplicate
  ExternalSecrets. Schema fields that were silently ignored are emitted (`Image.secret`,
  `VolumeEmpty.maxSize`, `HttpRoute.headers`). Errors name the element and the fix.
- Principles from the review: one naming function per resource kind (the defects came from
  duplicated naming), platform values beat package values for policy, fail instead of guessing,
  deterministic output locked down by golden files.
- Rendering fails if two HTTPRoute rules of an instance match the same path: such instances were
  already broken at the gateway.
