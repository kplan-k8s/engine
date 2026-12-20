# Highly available MQTT broker (Eclipse Mosquitto) using the bridge pattern: several brokers
# serve the clients, and each bridges all topics to a hub, which relays them to the others.
# Clients connect to any broker and receive every message, whichever broker it arrived at.
import crypto
import regex
import schema
import engine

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

# Writes the final configuration and the password file into /mosquitto/work, readable only by
# mosquitto itself.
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

_hubInit = """\
set -e
cd /mosquitto/work
cp /mosquitto/config/mosquitto.conf .
mosquitto_passwd -c -b - bridge "$(cat /mosquitto/bridge/bridge)" > passwd
chmod 0700 mosquitto.conf passwd
# as root (a platform without security settings), mosquitto switches to its user 1883, which
# needs its files and the volume retained
if [ "$(id -u)" = 0 ]; then chown 1883:1883 mosquitto.conf passwd; fi
if [ "$(id -u)" = 0 ] && [ -d /mosquitto/data ]; then chown 1883:1883 /mosquitto/data; fi
"""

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

# Entry point used by instances: render all manifests as a YAML stream.
pkg = lambda config: MosquittoConfig, settings: schema.PlatformSettings -> any {
    engine.render( application( config ), settings, config )
}
