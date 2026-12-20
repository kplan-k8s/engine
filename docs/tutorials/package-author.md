# Tutorial: Creating application packages for KPlan

## 1. Getting started

### Prerequisites

- [KCL](https://www.kcl-lang.io/docs/user_docs/getting-started/install) 0.13 and
  [kplan](https://github.com/kplan-k8s/cli#install).
- A platform to test with, published by your platform operator: its registry URL and version.
  Without one, the
  [reference platform](https://github.com/kplan-k8s/platform-template) does, as below.
- A registry you may publish to.

### Clone the template repository

Packages live in a library: one repository with a directory per package, each published on its
own. Start from a copy of the [package library template](https://github.com/kplan-k8s/package-template):

```sh
git clone https://github.com/kplan-k8s/package-template kplan-tutorial-package
cd kplan-tutorial-package
rm -rf .git && git init        # your own repository, without the template's history
```

## 2. Configuration

Your workspace will initially look like this:

```text
hello/           the template's package; yours replace it
  kplan.yaml       the package manifest: name, version, the schema version it is written for
  main.k           the package
apps/            test instances, not published: like a service owner's repository
Makefile         check, version, release and publish
```

Each package has a directory of its own, named like the package. The main file to configure is
its `kplan.yaml`. It specifies the interface to the rest of the KPlan system; for the first
package of this tutorial, `cyberchef/kplan.yaml`:

```yaml
apiVersion: kplan.io/v1alpha1
kind: KPlanPackage
name: cyberchef
category: tools
version: 11.5.0
spec:
  schema:
    version: 0.1.17
```

`name` is the name the package is published under, `<registry>/tools/cyberchef`, and imported as,
`packages.cyberchef`. `category` (optional) groups packages in the registry and keeps packages of
the same name apart; leave it out for a registry without nested paths, such as Docker Hub. The version is the version of the application: a package version stands
for one image version. `make version P=cyberchef` sets it from the image tag in the package
(see [Publishing](#9-publishing)).

The schema version is the one the package is written for. Platforms render it with any newer
schema that is still compatible with it, so it stays until the package needs something newer.
Current versions: https://github.com/kplan-k8s/schema/releases

# Your first application: Cyberchef

## 1. The application

Let's begin with a useful but very easy to deploy application - 
[CyberChef](https://github.com/gchq/cyberchef), the Cyber Swiss Army Knife - 
a web app for encryption, encoding, compression and data analysis.

## 2. Your task

As application package author, you establish the **what** of the application:

- what it is
- what parts it is made up of
- what it needs

In contrast, the instance owner wishing to run your application specifies the **where** (where does
the application get from what it needs).

## 3. The package structure

KPlan packages are modules written in the [KCL](https://www.kcl-lang.io/docs/user_docs/getting-started/intro) language. It is a language optimised to describe configurations.

A package usually looks like this:

```kcl
import schema
import engine

schema AppConfig(schema.InstanceConfig):

metadata = schema.Metadata {}

application = lambda config: AppConfig -> schema.Application {
    application = schema.Application {
        metadata = metadata
        components = {}
    }
    application
}

pkg = lambda config: AppConfig, settings: schema.PlatformSettings -> any {
    engine.render( application( config ), settings, config )
}
```

## 4. Fill in the details

CyberChef needs no configuration, so it has no config schema.

The metadata provides information about the application to the instance owner. It is defined at
the top level of the module, so that it is known without an instance configuration:
`kplan describe` shows it to service owners. The application refers to it
(`metadata = metadata`):

```kcl
metadata = schema.Metadata {
    name = "cyberchef"
    owner = "kplan"
    contact = "kplan@example.com"
}
```

`components` defines the parts, the application is made of, primarily the container, its network ports and storage. CyberChef does not need any storage, it can be kept very simple:

```kcl
components = {
    (metadata.name) = schema.ComponentService {
        units = {
            (metadata.name) = schema.ServiceUnit {
                image = {
                    repository = "ghcr.io/gchq/cyberchef"
                    tag = "11.5.0"
                }
                ports = {
                    http = { port = 8080, protocol = "http" }
                }
                health = {
                    readiness = { http = "/" }
                }
            }
        }
    }
}
```

- **ComponentService**: keeps the application running; in Kubernetes terms a Deployment.
- **ServiceUnit**: a container in its pod, with storage and network.
- **image**: specifies the container image to be executed, including its tag defining the correct version
- **ports**: the network ports where the application expects incoming requests
- **health**: the sensors used by the manager to figure out if the application is operating as it should

More complex applications require additional components and services. They all get specified in this structure - for a more advanced example see [the next chapter](#packaging-a-highly-available-mqtt-broker).

## 5. Putting it all together

The complete package. Save it as `cyberchef/main.k`, next to the package's `kplan.yaml`. In
package names, use `_` instead of `-`.

```kcl
import schema
import engine

metadata = schema.Metadata {
    name = "cyberchef"
    owner = "kplan"
    contact = "kplan@example.com"
}

application = lambda -> schema.Application {
    application = schema.Application {
        metadata = metadata
        components = {
            (metadata.name) = schema.ComponentService {
                units = {
                    (metadata.name) = schema.ServiceUnit {
                        image = {
                            repository = "ghcr.io/gchq/cyberchef"
                            tag = "11.5.0"
                        }
                        ports = {
                            http = { port = 8080, protocol = "http" }
                        }
                        health = {
                            readiness = { http = "/" }
                        }
                    }
                }
            }
        }
    }
    application
}

pkg = lambda settings: schema.PlatformSettings -> any {
    engine.render( application(), settings, None )
}
```

## 6. Preparing for testing

A package is tested with instances in `apps/`, laid out like a service owner's repository.

The template repository already contains `apps/kplan.yaml`, which names the platform for all
test instances, with demo platform settings from the official registry:

```yaml
apiVersion: kplan.io/v1alpha1
kind: KPlan
spec:
  platform: { type: oci, url: ghcr.io/kplan-k8s/platforms/reference, version: 0.2.0 }
```

For more specific tests, replace it with the link you get from your platform operator.

Each test instance has a directory in `apps/` with its own `kplan.yaml`, naming the package to
test. Create `apps/cyberchef/kplan.yaml`; the package comes from your working copy, relative to
the file:

```yaml
apiVersion: kplan.io/v1alpha1
kind: KPlan
spec:
  package: { type: path, url: ../../cyberchef }
```

No lock file and no `kcl.mod` to write: `kplan run` in the next step takes care of them.

## 7. A test drive

Create the instance, `apps/cyberchef/main.k`:

```kcl
import packages.cyberchef as pkg
import platform

pkg.pkg( platform.settings )
```

Then render the instance:

```sh
kplan run apps/cyberchef
```

It downloads the other KPlan elements, schema, engine, and platform, checks that they and your
package agree on the same versions, and prints the Kubernetes resources of the instance.

Packages may have tests of their own: `*_test.k` files in the package's directory, which call
its `application` and check the model, e.g. `cyberchef/cyberchef_test.k`:

```kcl
test_port = lambda {
    _app = application()
    assert _app.components.cyberchef.units.cyberchef.ports.http.port == 8080
}
```

`kplan package-test apps/cyberchef` runs them with `kcl test`, against the modules of the
test instance; `make check` does so for every package with tests. They are not published.

Congratulations! You successfully created your first KPlan application package.

# A music player: Navidrome

## 1. The application

Our next application is [Navidrome](https://www.navidrome.org/), a personal streaming service.
It has a bit higher complexity as it requires some configuration and access to disk storage.

## 2. Configuration by instance owners

Navidrome needs storage for its music, which the instance owner provides, and lets the instance
owner set a scrobbler URL.

## 3. Persistence

KPlan provides a simple mechanism for package authors to specify these requirements, in the
package's metadata:

```kcl
metadata = schema.Metadata {
    name = "navidrome"
    owner = "kplan"
    persistence = {
        work = schema.PersistenceSpecs { pattern = "objects", size = "1Gi" }
        cache = schema.PersistenceSpecs { pattern = "cache", optional = True }
        music = schema.PersistenceSpecs { pattern = "import" }
        media = schema.PersistenceSpecs { pattern = "import", multiple = True }
    }
}
```

- **PersistenceSpecs**: the structure to convey the types and sizes of persistent storage the application requires. These specifications do not allocate any volumes by themself but serve as a guide to the instance owner.
- **pattern**: different data has different access patterns. It translates to different storage classes
  to which the platform operator can assign an appropriate storage technology.
  - config: read once at startup, very infrequent access;
  - database: very frequent r/w access, not suitable for remote filesystems;
  - cache: ephemeral data with frequent reads, less writes;
  - cachestore: data with frequent reads, less writes, loss impacts only speed;
  - objects: frequent r/w access;
  - objectstore: mostly reads;
  - logs: sequential writes;
  - filestore: generated files shared with other consumers;
  - import: read files created somewhere else.
- **optional**: if True, the volume does not necessarily need to be allocated
- **multiple**: if True, the instance owner can define multiple volumes, here for additional
  media collections.

The package author specifies where the volumes are mounted to be accessible to the application.
The volume names must match the PersistenceSpecs:

```kcl
storage = {
    work = { mountPath = "/data" }
    cache = { mountPath = "/cache" }
    music = { mountPath = "/music" }
    media = { mountPath = "/media", readOnly = True }
}
```

## 4. Configuration by instance owner

To expose other configurable items, a package author uses the InstanceConfig schema.

```kcl
schema ConfigNavidrome(schema.InstanceConfig):
    scrobblerURL?: str
    logLevel?: "error" | "warn" | "info" | "debug" | "trace"
```

The instance owner can, but doesn't have to (indicated by the '?'), set
- a URL to which Navidrome sends scrobble information;
- a log level, one of those Navidrome knows: the union of values shows them to the service owner
  (`kplan describe`), and KCL rejects any other when the instance is rendered.

## 5. Environment variables

```kcl
ND_ENABLEINSIGHTSCOLLECTOR = { value = "True" }
ND_CACHEFOLDER = { value = "/cache" }
ND_BASEURL = {
    resolve = { code = "url" }
}
ND_LOGLEVEL = { value = config.logLevel if config.logLevel else "info" }
if config.scrobblerURL:
    ND_LISTENBRAINZ_BASEURL = { value = config.scrobblerURL }
```

- **value**: set the environment variable to a fixed value; it doesn't have to be a static value 
  as you see for `ND_LOGLEVEL`
- **resolve**: assign a value which is only known at render time, for example the URL to access
  the application which depends on the instance name, potentially the namespace, and even
  platform settings.

## 6. The complete package

Save the package as `navidrome/main.k`, with its `navidrome/kplan.yaml` as for CyberChef
(`name: navidrome`; `make version P=navidrome` sets the version, 0.64.2, from the image tag):

```kcl
import schema
import engine

schema ConfigNavidrome(schema.InstanceConfig):
    scrobblerURL?: str
    logLevel?: "error" | "warn" | "info" | "debug" | "trace"

metadata = schema.Metadata {
    name = "navidrome"
    owner = "kplan"
    persistence = {
        work = schema.PersistenceSpecs { pattern = "objects", size = "1Gi" }
        cache = schema.PersistenceSpecs { pattern = "cache", optional = True }
        music = schema.PersistenceSpecs { pattern = "import" }
        media = schema.PersistenceSpecs { pattern = "import", multiple = True }
    }
}

application = lambda config: ConfigNavidrome -> schema.Application {
    application = schema.Application {
        metadata = metadata
        components = {
            (metadata.name) = schema.ComponentService {
                units = {
                    (metadata.name) = schema.ServiceUnit {
                        image = {
                            repository = "deluan/navidrome"
                            tag = "0.64.2"
                        }
                        env = {
                            ND_ENABLEINSIGHTSCOLLECTOR = { value = "True" }
                            ND_CACHEFOLDER = { value = "/cache" }
                            ND_BASEURL = { resolve = { code = "url" }}
                            ND_LOGLEVEL = { value = config.logLevel if config.logLevel else "info" }
                            if config.scrobblerURL:
                                ND_LISTENBRAINZ_BASEURL = { value = config.scrobblerURL }
                        }
                        ports = {
                            http = { port = 4533, protocol = "http",
                                ingress = { root = { timeout = 180 }}
                            }
                        }
                        health = {
                            startup = { http = "/health" }
                            readiness = { http = "/health" }
                            liveness = { http = "/health" }
                        }
                        storage = {
                            work = { mountPath = "/data" }
                            cache = { mountPath = "/cache" }
                            music = { mountPath = "/music" }
                            media = { mountPath = "/media", readOnly = True }
                        }
                    }
                }
            }
        }
    }
    application
}

pkg = lambda config: ConfigNavidrome, settings: schema.PlatformSettings -> any {
    engine.render( application( config ), settings, config )
}
```

## 7. The application spec for testing

Usually defined by an instance owner, here local to the package to test it. Save it to
`apps/navidrome/main.k`, next to `apps/navidrome/kplan.yaml` with
`package: { type: path, url: ../../navidrome }`.

```kcl
import packages.navidrome as pkg
import platform
import schema

_config = pkg.ConfigNavidrome {
    persistence = {
        work = schema.VolumeExisting { claim = "navidrome-manual" }
        music = schema.VolumeRemote { server = "nfs.example.com", path = "/media/music" }
        media = schema.VolumeSet {
            volumes = {
                audiobooks = schema.VolumeRemote { server = "nfs.example.com", path = "/media/audio-books" }
            }
        }
    }
    scrobblerURL = "http://multi-scrobbler.another-namespace/1/"
}
```

Finally, render the new instance:

```sh
kplan run apps/navidrome
```

# Packaging a highly available MQTT broker

## 1. The goal

Mosquitto cannot form a cluster. It can, however, forward messages to another Mosquitto (a
*bridge*). The package uses that:

```mermaid
flowchart LR
    c1[clients] --> b1[broker]
    c2[clients] --> b2[broker]
    b1 <-- bridge --> hub
    b2 <-- bridge --> hub
```

- Two (or three) **brokers** serve the clients. Clients connect to the brokers' common address
  and **land on any of them**; if one fails, they reconnect to another.
- Each broker forwards all topics to the **hub** and receives all topics from it. The hub only
  relays: a message published on one broker reaches the subscribers on all brokers. The bridges
  never send a message back to where it came from, so nothing loops.
- If the hub restarts, the brokers keep serving their clients; messages between brokers resume
  as soon as the bridges have reconnected (a few seconds). Messages published in that moment may
  not reach clients of other brokers.

Instance owners refer to your package and decide on their specific configuration:
- which accounts exist,
- which topics each may read, and which it may write,
- and whether the broker is reachable from outside the cluster.

Passwords never appear in the configuration: they come from the platform's secret store.

Your package does not mention namespaces, host names, storage classes, CPU or memory figures,
probe timings or the secret store's name. The platform operator decides those, once for all
packages, and the engine applies them.
How often probes run is up to the service owner, with a profile per instance
(`probeTiming`); the numbers come from the platform.

## 2. What instances may configure

A package starts with the settings an instance may choose. They extend
`schema.InstanceConfig`, which already lets instances override availability, sizing and storage.

Offer few settings, in the application's terms. Mosquitto's are the accounts and whether clients
outside the cluster can reach it:

<!-- snippet: examples/packages/mosquitto/mosquitto.k -->
```kcl
# An account of a client. Its password is read from the platform's secret store, at
# "<instance>/<user name>".
schema Account:
    # topics the account may subscribe to; MQTT wildcards (+, #) are allowed
    read: [str] = []
    # topics the account may publish to; a topic in both lists may be used both ways
    write: [str] = []

    check:
        read or write, "an account needs topics to read or write"

# Settings a service owner may change per instance.
schema MosquittoConfig(schema.InstanceConfig):
    # client accounts by user name
    accounts: {str: Account}
    # also reachable from outside the cluster (a load balancer)
    external: bool = False
    # logged besides start-up and errors: "connections" (also the health checks', every few
    # seconds), "messages" also every message, subscription and ping
    log: "quiet" | "connections" | "messages" = "quiet"

    check:
        len(accounts) > 0, "at least one account is required"
        all name in accounts {
            regex.match(name, r"^[a-z0-9]([-a-z0-9]*[a-z0-9])?$")
        }, "user names are lowercase letters, digits and '-'"
        all name in ["bridge", "work"] { name not in accounts }, "the user names 'bridge' and 'work' are reserved"
```

Types and `check` rules are the package's contract with its users: a wrong setting fails when
the instance is rendered, with your message, long before anything is deployed.

## 3. Configuration files

Generate the configuration files from the instance config.

Mosquitto reads one configuration file. Brokers and hub share most of it:

<!-- snippet: examples/packages/mosquitto/mosquitto.k -->
```kcl
# Settings shared by brokers and hub. The configuration is completed by an init container.
_common = lambda log: str -> str {
    "allow_anonymous false\npassword_file /mosquitto/work/passwd\nlog_dest stdout\n" + ("connection_messages false\n" if log == "quiet" else "log_type all\n" if log == "messages" else "")
}

# The brokers: client listener, accounts and their topics, and the bridge to the hub. The init
# container appends the hub's address and the bridge's password to the bridge section.
_brokerConf = lambda log: str -> str {
    _common( log ) + """\
persistence false
acl_file /mosquitto/work/acl
listener 1883

connection hub
remote_username bridge
topic # both 1
"""
}

# The hub: only the brokers connect to it, with the account "bridge". With the volume `retained`
# bound, it saves the retained messages there (every minute and when it stops), so that they
# survive a restart of everything; a restarted broker gets them back from the hub.
_hubConf = lambda log: str, retained: bool -> str {
    _common( log ) + ("persistence true\npersistence_location /mosquitto/data/\nautosave_interval 60\n" if retained else "persistence false\n") + "listener 1883\n"
}

# Topic permissions of the accounts (mosquitto's acl_file format).
_acl = lambda accounts: {str: Account} -> str {
    "".join(["user ${name}\n" + "".join(["topic read ${t}\n" for t in a.read]) + "".join(["topic write ${t}\n" for t in a.write]) + "\n" for name, a in accounts])
}
```

`topic # both 1` is the bridge: all topics, in both directions, with delivery guarantee 1. The
topic permissions are generated from the instance's accounts. For the accounts `sensors` (write
`building/#`) and `dashboard` (read everything), `_acl` produces:

```text
user sensors
topic write building/#

user dashboard
topic read #
```

Two values are missing from the files: the hub's address, which depends on the instance's name,
and the bridge's password, which is a secret. They are added when the broker starts.

## 4. Preparing at start-up

Before the broker starts, a short script runs in the same image (an *init container*). It
completes the configuration and turns the passwords from the secret store into Mosquitto's
password file, with the image's own `mosquitto_passwd`:

<!-- snippet: examples/packages/mosquitto/mosquitto.k -->
```kcl
_brokerInit = """\
set -e
cd /mosquitto/work
cp /mosquitto/config/mosquitto.conf /mosquitto/config/acl .
printf 'address %s:1883\\nremote_password %s\\n' "$HUB_HOST" "$(cat /mosquitto/bridge/bridge)" >> mosquitto.conf
: > passwd
for account in /mosquitto/accounts/*; do
  mosquitto_passwd -c -b - "$(basename "$account")" "$(cat "$account")" >> passwd
done
chmod 0700 mosquitto.conf acl passwd
# as root (a platform without security settings), mosquitto switches to its user 1883
if [ "$(id -u)" = 0 ]; then chown 1883:1883 mosquitto.conf acl passwd; fi
"""
```

The script works only with directories, which section 8 connects to the configuration files
(`/mosquitto/config`), the passwords (`/mosquitto/accounts`, one file per account, and
`/mosquitto/bridge`) and an empty working directory (`/mosquitto/work`). Mosquitto then starts
with the file the script wrote. The hub's script is shorter: it only creates the password file
with the account `bridge`.

## 5. One component, used twice

Brokers and hub run the same image the same way. A small function describes such a
*component*, with the init container and the broker itself as its two *units*:

<!-- snippet: examples/packages/mosquitto/mosquitto.k -->
```kcl
# A component running mosquitto with the configuration its init container prepares.
_mosquitto = lambda name: str, init: str, expose: str, extra: {str:} -> schema.ComponentService {
    _c = schema.ComponentService {
        # the image's user "mosquitto"
        uid = 1883
        gid = 1883
        units = {
            init = schema.InitUnit {
                image = metadata.images.mosquitto
                command = ["sh", "-c", init]
                env = extra
                storage = {
                    "${name}-config" = { mountPath = "/mosquitto/config", readOnly = True }
                    bridge = { mountPath = "/mosquitto/bridge", readOnly = True }
                    work = { mountPath = "/mosquitto/work" }
                } | ({ accounts = { mountPath = "/mosquitto/accounts", readOnly = True } } if name == "broker" else { retained = { mountPath = "/mosquitto/data" } })
            }
            "${name}" = schema.ServiceUnit {
                image = metadata.images.mosquitto
                command = ["/usr/sbin/mosquitto", "-c", "/mosquitto/work/mosquitto.conf"]
                ports = { mqtt = {
                    port = 1883, protocol = "tcp", expose = expose
                    # a reconnecting client returns to the broker that holds its session
                    sessionAffinity = "ClientIP" if name == "broker" else ""
                } }
                sizing = { memory = "small", speed = "normal" }
                health = {
                    readiness = { socket = "mqtt" }
                    liveness = { socket = "mqtt" }
                }
                storage = { work = { mountPath = "/mosquitto/work", readOnly = True } } | ({ retained = { mountPath = "/mosquitto/data" } } if name == "hub" else {})
            }
        }
    }
    _c
}
```

What the package states, and what the platform turns it into:

| The package says | The platform decides |
|------------------|----------------------|
| run as the image's user 1883 | the security rules the instance must meet |
| port `mqtt`, TCP; `expose = "no"` (inside the cluster) or `"direct"` (a load balancer) | the address, the load balancer pool |
| `sessionAffinity = "ClientIP"`: a client returns to the same broker, which keeps its session (subscriptions, queued messages) while it reconnects | whether the client's address reaches the cluster; clients behind one NAT share a broker |
| `sizing`: small memory, normal speed | the actual CPU and memory figures |
| ready and alive when the port accepts connections | how often and how patiently to check |
| `storage`: which data appears in which directory | where it comes from (next section) |

## 6. The application

`application` puts it together for one instance configuration. `metadata` is at the top level,
so `kplan describe` shows it without a configuration. `images` keeps the tag in one place,
where Renovate updates it; `releaseNotes` (`{version}` is the version in the tag) appears in
`describe` and in the update pull requests of the application specs:

<!-- snippet: examples/packages/mosquitto/mosquitto.k -->
```kcl
# Identity and requirements of the package, also for instance owners (kplan describe).
metadata = schema.Metadata {
    name = "mosquitto"
    owner = "team-messaging"
    # the hub's retained messages; without it, they are lost when everything restarts
    persistence = { retained = schema.PersistenceSpecs { pattern = "database", size = "100Mi", optional = True } }
    images = {
        mosquitto = {
            repository = "eclipse-mosquitto"
            tag = "2.1.4-alpine"
            # the release notes of the Mosquitto version the image has
            releaseNotes = "https://github.com/eclipse-mosquitto/mosquitto/releases/tag/v{version}"
        }
    }
}

# The application model, separate from rendering so tests can inspect it (see tests/examples_test.k).
application = lambda config: MosquittoConfig -> schema.Application {
    _aclText = _acl( config.accounts )
    _brokerConfText = _brokerConf( config.log )
    _hubConfText = _hubConf( config.log, "retained" in (config.persistence or {}) )
    _brokers = _mosquitto( "broker", _brokerInit, "direct" if config.external else "no", {
        HUB_HOST = { resolve = { code = "incluster", param = "hub" } }
        # changes with the configuration and the accounts' topics, so that the brokers restart and use them
        CONFIG = { value = crypto.sha256( _brokerConfText + _aclText ) }
    }) | {
        # two brokers on different nodes; "critical" in the instance makes it three
        criticality = "high"
    }
    # changes with the configuration, so that the hub restarts and uses it
    _hub = _mosquitto( "hub", _hubInit, "no", { CONFIG = { value = crypto.sha256( _hubConfText ) } }) | {
        # one hub; never two at once, or brokers would be split between them
        rolling = False
    }
    _accounts = {
        "${name}" = schema.Secret { key = name, volume = "accounts", component = ["broker"] }
        for name, _ in config.accounts
    }
    _app = schema.Application {
        metadata = metadata
        components = {
            broker = _brokers
            hub = _hub
        }
        data = {
            brokerConf = schema.Configuration { value = _brokerConfText, key = "mosquitto.conf", volume = "broker-config", component = ["broker"] }
            brokerAcl = schema.Configuration { value = _aclText, key = "acl", volume = "broker-config", component = ["broker"] }
            hubConf = schema.Configuration { value = _hubConfText, key = "mosquitto.conf", volume = "hub-config", component = ["hub"] }
            # password of the brokers' connection to the hub, at "<instance>/bridge" in the store
            bridge = schema.Secret { volume = "bridge" }
            work = schema.Persistence { volume = schema.VolumeEmpty { maxSize = "10Mi" } }
        } | _accounts
    }
    _app
}
```

- **Availability.** `criticality = "high"` means two brokers, never on the same node;
  instances may raise it to `"critical"` (three). The hub stays single, and is replaced rather
  than updated side by side (`rolling = False`).
- **Finding the hub.** `HUB_HOST` is *resolved* for the instance: `incluster` with `hub` gives
  the hub's address inside the cluster, whatever the instance is called.
- **Restarting on change.** Brokers and hub read their configuration only when they start.
  `CONFIG` carries a fingerprint of it (and, for the brokers, of the accounts' topics): when it
  changes, the pods are restarted, the brokers one after the other.
- **Data.** Configuration items become files in the directories named by their `volume`.
  `Secret` items are fetched from the platform's secret store, at `<instance>/<name>`, and also
  appear as files, one per key; `component` limits who gets them, so the hub never sees the
  clients' passwords. `work` is an empty directory for the init container's output.

The last part is the entry point instances call:

<!-- snippet: examples/packages/mosquitto/mosquitto.k -->
```kcl
pkg = lambda config: MosquittoConfig, settings: schema.PlatformSettings -> any {
    engine.render( application( config ), settings, config )
}
```

## 7. A test instance

As for CyberChef, the instance names its package in `apps/building/kplan.yaml` (`path`,
relative to the file):

```yaml
apiVersion: kplan.io/v1alpha1
kind: KPlan
spec:
  package: { type: path, url: ../../mosquitto }
```

Next to it, `apps/building/main.k`, an instance as an instance owner would write it:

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

Your package is always imported as `packages`, the platform as `platform`, with its settings in
`platform.settings`. Then render the instance:

```sh
kplan run apps/building   # prints what would be deployed
```

The output is a list of Kubernetes resources: the two configuration files, the request for the
secrets, the brokers' and the hub's addresses, and the brokers and the hub themselves. Check what
you decided: two brokers, `HUB_HOST`, the topic permissions,
the files in the right directories.

Change `mosquitto/main.k` and render again, with `kplan run` or simply
`kcl run apps/building/main.k`: the package is read from your working copy every time, and your
editor's KCL support finds the engine and schema through that `kcl.mod`. Run `kplan run`
again when a `kplan.yaml` changes: another platform version to test with, a new schema version.

Commit what makes up the package and its tests:

```text
mosquitto/kplan.yaml  mosquitto/main.k
apps/kplan.yaml  apps/building/kplan.yaml  apps/building/main.k
```

The package has no `kcl.mod`: `make build` writes the one it is published with. The instance's
`kcl.mod` depends on your machine; the template's `.gitignore` keeps it out of git, together with
`build/`.

## 8. When things go wrong

Mistakes in an instance stop the render with your `check` messages:

```text
Check failed on the condition: the user names 'bridge' and 'work' are reserved
```

```text
expected str(read) | str(write) | str(readwrite), got str(all)
```

Mistakes in the package itself are reported the same way, by the schema and the engine: a
storage key that names no data item, a probe on a port that does not exist, a component that
needs more privileges than the platform allows. The
[troubleshooting guide](https://github.com/kplan-k8s/engine/blob/main/docs/guides/troubleshooting.md) lists them with their fixes.

## 9. Publishing

Each package is published on its own, as `<registry>/<category>/<name>:<version>`, and only when you decide
so: merging a change publishes nothing. First the version, from the image tag:

```sh
make check                  # the manifests, every test instance renders (kplan run), the tests pass
make version P=mosquitto    # 2.1.4, the version in the tag of the image eclipse-mosquitto (2.1.4-alpine)
```

The version is the number in the tag, without a prefix of letters or a suffix:
`33.0.10-apache` and `release-1.9.0` give `33.0.10` and `1.9.0`. A change of the package alone,
or a new image of the same version (`-ls200` to `-ls201`), gets a fourth number: `2.1.4.1`.
With images of different tags, mark the one that sets the version, on its line:

```kcl
image = { repository = "nextcloud", tag = "33.0.10-apache" }  # kplan:version
```

Tags that are no release (`latest`, `1.2.3-rc.1`, `RELEASE.2025-06-01T…`) need the version given:
`make version P=<name> V=<version>`. So does the label `release` below, which fails for them.

Then publish it, in one of three ways:

- `make release P=mosquitto` commits the version, tags the commit `messaging/mosquitto/2.1.4`
  (`mosquitto/2.1.4` without a category) and pushes both; the tag starts the workflow that
  publishes the package. A release candidate (`make version P=mosquitto V=2.1.4-rc.1`) is
  published too, but not offered to service owners.
- The label `release` on a pull request: the workflow sets the versions of the packages it
  changes and commits them to the pull request; merged with the label, they are published.
  Merge only after that commit; add the label last.
- The label `release-merge`: the same, and the pull request is merged once its required checks
  pass. Renovate can set it, e.g. on patch updates.

The repository needs some settings for that, on GitHub or Gitea: see the template's [setup
guide](https://github.com/kplan-k8s/package-template/blob/main/docs/setup.md). `kplan
versions check` reports a package whose version is not tagged, or that changed since its tag.

Instance owners refer to the published package by its repository, `<registry>/messaging/mosquitto`, and
version; the [service owner tutorial](https://github.com/kplan-k8s/engine/blob/main/docs/tutorials/service-owner.md) continues from there. If your package is
public, open a pull request to get your repository listed among the
[application package repositories](https://github.com/kplan-k8s/kplan#application-package-repositories).

## 10. A new schema version

A new schema version needs no change to your packages: a package's schema version is the one it
is written for, and platforms render it with any newer schema that is still compatible with it
(each schema release declares how far back that is). `make upgrade` only moves the test
instances to the latest platform in `apps/kplan.yaml`:

```sh
make upgrade                 # the test instances' platform
make check                   # renders the test instances with it
```

Raise a package's schema version when it needs something newer, e.g. a new kind of data item,
and give it a new version (the next fourth number, `2.1.4.1`, with `make version P=mosquitto`):
its users then need a platform whose engine renders that schema. When a schema release breaks
compatibility, `make check` fails for the packages written for an older schema; adapt them one
after the other.

# Next steps

- The [package authoring guide](https://github.com/kplan-k8s/engine/blob/main/docs/guides/package-authoring.md) covers everything else a package
  can describe: web applications and their routes, databases and caches from the platform,
  persistent storage, scheduled jobs, permissions.
- The [configuration model](https://github.com/kplan-k8s/engine/blob/main/docs/concepts/configuration-model.md) explains how package, instance
  and platform settings combine.
