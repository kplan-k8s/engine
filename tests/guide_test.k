# Executable versions of the examples in docs/guides/package-authoring.md that are not snippets.
import schema

_guideApp = lambda -> schema.Application {
    _a = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { web = schema.ComponentService { units = { web = schema.ServiceUnit {
            image = { repository = "registry.example.com/shop/api", tag = "2.3.1", secret = "registry-pull" }
            ports = {
                http = { port = 8080 }
                metrics = { port = 9090, protocol = "tcp", expose = "no" }
                smtp = { port = 2525, protocol = "tcp", expose = "direct", svcPort = 25, dnsSuffix = "mail" }
                debug = { port = 5005, protocol = "tcp", expose = "hidden" }
            }
            env = {
                LOG_LEVEL = { value = "info" }
                PUBLIC_URL = { resolve = { code = "url" } }
                WEB_URL = { resolve = { code = "component-url", param = "web" } }
                CACHE_HOST = { resolve = { code = "incluster", param = "cache" } }
                FEATURES = { ref = "features" }
            }
            sizing = { memory = "medium", speed = "normal" }
        } } } }
        data = { features = schema.Configuration { value = "a,b" } }
    }
    _a
}

test_guide_ports_example = lambda {
    _rs = render(_guideApp())
    assertConsistent(_rs)
    _svc = find(_rs, "Service", "demo")
    assert [p.name for p in _svc.spec.ports] == ["http", "metrics"] and _svc.spec.type == "ClusterIP"
    assert [p.port for p in _svc.spec.ports] == [80, 9090]
    _lb = find(_rs, "Service", "demo-mail")
    assert _lb.spec.type == "LoadBalancer" and _lb.spec.ports[0].port == 25
    assert len(ofKind(_rs, "Service")) == 2, "hidden port has no Service"
    assert find(_rs, "HTTPRoute", "demo").spec.rules[0].matches[0].path.value == "/"
}

test_guide_env_example = lambda {
    _e = envOf(find(render(_guideApp()), "Deployment", "demo"), "web")
    assert _e.LOG_LEVEL.value == "info"
    assert _e.PUBLIC_URL.value == "https://demo.apps.example.com"
    assert _e.WEB_URL.value == "http://demo"
    assert _e.CACHE_HOST.value == "demo-cache"
    assert _e.FEATURES.valueFrom.configMapKeyRef.name == "demo"
    assert _e.TZ.value == "Europe/Zurich"
}

test_guide_private_registry_example = lambda {
    assert podSpec(find(render(_guideApp()), "Deployment", "demo")).imagePullSecrets == [{ name = "registry-pull" }]
}
