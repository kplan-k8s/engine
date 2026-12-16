import schema
import .handlers

settings = schema.PlatformSettings {
    defaultNamespace = "apps"
    stage = "prod"
    persistence = { objects = "fast-rwo", database = "fast-rwo", logs = "" }
    storageClass = "standard"
    vendorLabel = "example.com"
    commonLabels = { "example.com/managed-by" = "kplan" }
    commonAnnotations = {}
    revisionHistoryLimit = 3
    timezone = "Europe/Zurich"
    security = {
        level = "baseline"
        namespaces = { "monitoring|kube-.*" = "privileged" }
    }
    networking = {
        ingress = {
            prod = { name = "gw", namespace = "gateway", section = "https", domain = "apps.example.com" }
            eval = { name = "gw-eval", namespace = "gateway", section = "", domain = "eval.example.com" }
        }
        rangeHosts = "10.0.0.0/16"
        rangeServices = "10.96.0.0/12"
    }
    probes = {
        normal = { interval = 10, timeout = 2, failures = 3, startupFailures = 60, delay = 0 }
        # InstanceConfig.probeTiming "relaxed": for applications that log every probe
        relaxed = { interval = 30, livenessInterval = 120 }
    }
    sizingCPU = {
        economic = { request = "50m", limit = "500m" }
        normal = { request = "100m", limit = "1" }
        fast = { request = "250m", limit = "2" }
        power = { request = "1", limit = "4" }
    }
    sizingRAM = {
        tiny = { request = "64Mi", limit = "64Mi" }
        small = { request = "128Mi", limit = "128Mi" }
        medium = { request = "256Mi", limit = "256Mi" }
        large = { request = "512Mi", limit = "512Mi" }
        xlarge = { request = "1Gi", limit = "1Gi" }
    }
    secretProviders = { vault = { refreshInterval = "15m" } }
    email = { server = { server = "smtp.example.com", port = 587 } }
    ldapServer = { server = "ldap.example.com" }
    databases = {
        postgresql = { server = "pg.db.svc", port = 5432 }
        mariadb = { server = "maria.db.svc", port = 3306 }
    }
    redis = { repository = "redis", tag = "7.2" }
    memcached = { repository = "memcached", tag = "1.6" }
    nettool = { repository = "nicolaka/netshoot", tag = "latest" }
    authentication = { issuerBase = "https://sso.example.com/realms/", scopes = ["openid", "profile"] }
    customResources = handlers.customResources( {
        monitoring.settings.selectorLabels = { release = "kube-prometheus" }
    } )
}
