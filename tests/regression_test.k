# Regression tests: one test per fixed defect.
import schema

# HTTPRoute parentRefs must use Gateway API field `sectionName`, not `section`.
test_httproute_parentref_uses_sectionName = lambda {
    _ref = find(render(webApp()), "HTTPRoute", "demo").spec.parentRefs[0]
    assert _ref.sectionName == "https", "expected sectionName=https, got ${_ref}"
    assert "section" not in _ref, "unknown field 'section' must not be emitted"
}

# the SMTP password key fetched by the ExternalSecret must match the key read by the container.
test_email_password_key_consistent = lambda {
    _app = webApp() | {
        services = { mail = schema.EMailSettings { sender = "Demo <demo@example.com>", env = { SMTP_USER = "username", SMTP_PASS = "password" } } }
    }
    _rs = renderWith(_app, { email = settings.email | { server = { server = "smtp.example.com", port = 25, credentials = {} } } })
    _keys = [d.secretKey for d in find(_rs, "ExternalSecret", "demo").spec.data]
    assert _keys == ["smtpUser", "smtpPassword"], "unexpected ExternalSecret keys ${_keys}"
    assertConsistent(_rs)
}

# env vars for managed Redis/Memcached must point at the Service that is actually generated,
# whatever key the service has in `services` and however many components the app has.
test_managed_redis_host_matches_service_single_component = lambda {
    _app = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { worker = schema.ComponentWorker { units = { worker = { image = image } } } }
        services = { cache = schema.Redis { env = { REDIS_HOST = "server", REDIS_URL = "url" } } }
    }
    _rs = render(_app)
    _env = envOf(find(_rs, "Deployment", "demo-worker"), "worker")
    assert _env.REDIS_HOST.value in names(_rs, "Service"), "REDIS_HOST=${_env.REDIS_HOST.value} but Services are ${names(_rs, 'Service')}"
    assert _env.REDIS_URL.value == "redis://${_env.REDIS_HOST.value}:6379"
}

test_managed_redis_and_memcached_host_match_service_custom_names = lambda {
    _app = webApp() | {
        services = {
            cache = schema.Redis { env = { REDIS_HOST = "server" } }
            sessions = schema.Memcached { env = { MC_HOST = "server" } }
        }
    }
    _rs = render(_app)
    _env = envOf(find(_rs, "Deployment", "demo-web"), "web")
    assert _env.REDIS_HOST.value in names(_rs, "Service"), "REDIS_HOST=${_env.REDIS_HOST.value} but Services are ${names(_rs, 'Service')}"
    assert _env.MC_HOST.value in names(_rs, "Service"), "MC_HOST=${_env.MC_HOST.value} but Services are ${names(_rs, 'Service')}"
    assertConsistent(_rs)
}

# Existing naming for the common case must not change: services key "redis" -> "<instance>-redis".
test_managed_redis_default_name_unchanged = lambda {
    _rs = render(webApp() | { services = { redis = schema.Redis { env = { REDIS_HOST = "server" } } } })
    assert envOf(find(_rs, "Deployment", "demo-web"), "web").REDIS_HOST.value == "demo-redis"
    find(_rs, "Service", "demo-redis")
}

# ConfigMap volumes must reference the ConfigMap that holds the data, and mounts must use the volume name.
test_configmap_volume_name_and_reference = lambda {
    _app = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { web = schema.ComponentService { units = { web = schema.ServiceUnit {
            image = image, ports = { http = { port = 8080 } }, storage = { cfgfile = { mountPath = "/etc/app" } }
        } } } }
        data = {
            loglevel = schema.Configuration { value = "info", env = "LOG_LEVEL" }
            cfgfile = schema.Configuration { value = "a: 1", volume = "cfg" }
        }
    }
    _rs = render(_app)
    assertConsistent(_rs)
    _vol = [v for v in podSpec(find(_rs, "Deployment", "demo")).volumes if v.name == "cfg"][0]
    assert "cfgfile" in find(_rs, "ConfigMap", _vol.configMap.name).data
}

# `ref` to a Configuration that lives in a suffixed ConfigMap must use that ConfigMap's name.
test_env_ref_to_configuration_uses_generated_configmap_name = lambda {
    _app = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { web = schema.ComponentService { units = { web = schema.ServiceUnit {
            image = image, ports = { http = { port = 8080 } }, env = { CFG = { ref = "cfgfile" } }
        } } } }
        data = {
            loglevel = schema.Configuration { value = "info", env = "LOG_LEVEL" }
            cfgfile = schema.Configuration { value = "a: 1", volume = "cfg" }
        }
    }
    assertConsistent(render(_app))
}

# Service naming must count the service units of the component being named, not of the first
# component. Previously both units of `demo` were named "demo" (duplicate Service) because the first
# component (`other`) has a single unit.
test_service_name_uses_own_component_units = lambda {
    _app = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = {
            other = schema.ComponentService { units = { other = webUnit() } }
            demo = schema.ComponentService { units = {
                app = webUnit()
                admin = schema.ServiceUnit { image = image, ports = { admin = { port = 9090, expose = "no" } } }
            } }
        }
    }
    _rs = render(_app)
    assertConsistent(_rs)
    assert sorted(names(_rs, "Service")) == ["demo-admin", "demo-app", "demo-other"], "${names(_rs, 'Service')}"
}

# when the platform has no ingress for the stage, the HTTPRoute must use the same fallback gateway
# as the hostname (the `eval` entry), not an undefined one.
test_httproute_gateway_fallback_consistent_with_hostname = lambda {
    _rs = renderWith(webApp(), { stage = "dev" })
    _route = find(_rs, "HTTPRoute", "demo")
    assert _route.spec.hostnames == ["demo.eval.example.com"]
    assert _route.spec.parentRefs[0].name == "gw-eval", "parentRef ${_route.spec.parentRefs[0]}"
}

# Image.secret is part of the contract but was silently dropped.
test_image_pull_secret_emitted = lambda {
    _app = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { web = schema.ComponentService { units = { web = schema.ServiceUnit {
            image = image | { secret = "regcred" }, ports = { http = { port = 8080 } }
        } } } }
    }
    _spec = podSpec(find(render(_app), "Deployment", "demo"))
    assert _spec.imagePullSecrets == [{ name = "regcred" }], "imagePullSecrets=${_spec.imagePullSecrets}"
}

# VolumeEmpty.maxSize was silently dropped.
test_emptydir_max_size_emitted = lambda {
    _app = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { web = schema.ComponentService { units = { web = schema.ServiceUnit {
            image = image, ports = { http = { port = 8080 } }, storage = { scratch = { mountPath = "/tmp" } }
        } } } }
        data = { scratch = schema.Persistence { volume = schema.VolumeEmpty { maxSize = "1Gi" } } }
    }
    _vol = [v for v in podSpec(find(render(_app), "Deployment", "demo")).volumes if v.name == "scratch"][0]
    assert _vol.emptyDir == { sizeLimit = "1Gi" }, "emptyDir=${_vol.emptyDir}"
}

# HttpRoute.headers was silently dropped.
test_httproute_headers_emitted = lambda {
    _app = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { web = schema.ComponentService { units = { web = schema.ServiceUnit {
            image = image
            ports = { http = { port = 8080, ingress = {
                api = schema.HttpRoute { prefix = "/api", headers = [{ action = "set", name = "X-Env", value = "prod" }, { action = "add", name = "X-A", value = "1" }] }
            } } }
        } } } }
    }
    _rule = find(render(_app), "HTTPRoute", "demo").spec.rules[0]
    assert _rule.filters == [{
        type = "RequestHeaderModifier"
        requestHeaderModifier = { set = [{ name = "X-Env", value = "prod" }], add = [{ name = "X-A", value = "1" }] }
    }], "filters=${_rule.filters}"
}

# An explicit Configuration `name` is the full ConfigMap name; `volume` only names the pod volume,
# which a storage key may reference directly (the key is not a data item).
test_configmap_explicit_name_with_volume = lambda {
    _app = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { web = schema.ComponentService { units = { web = schema.ServiceUnit {
            image = image, ports = { http = { port = 8080 } }, storage = { configmaps = { mountPath = "/etc/app" } }
        } } } }
        data = {
            special = schema.Configuration { value = "not important", volume = "configmaps", name = "app-special" }
            other = schema.Configuration { value = "info", env = "LOG_LEVEL" }
        }
    }
    _rs = render(_app)
    assertConsistent(_rs)
    assert names(_rs, "ConfigMap") == ["app-special", "demo"], "${names(_rs, 'ConfigMap')}"
    _d = find(_rs, "Deployment", "demo")
    assert [v for v in podSpec(_d).volumes if v.name == "configmaps"] == [{ name = "configmaps", configMap = { name = "app-special", defaultMode = 420 } }]
    assert containers(_d)[0].volumeMounts == [{ mountPath = "/etc/app", name = "configmaps" }], "${containers(_d)[0].volumeMounts}"
}

# A storage key may mount a sub path of a data item without a data item of its own; the pod must
# define the volume even if it is only mounted through sub paths.
test_subpath_mount_without_own_data_item = lambda {
    _app = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { web = schema.ComponentService { units = { web = schema.ServiceUnit {
            image = image, ports = { http = { port = 8080 } }, storage = {
                logs = { mountPath = "/var/log/app", subpath = { volume = "files", path = "logs" } }
                cache = { mountPath = "/var/cache/app", subpath = { volume = "files" } }
            }
        } } } }
        data = { files = schema.Persistence { volume = schema.VolumeEmpty {} } }
    }
    _rs = render(_app)
    assertConsistent(_rs)
    _d = find(_rs, "Deployment", "demo")
    assert podSpec(_d).volumes == [{ name = "files", emptyDir = {} }], "${podSpec(_d).volumes}"
    assert containers(_d)[0].volumeMounts == [
        { mountPath = "/var/log/app", name = "files", subPath = "logs" }
        { mountPath = "/var/cache/app", name = "files", subPath = "cache" }
    ], "${containers(_d)[0].volumeMounts}"
}

# A subpath of a Configuration volume mounts a single file; the mount uses the pod volume name.
test_subpath_of_configuration_volume = lambda {
    _app = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { web = schema.ComponentService { units = { web = schema.ServiceUnit {
            image = image, ports = { http = { port = 8080 } }, storage = {
                conf = { mountPath = "/etc/app/app.yaml", subpath = { volume = "settings", path = "app.yaml" } }
            }
        } } } }
        data = { settings = schema.Configuration { value = "a: 1", key = "app.yaml", volume = "cfg" } }
    }
    _rs = render(_app)
    assertConsistent(_rs)
    assert containers(find(_rs, "Deployment", "demo"))[0].volumeMounts == [{ mountPath = "/etc/app/app.yaml", name = "cfg", subPath = "app.yaml" }]
}

# Configuration items without `volume` share the instance ConfigMap, but each mounted item gets a
# volume of its own, named after the item ('_' -> '-'), that holds only its key.
test_configmap_items_without_volume_have_own_volumes = lambda {
    _app = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { web = schema.ComponentService { units = { web = schema.ServiceUnit {
            image = image, ports = { http = { port = 8080 } }, storage = { key_a = { mountPath = "/etc/a" }, key_b = { mountPath = "/etc/b" } }
        } } } }
        data = {
            key_a = schema.Configuration { value = "a" }
            key_b = schema.Configuration { value = "b", key = "b.conf" }
            unmounted = schema.Configuration { value = "c" }
        }
    }
    _rs = render(_app)
    assertConsistent(_rs)
    _d = find(_rs, "Deployment", "demo")
    assert podSpec(_d).volumes == [
        { name = "key-a", configMap = { name = "demo", defaultMode = 420, items = [{ key = "key_a", path = "key_a" }] } }
        { name = "key-b", configMap = { name = "demo", defaultMode = 420, items = [{ key = "b.conf", path = "b.conf" }] } }
    ], "${podSpec(_d).volumes}"
    assert containers(_d)[0].volumeMounts == [{ mountPath = "/etc/a", name = "key-a" }, { mountPath = "/etc/b", name = "key-b" }], "${containers(_d)[0].volumeMounts}"
}

# Volumes named after Persistence items are valid Kubernetes names, too; the claim keeps its name.
test_persistence_volume_name_from_data_name = lambda {
    _app = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { web = schema.ComponentService { units = { web = schema.ServiceUnit {
            image = image, ports = { http = { port = 8080 } }, storage = { my_data = { mountPath = "/data" } }
        } } } }
        data = { my_data = schema.Persistence { volume = schema.VolumeEmpty {} } }
    }
    _rs = render(_app)
    assertConsistent(_rs)
    _d = find(_rs, "Deployment", "demo")
    assert [v.name for v in podSpec(_d).volumes] == ["my-data"]
    assert containers(_d)[0].volumeMounts == [{ mountPath = "/data", name = "my-data" }]
}
