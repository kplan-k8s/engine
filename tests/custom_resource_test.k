# Custom resources: resources the engine does not generate, with the metadata of the instance.
import engine
import runtime
import schema
import crs

_withCustom = lambda custom: {str:} -> schema.Application {
    _a = webApp()
    _a.customResources = custom
    _a
}

_alerts = schema.CustomResourceExpert {
    apiVersion = "monitoring.coreos.com/v1"
    kind = "PrometheusRule"
    labels = { release = "prometheus", app = "other" }
    annotations = { "argocd.argoproj.io/sync-wave" = "1" }
    spec = { groups = [{ name = "demo", rules = [{ alert = "Down", expr = "up == 0" }] }] }
}

test_custom_resource_gets_instance_metadata = lambda {
    _rs = render(_withCustom({ alerts = _alerts }))
    assertConsistent(_rs)
    _r = find(_rs, "PrometheusRule", "demo-alerts")
    assert _r.apiVersion == "monitoring.coreos.com/v1"
    assert _r.metadata.namespace == "apps"
    assert _r.metadata.labels.release == "prometheus"
    # common and selector labels take precedence over labels of the package
    assert _r.metadata.labels.app == "demo"
    assert _r.metadata.labels["app.kubernetes.io/instance"] == "demo"
    assert _r.metadata.annotations["argocd.argoproj.io/sync-wave"] == "1"
    assert _r.spec.groups[0].rules[0].alert == "Down"
}

test_custom_resource_name_and_top_level_fields = lambda {
    _rs = render(_withCustom({
        a = schema.CustomResourceExpert { apiVersion = "v1", kind = "ConfigMap", advancedDict = { data = { x = "1" } } }
        b = schema.CustomResourceExpert { apiVersion = "v1", kind = "ConfigMap", name = "fixed", advancedDict = { data = { y = "2" } } }
    }))
    assert find(_rs, "ConfigMap", "demo-a").data == { x = "1" }
    assert find(_rs, "ConfigMap", "fixed").data == { y = "2" }
    assert "spec" not in find(_rs, "ConfigMap", "fixed")
}

test_custom_resource_must_not_duplicate_a_generated_resource = lambda {
    _msg = runtime.catch(lambda {
        render(_withCustom({ x = schema.CustomResourceExpert { apiVersion = "v1", kind = "Service", name = "demo", spec = {} } }))
    })
    assert "resource 'Service/demo' is generated more than once" in _msg, _msg
}

test_custom_resource_name_length = lambda {
    _msg = runtime.catch(lambda {
        render(_withCustom({ "a-very-long-key-for-a-custom-resource-that-exceeds-the-limit-x" = _alerts }))
    })
    assert "custom resource name 'demo-a-very-long-key" in _msg and "exceeds 63 characters" in _msg, _msg
}

# --- custom resource handlers of the platform --------------------------------------------------

_monitored = lambda spec: {str:} -> schema.Application {
    _a = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { web = schema.ComponentService { units = { web = schema.ServiceUnit {
            image = image
            ports = { http = { port = 8080 }, metrics = { port = 9090, protocol = "tcp", expose = "no" } }
        } } } }
        customResources = { metrics = schema.CustomResourceExpert { apiVersion = "monitoring.coreos.com/v1", kind = "ServiceMonitor", spec = spec } }
    }
    _a
}

# The application of _monitored with a ServiceMonitor in the handler's schema instead.
_monitoredTyped = lambda sm: crs.ServiceMonitor -> schema.Application {
    _a = _monitored({})
    _a.customResources = { metrics = sm }
    _a
}

# A minimal handler for tests: renders one ConfigMap-like resource per custom resource.
_testHandler = lambda api: int, kinds: [str] -> schema.CustomResourceHandler {
    _h = schema.CustomResourceHandler {
        handler = lambda -> {str:} {
            {
                getAPI = lambda -> int { api }
                kinds = lambda -> [str] { kinds }
                render = lambda instance: any, app: any, key: str, resource: any, settings: {str:} -> [{str:}] {
                    [{ apiVersion = resource.apiVersion, kind = resource.kind, data = { handled = "yes" } }]
                }
                checkSettings = lambda settings: {str:} -> bool { not settings.invalid }
            }
        }
    }
    _h
}

test_handler_renders_custom_resource = lambda {
    _rs = render(_monitored({ component = "web", port = "metrics", interval = "15s" }))
    assertConsistent(_rs)
    _sm = find(_rs, "ServiceMonitor", "demo-metrics")
    assert _sm.metadata.namespace == "apps"
    # label from the handler settings of the platform
    assert _sm.metadata.labels.release == "kube-prometheus"
    assert _sm.metadata.labels["app.kubernetes.io/instance"] == "demo"
    # selects the Service generated for the port
    _svc = find(_rs, "Service", "demo")
    assert all k, v in _sm.spec.selector.matchLabels { _svc.metadata.labels[k] == v }
    assert _sm.spec.endpoints == [{ port = "metrics", path = "/metrics", interval = "15s" }]
}

test_handler_validates_spec = lambda {
    _interval = runtime.catch(lambda { render(_monitored({ component = "web", port = "metrics", interval = "fast" })) })
    assert "interval 'fast' is not a duration" in _interval, _interval
    _port = runtime.catch(lambda { render(_monitored({ component = "web", port = "prom" })) })
    assert "ServiceMonitor 'metrics': unit 'web' of component 'web' has no port 'prom' (available: http, metrics)" in _port, _port
    _unknown = runtime.catch(lambda { render(_monitored({ component = "web", port = "metrics", scheme = "https" })) })
    assert "No attribute named 'scheme'" in _unknown, _unknown
}

test_handler_output_is_completed_by_the_engine = lambda {
    _a = webApp()
    _a.customResources = { x = schema.CustomResourceExpert { apiVersion = "example.com/v1", kind = "Thing" } }
    _rs = renderWith(_a, { customResources = { things = _testHandler(1, ["example.com/v1/Thing"]) } })
    _t = find(_rs, "Thing", "demo-x")
    assert _t.data == { handled = "yes" }
    assert _t.metadata.namespace == "apps" and _t.metadata.labels.app == "demo"
}

test_handler_api_version_and_kinds_are_checked = lambda {
    _a = webApp()
    _api = runtime.catch(lambda { renderWith(_a, { customResources = { things = _testHandler(2, ["example.com/v1/Thing"]) } }) })
    assert "custom resource handler 'things' (API 2) is not supported by this engine (handler API versions: 1)" in _api, _api
    _conflict = runtime.catch(lambda {
        _handlers = settings.customResources | { things = _testHandler(1, ["monitoring.coreos.com/v1/ServiceMonitor"]) }
        renderWith(_a, { customResources = _handlers })
    })
    assert "several custom resource handlers for monitoring.coreos.com/v1/ServiceMonitor (monitoring, things)" in _conflict, _conflict
    _unsupported = runtime.catch(lambda {
        _h = _testHandler(1, ["example.com/v1/Thing"])
        _h.kinds = ["example.com/v1/Other"]
        renderWith(_a, { customResources = { things = _h } })
    })
    assert "customResources 'things': example.com/v1/Other not supported by the handler" in _unsupported, _unsupported
    _settings = runtime.catch(lambda {
        _h = _testHandler(1, ["example.com/v1/Thing"])
        _h.settings = { invalid = True }
        renderWith(_a, { customResources = { things = _h } })
    })
    assert "invalid settings of custom resource handler 'things'" in _settings, _settings
}

test_platform_kinds_restrict_a_handler = lambda {
    # restricting the conflicting handler to other kinds resolves the conflict
    _h = _testHandler(1, ["monitoring.coreos.com/v1/ServiceMonitor", "example.com/v1/Thing"])
    _h.kinds = ["example.com/v1/Thing"]
    _rs = renderWith(_monitored({ component = "web", port = "metrics" }), { customResources = settings.customResources | { things = _h } })
    assert find(_rs, "ServiceMonitor", "demo-metrics").spec.endpoints[0].port == "metrics"
}

test_handler_schema_renders_like_the_plain_form = lambda {
    _typed = render(_monitoredTyped(crs.ServiceMonitor { component = "web", port = "metrics", interval = "15s", labels = { team = "a" } }))
    assertConsistent(_typed)
    _plain = render(_monitored({ component = "web", port = "metrics", interval = "15s" }))
    _sm = find(_typed, "ServiceMonitor", "demo-metrics")
    assert _sm.spec == find(_plain, "ServiceMonitor", "demo-metrics").spec
    assert _sm.metadata.labels.team == "a" and _sm.metadata.labels.release == "kube-prometheus"
    _interval = runtime.catch(lambda { _x = crs.ServiceMonitor { component = "web", port = "metrics", interval = "fast" } })
    assert "interval 'fast' is not a duration" in _interval, _interval
}

test_handler_schema_requires_the_handler = lambda {
    _a = _monitoredTyped(crs.ServiceMonitor { component = "web", port = "metrics" })
    _none = runtime.catch(lambda { renderWith(_a, { customResources = {} }) })
    assert "custom resource 'metrics' (monitoring.coreos.com/v1/ServiceMonitor) needs a custom resource handler, but the platform has none for the kind; ask the platform operator to install one" in _none, _none
    # handlers declared by the package are named in the message
    _declared = runtime.catch(lambda {
        _b = _monitoredTyped(crs.ServiceMonitor { component = "web", port = "metrics" })
        _b.metadata.customResourceHandlers = { monitoring = { version = "0.1.0", url = "https://example.com/monitoring" } }
        renderWith(_b, { customResources = {} })
    })
    assert "the package was developed with: monitoring 0.1.0 (https://example.com/monitoring)" in _declared, _declared
    # also if the platform restricts the handler to other kinds
    _restricted = runtime.catch(lambda {
        _h = _testHandler(1, ["example.com/v1/Thing"])
        renderWith(_a, { customResources = { things = _h } })
    })
    assert "needs a custom resource handler" in _restricted, _restricted
}

# --- login at the gateway (AuthenticationSettings.upfront, InstanceConfig.requireLogin) --------

_upfrontApp = lambda requireLogin: bool -> schema.Application {
    _a = webApp()
    _a.services = { login = schema.AuthenticationSettings { upfront = True } }
    _a.metadata.config = schema.InstanceConfig { requireLogin = requireLogin }
    _a
}

# A handler for GatewayAuthentication that passes what it receives on, as a gateway policy.
_loginHandler = schema.CustomResourceHandler {
    handler = lambda -> {str:} {
        {
            getAPI = lambda -> int { 1 }
            kinds = lambda -> [str] { ["kplan.io/v1alpha1/GatewayAuthentication"] }
            render = lambda instance: any, app: any, key: str, resource: any, settings: {str:} -> [{str:}] {
                [{
                    apiVersion = "example.com/v1"
                    kind = "LoginPolicy"
                    spec = {
                        routes = resource.routes
                        hosts = resource.hosts
                        issuer = resource.issuer
                        scopes = resource.scopes
                        endpoints = resource.endpoints
                        clientId = resource.clientId
                    }
                }, engine.externalSecret( instance, "${instance.name}-${key}", { "client.secret" = resource.clientSecret } )]
            }
        }
    }
}

_withLogin = lambda app: schema.Application -> [any] {
    renderWith(app, { customResources = settings.customResources | { login = _loginHandler } })
}

test_upfront_login_without_require_login_is_public = lambda {
    _rs = _withLogin(_upfrontApp(False))
    assert not ofKind(_rs, "LoginPolicy"), "no login unless the instance requires it"
    assert not ofKind(_rs, "ExternalSecret"), "no client credentials either"
}

test_upfront_login_is_rendered_by_the_platform_handler = lambda {
    _rs = _withLogin(_upfrontApp(True))
    assertConsistent(_rs)
    _p = find(_rs, "LoginPolicy", "demo-login")
    assert _p.metadata.namespace == "apps"
    assert _p.spec.routes == [r.metadata.name for r in ofKind(_rs, "HTTPRoute")] and _p.spec.routes == ["demo"]
    assert _p.spec.hosts == ["demo.apps.example.com"]
    assert _p.spec.issuer == "https://sso.example.com/realms/demo"
    assert _p.spec.scopes == ["profile"], "without openid"
    assert _p.spec.clientId == "demo", "the application id, the instance name by default"
    assert not _p.spec.endpoints, "the test platform names no endpoints"
    _es = find(_rs, "ExternalSecret", "demo-login")
    assert _es.metadata.namespace == "apps" and _es.metadata.labels.app == "demo"
    assert _es.spec.target.name == "demo-login"
    assert _es.spec.data == [{ secretKey = "client.secret", remoteRef = { key = "/demo/clientSecret" } }]
}

test_upfront_login_endpoints_and_client_id = lambda {
    _a = _upfrontApp(True)
    _a.services = { login = schema.AuthenticationSettings { upfront = True, applicationId = "tube", clientId = "metube-client" } }
    _endpoints = {
        authorization = "https://auth.example.com/application/o/authorize/"
        token = "https://auth.example.com/application/o/token/"
        jwks = "https://auth.example.com/application/o/{applicationId}/jwks/"
    }
    _rs = renderWith(_a, {
        customResources = settings.customResources | { login = _loginHandler }
        authentication = settings.authentication | { endpoints = _endpoints }
    })
    _p = find(_rs, "LoginPolicy", "demo-login")
    assert _p.spec.clientId == "metube-client"
    assert _p.spec.endpoints.jwks == "https://auth.example.com/application/o/tube/jwks/"
    assert _p.spec.endpoints.token == "https://auth.example.com/application/o/token/"
    assert _p.spec.issuer == "https://sso.example.com/realms/tube"
}

test_require_login_needs_upfront_service_and_handler = lambda {
    _noHandler = runtime.catch(lambda { render(_upfrontApp(True)) })
    assert "the platform has no handler for kplan.io/v1alpha1/GatewayAuthentication" in _noHandler, _noHandler
    _a = webApp()
    _a.metadata.config = schema.InstanceConfig { requireLogin = True }
    _noService = runtime.catch(lambda { _withLogin(_a) })
    assert "the package has no upfront AuthenticationSettings" in _noService, _noService
    _env = runtime.catch(lambda {
        _s = schema.AuthenticationSettings { upfront = True, env = { ISSUER = "issuer" } }
        _s
    })
    assert "an upfront authentication has no env" in _env, _env
}
