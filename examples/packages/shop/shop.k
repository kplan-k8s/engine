# Advanced package: several components, configuration, secrets, persistence, managed services,
# custom ingress rules and RBAC.
import schema
import engine
import crs

schema ShopConfig(schema.InstanceConfig):
    # log level: the shop's own values
    logLevel: "debug" | "info" | "warn" = "info"
    # a new volume of the default size unless the instance binds another one
    persistence?: {str: schema.PersistenceVolumeTypes} = { uploads = schema.VolumeRequest {} }

# Identity and requirements of the package, also for instance owners (kplan describe).
metadata = schema.Metadata {
    name = "shop"
    owner = "team-shop"
    intendedStage = "prod"
    # Storage requirements the package declares; the platform maps `pattern` to a storage class.
    persistence = {
        uploads = schema.PersistenceSpecs { pattern = "objects", size = "10Gi" }
    }
    # handlers this package was developed with, for instance owners and platform operators
    customResourceHandlers = {
        monitoring = { version = "0.0.1", url = "https://example.com/kplan/handlers/monitoring" }
    }
    # the images, from a private registry; the units take them from here
    images = {
        api = { repository = "registry.example.com/shop/api", tag = "2.3.1", secret = "registry-pull" }
        worker = { repository = "registry.example.com/shop/worker", tag = "2.3.1", secret = "registry-pull" }
    }
}

# The application model, separate from rendering so tests can inspect it (see tests/examples_test.k).
application = lambda config: ShopConfig -> schema.Application {
    _app = schema.Application {
        metadata = metadata
        components = {
            web = schema.ComponentService {
                criticality = "high"
                units = {
                    migrate = schema.InitUnit {
                        image = metadata.images.api
                        args = ["migrate"]
                    }
                    web = schema.ServiceUnit {
                        image = metadata.images.api
                        ports = {
                            http = {
                                port = 8080
                                ingress = {
                                    api = schema.HttpRoute {
                                        prefix = "/api"
                                        backendPrefix = "/"
                                        timeout = 30
                                        headers = [{ action = "set", name = "X-Forwarded-Prefix", value = "/api" }]
                                    }
                                }
                            }
                            metrics = { port = 9090, protocol = "tcp", expose = "no" }
                        }
                        env = {
                            PUBLIC_URL = { resolve = { code = "url" } }
                            FEATURES = { ref = "features" }
                        }
                        sizing = { memory = "medium", speed = "normal" }
                        health = {
                            startup = { http = { path = "/healthz", port = "http" }, budget = 120 }
                            readiness = { http = { path = "/ready", port = "http" } }
                            liveness = { socket = "http" }
                        }
                        storage = {
                            uploads = { mountPath = "/var/lib/shop/uploads" }
                            settings = { mountPath = "/etc/shop", readOnly = True }
                        }
                    }
                }
            }
            worker = schema.ComponentWorker {
                units = {
                    worker = schema.ExecutableUnit {
                        image = metadata.images.worker
                        sizing = { memory = "small" }
                        health = { liveness = { command = ["/bin/worker", "--health"] } }
                    }
                }
            }
            migrate = schema.ComponentTask {
                runOnDeploy = True
                units = {
                    migrate = schema.ExecutableUnit {
                        image = metadata.images.worker
                        args = ["migrate"]
                    }
                }
            }
            cleanup = schema.ComponentTask {
                schedule = "30 2 * * *"
                units = {
                    cleanup = schema.ExecutableUnit {
                        image = metadata.images.worker
                        args = ["cleanup", "--older-than=30d"]
                    }
                }
            }
        }
        data = {
            features = schema.Configuration { value = "checkout,wishlist" }
            settings = schema.Configuration { value = "log_level = \"${config.logLevel}\"", key = "shop.toml", volume = "settings" }
            paymentKey = schema.Secret { env = "PAYMENT_API_KEY", component = ["web", "worker"] }
        }
        services = {
            db = schema.Database {
                type = "postgresql"
                env = { DB_HOST = "server", DB_PORT = "port", DB_NAME = "database", DB_USER = "username", DB_PASSWORD = "password" }
                component = ["web", "worker", "cleanup"]
            }
            cache = schema.Redis {
                env = { REDIS_URL = "url" }
                component = ["web", "worker"]
            }
        }
        security = {
            access = schema.SecurityAccess {
                resources = ["configmaps"]
                actions = ["get", "list", "watch"]
            }
        }
        customResources = {
            # schema of the platform's ServiceMonitor handler, which finds the Service of the port
            metrics = crs.ServiceMonitor { component = "web", port = "metrics" }
            # plain form (expert feature): no handler, `spec` as given
            alerts = schema.CustomResourceExpert {
                apiVersion = "monitoring.coreos.com/v1"
                kind = "PrometheusRule"
                labels = { release = "prometheus" }
                spec = { groups = [{ name = "shop", rules = [{ alert = "ShopCheckoutErrors", expr = "rate(shop_checkout_errors_total[5m]) > 0.1", "for" = "10m" }] }] }
            }
        }
    }
    _app
}

# Entry point used by instances: render all manifests as a YAML stream.
pkg = lambda config: ShopConfig, settings: schema.PlatformSettings -> any {
    engine.render( application( config ), settings, config )
}
