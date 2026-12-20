# Tutorial: running KPlan applications

## 1. Introduction

For service owners, the people who run an instance of a packaged application. KPlan splits the
work by role: as service owner you choose the application and configure just enough for your
users and the services around it, without writing Kubernetes manifests.

KPlan is made for GitOps: your instances are files in a Git repository, and a tool such as
[Argo CD](https://argoproj.github.io/cd/) or [Flux](https://fluxcd.io/) deploys them. Without
one, apply the rendered manifests yourself.

## 2. What you need

- [kplan](https://github.com/kplan-k8s/cli#install) on your machine.
- A git repository for the specifications of your instances
- Ideally, a GitOps system with KPlan integration enabled (e.g. ArgoCD with the KPlan CMP); your platform operator usually sets this up.
- The URL for a KPlan packages library, e.g. https://github.com/kplan-k8s/packages, containing 
  the application you are wishing to deploy.
- From your platform operator:
  - the platform's registry URL and version
  - instructions how secrets are maintained.

To try KPlan without a platform operator, use the [reference
platform](https://github.com/kplan-k8s/platform-template): it renders, but its values (`example.com`) fit
no real cluster.

# An easy start

## 1. The application: CyberChef

[CyberChef](https://github.com/gchq/cyberchef), the Cyber Swiss Army Knife, is
a web app for encryption, encoding, compression and data analysis.

A `KPlan` application package has been created and is available [here](https://github.com/kplan-k8s/packages).

## 2. The application specification

The application package basically describes the **what** about an application:

- what it is
- what parts it is made up of
- what it needs

The application spec, on the other hand, establishes the **where** (where does
the application get from what it needs) - and this is your task. The platform is named once, in
a `kplan.yaml` at the top of your repository, shared by all applications:

```yaml
apiVersion: kplan.io/v1alpha1
kind: KPlan
spec:
  platform: { type: oci, url: ghcr.io/kplan-k8s/platforms/reference, version: 0.2.0 }
```

Each application has a directory of its own, with a `kplan.yaml` naming its package, here
`cyberchef/kplan.yaml`. The package's repository ends with its name:

```yaml
apiVersion: kplan.io/v1alpha1
kind: KPlan
spec:
  package: { type: oci, url: ghcr.io/kplan-k8s/packages/tools/cyberchef, version: 11.5.0 }
```

The version numbers must match what has been published: a package's version is the version of
the application it runs. Check with the package's author and with your platform operator. Keep
each line as shown, on one line: that is how Renovate finds updates
([Updates](#updates)).

What the package needs and what an instance can configure, `kplan describe` shows, once the
application's `kplan.yaml` exists (or for any package, `kplan describe <url>:<version>` in
your repository):

```sh
kplan describe cyberchef
```

It prints the package's owner and contact, the storage it requires (each to be bound in the
instance's `persistence`), the custom resource handlers it was developed with and whether your
platform has them, and its configuration schema with the author's comments.

The second file (`main.k`) is the instance: it usually contains the application's
configuration. Because CyberChef doesn't require any, it is very simple. You create the file
`cyberchef/main.k` with this content:

```kcl
import packages.cyberchef as pkg
import platform

pkg.pkg( platform.settings )
```

A repository may contain any number of applications, a directory each. You can freely design the directory structure to manage them, e.g. a directory per team with a
`kplan.yaml` that names another platform for the applications below it.

## 3. A test drive

Render the instance:

```sh
kplan run cyberchef
```

It downloads the package and the other KPlan elements, schema, engine, and platform, checks that
they agree on the same versions, and prints the manifests. It also writes `cyberchef/kcl.mod`:
from now on, `kcl run cyberchef/main.k` and your editor's KCL support work on the instance too.
Run `kplan run` again after changing a `kplan.yaml`.

You have created the manifests for CyberChef.

Before you commit, pin what you tested:

```sh
kplan resolve .
```

It resolves every application below the current directory and writes the lock file next to each
application's `kplan.yaml`, e.g. `cyberchef/kplan.lock.yaml`: every module pinned by version and
digest; this guarantees the immutability of your instance. Commit it with the application; your
GitOps tool renders from it. The `kplan.yaml` at the top only names the platform; it has no lock
file of its own. Run `resolve` again after every change of a version in a `kplan.yaml`.

# An MQTT broker for your devices

This tutorial sets up an MQTT broker for the sensors of a building: the sensors publish their 
measurements, a dashboard reads them.

It uses the Mosquitto package of the [package author tutorial](package-author.md). You do not
need to read that one; this tutorial covers everything you decide.

## 1. What you get

The package runs a highly available broker: two brokers share the clients, and a hub passes
every message on to all of them. A client that reconnects returns to its broker and finds its
subscriptions and queued messages there. If a broker fails, its clients reconnect to the other one. If
the hub restarts, the brokers keep working; for a few seconds, messages do not reach clients of
the other broker.

You decide:

- the **accounts**: who may connect, which topics each may use, and whether to publish, read
  or both;
- whether the broker is **reachable from outside** the cluster, e.g. for devices in the
  building;
- optionally, **three brokers** instead of two, **more memory or CPU**, and a **volume for
  retained messages**.

Everything else, such as where it runs, how it is monitored, sizes and security rules, comes
from the platform.

## 2. What you need

- [kplan](https://github.com/kplan-k8s/cli#install) on your machine.
- A git repository for your instances, deployed by your GitOps tool (e.g. Argo CD with
  its [KPlan plugin](https://github.com/kplan-k8s/argocd-cmp)). Your platform operator sets that up.
- From the platform operator: the platform's registry URL and version, and how you write secrets into its secret store. To try KPlan without one, use
  the [reference platform](https://github.com/kplan-k8s/platform-template) as below: it renders, but its
  values (`example.com`) fit no real cluster.
- From the package author: the package's registry URL and version.

## 3. The repository

```text
kplan.yaml                  the platform, with its version
building/kplan.yaml         the package, with its version
building/kplan.lock.yaml    written by kplan resolve: exactly what was checked
building/main.k             the instance: your settings
building/kcl.mod            written by kplan run, for kcl and your editor; not committed
```

`building/kplan.yaml` names the package:

```yaml
apiVersion: kplan.io/v1alpha1
kind: KPlan
spec:
  package: { type: oci, url: <package registry>/messaging/mosquitto, version: 2.0.22 }
```

One repository can hold several instances of the same package, one directory each, each with
its own version.

## 4. The accounts

`building/main.k` describes the instance:

<!-- snippet: examples/apps/mosquitto/main.k -->
```kcl
import packages.mosquitto as pkg
import platform

pkg.pkg( pkg.MosquittoConfig {
    accounts = {
        sensors = { write = ["building/+/temperature", "building/+/humidity"] }
        dashboard = { read = ["building/#"] }
    }
    external = True
    metadata = { owner = "Facilities", contact = "facilities@example.com" }
}, platform.settings )
```

Each account has:

| Setting | Meaning | Default |
|---------|---------|---------|
| name (`sensors`) | the user name clients log in with: lowercase letters, digits and `-` | |
| `read` | the topics it may subscribe to. `+` stands for one level, `#` for any number of levels at the end: `building/+/temperature` matches `building/lobby/temperature`, `building/#` everything below `building/` | none |
| `write` | the topics it may publish to; a topic in both lists may be used both ways. An account needs at least one topic | none |

Here the sensors may only publish temperatures and humidities; the dashboard may read everything
in the building but publish nothing. An account that reads everything but publishes only weather
data would be `{ read = ["#"], write = ["weather/#"] }`. A client trying more is not
disconnected, but its messages and subscriptions outside its topics are ignored.

`external = True` makes the broker reachable from outside the cluster; leave it out if only
applications in the cluster use it. `metadata` tells others who is responsible for the instance.

## 5. The passwords

Passwords never go into the repository. Write them into the platform's secret store, at
`<instance>/<user name>`, and add one more, `<instance>/bridge`, a long random password the
brokers use among themselves (nobody needs to know it):

| Secret | Value |
|--------|-------|
| `<instance>/sensors` | the sensors' password |
| `<instance>/dashboard` | the dashboard's password |
| `<instance>/bridge` | any long random string |

`<instance>` is the instance's name, the name of its application in your GitOps tool (when you
render locally, `mosquitto`). Your platform operator tells you how to reach the store.

## 6. More options

All optional, in the same `pkg.MosquittoConfig { ... }`:

```kcl
    criticality = { broker = "critical" }                  # three brokers instead of two
    sizing = { broker = { broker = { memory = "medium" } } } # more memory for the brokers
    probeTiming = "fast"                                   # detect a failed broker early
    log = "connections"                                    # log connections; "messages": also every message
    persistence = { retained = schema.VolumeRequest {} }   # keep retained messages (import schema)
```

The sizes are classes (`small`, `medium`, `large`, ...); the platform defines what they mean.
The same goes for `probeTiming`, how often the health checks run: "fast" detects failures early,
"normal" is the default, "relaxed" and "slow" probe rarely, e.g. for an application that writes
every probe to its log and is not vital to you.

Connections and messages are not logged by default: the health checks connect every few
seconds and would fill the log. `log = "connections"` logs every connection and disconnection,
e.g. while a client fails to connect; `log = "messages"` also every message, subscription and
ping, which adds up quickly. The brokers and the hub restart when it changes. To watch the
traffic without a restart, subscribe with `mosquitto_sub -t '#' -v` and an account that may read
everything.

Retained messages, the last value of a topic that a new subscriber gets at once, survive the
restart of a broker: it gets them back from the hub. With the volume `retained`, the hub saves
them, so that they also survive a restart of everything, e.g. of the cluster. Clients that rely
on them, such as Home Assistant (device discovery and states), need it.

## 7. Check before you commit

```sh
kplan run building            # downloads package and platform, checks they fit, shows what will be deployed
kplan resolve building        # pins them: writes building/kplan.lock.yaml
```

While you edit `building/main.k`, `kcl run building/main.k` is enough. A package version that is
not published yet can be tried from its checkout: `kplan run building --package <dir>`.

A mistake in your settings stops the render with a message saying what is wrong:

```text
Check failed on the condition: user names are lowercase letters, digits and '-'
```

```text
expected str(read) | str(write) | str(readwrite), got str(all)
```

No message means the settings are valid. You need not read the output, a long list of
Kubernetes resources.

## 8. Deploy

Commit `kplan.yaml` and the directory `building/` (`kplan.yaml`, `kplan.lock.yaml`, `main.k`) and
push. `building/kcl.mod` and `building/kcl.mod.lock` depend on your machine: keep them out of git
(`.gitignore`: `kcl.mod`, `kcl.mod.lock`).

Your GitOps tool renders the instance the same way and deploys it. The lock file guarantees that
it uses exactly the package and platform versions you checked.

## 9. Connect

Inside the cluster, clients reach the broker at `<instance>-broker`, port 1883. From outside,
with `external = True`, at the address the platform gives the broker; ask your platform operator,
or look at the application in your GitOps tool.

A quick test with Mosquitto's command-line clients, one terminal each:

```sh
mosquitto_sub -h <address> -u dashboard -P '<password>' -t 'building/#' -v
mosquitto_pub -h <address> -u sensors -P '<password>' -t building/lobby/temperature -m 21.5
```

The first prints `building/lobby/temperature 21.5`, whichever broker each client landed on.

## 10. Changes

| Change | What to do |
|--------|------------|
| new account | write its password into the store first, then add the account and commit. The brokers restart, one after the other, and know the account. |
| other topics | change and commit; the brokers restart with the new permissions |
| remove an account | remove it and commit; delete its password from the store |
| new password | change it in the store; the brokers read passwords when they start, so restart them (in your GitOps tool) once the new password has reached the cluster. The platform fetches secrets periodically, e.g. every 15 minutes. |
| new package version | Renovate proposes it in a pull request ([below](#updates)). By hand: `kplan versions check` lists newer versions of package and platform; `kplan versions update` takes the newest, `kplan resolve .` checks it; commit |

The brokers restart one at a time: clients of the restarting broker reconnect to the other one.

### Updates

Renovate proposes new package and platform versions in pull requests, and a workflow adds the
lock files and comments on what changes for your instances: see [the application specs
repository](../guides/application-repository.md).

## Next steps

- The package author's view of the same package: [package author tutorial](package-author.md).
- What instances of other packages can set: each package's own configuration (its `...Config`
  schema), plus what every instance can set: [`InstanceConfig`](https://github.com/kplan-k8s/schema/blob/main/docs/reference.md#instanceconfig)
  in the schema reference.
