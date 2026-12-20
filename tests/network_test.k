# Networking: Services per exposure type, port numbering, DNS suffixes and HTTPRoutes.
import schema

_appWithPorts = lambda ports: {str:} -> schema.Application {
    _a = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { web = schema.ComponentService { units = { web = schema.ServiceUnit { image = image, ports = ports } } } }
    }
    _a
}

test_http_port_gets_clusterip_service_on_80_and_route = lambda {
    _rs = render(webApp())
    _svc = find(_rs, "Service", "demo")
    assert _svc.spec.type == "ClusterIP"
    assert _svc.spec.ports == [{ name = "http", port = 80, protocol = "TCP", targetPort = "http" }]
    _route = find(_rs, "HTTPRoute", "demo")
    assert _route.spec.hostnames == ["demo.apps.example.com"]
    assert _route.spec.parentRefs == [{ group = "gateway.networking.k8s.io", kind = "Gateway", name = "gw", namespace = "gateway", sectionName = "https" }]
    assert _route.spec.rules == [{
        matches = [{ path = { value = "/", type = "PathPrefix" } }]
        backendRefs = [{ group = "", kind = "Service", name = "demo", namespace = "apps", port = 80 }]
    }], "${_route.spec.rules}"
    assertConsistent(_rs)
}

test_port_numbers_by_protocol_and_svcport = lambda {
    _rs = render(_appWithPorts({
        http = { port = 8080, expose = "no" }
        https = { port = 8443, protocol = "https", expose = "no" }
        metrics = { port = 9100, protocol = "tcp", expose = "no" }
        dns = { port = 5353, protocol = "udp", expose = "no", svcPort = 53 }
    }))
    # Existing naming rule: a unit with several ports and no ingress port gets a Service named after its ports.
    assert [{ n = _p.name, p = _p.port, proto = _p.protocol } for _p in find(_rs, "Service", "demo-http-https-metrics-dns").spec.ports] == [
        { n = "http", p = 80, proto = "TCP" }, { n = "https", p = 443, proto = "TCP" }
        { n = "metrics", p = 9100, proto = "TCP" }, { n = "dns", p = 53, proto = "UDP" }
    ]
    assert not ofKind(_rs, "HTTPRoute"), "expose=no must not create routes"
    assertConsistent(_rs)
}

test_expose_hidden_creates_no_service = lambda {
    _rs = render(_appWithPorts({ http = { port = 8080, expose = "hidden" } }))
    assert not ofKind(_rs, "Service") and not ofKind(_rs, "HTTPRoute")
}

test_expose_direct_creates_loadbalancer_with_annotations = lambda {
    _rs = renderWith(_appWithPorts({
        http = { port = 8080 }
        smtp = { port = 2525, protocol = "tcp", expose = "direct", svcPort = 25, dnsSuffix = "mail", lbAllocation = "pool-a" }
    }), { networking = settings.networking | { keyLBAllocation = "lb.example.com/pool", keyDNSAllocation = "dns.example.com/hostname" } })
    _lb = find(_rs, "Service", "demo-mail")
    assert _lb.spec.type == "LoadBalancer"
    assert _lb.spec.ports == [{ name = "smtp", port = 25, protocol = "TCP", targetPort = "smtp" }]
    assert _lb.metadata.annotations == { "lb.example.com/pool" = "pool-a", "dns.example.com/hostname" = "demo-mail.apps.example.com" }, "${_lb.metadata.annotations}"
    find(_rs, "Service", "demo")
    assertConsistent(_rs)
}

# A direct port without dnsSuffix takes the instance's host name, unless the gateway publishes an
# http port of the application under that name.
test_expose_direct_without_suffix_takes_instance_host = lambda {
    _dns = { networking = settings.networking | { keyDNSAllocation = "dns.example.com/hostname" } }
    _rs = renderWith(_appWithPorts({ mqtt = { port = 1883, protocol = "tcp", expose = "direct" } }), _dns)
    assert find(_rs, "Service", "demo").metadata.annotations == { "dns.example.com/hostname" = "demo.apps.example.com" }
    _rs2 = renderWith(_appWithPorts({
        http = { port = 8080 }
        mqtt = { port = 1883, protocol = "tcp", expose = "direct" }
    }), _dns)
    assert [s.metadata.annotations for s in ofKind(_rs2, "Service") if s.spec.type == "LoadBalancer"] == [{}], "the name belongs to the HTTP route"
}

test_httproute_custom_ingress_rules = lambda {
    _rs = render(_appWithPorts({ http = { port = 8080, ingress = {
        app = schema.HttpRoute { prefix = "/app", backendPrefix = "/", timeout = 30, redirectRoot = True }
    } } }))
    _rules = find(_rs, "HTTPRoute", "demo").spec.rules
    assert len(_rules) == 2
    assert _rules[0].matches == [{ path = { value = "/app", type = "PathPrefix" } }]
    assert _rules[0].timeouts == { backendRequest = "30s" }
    assert _rules[0].filters == [{ type = "URLRewrite", urlRewrite = { path = { replacePrefixMatch = "/", type = "ReplacePrefixMatch" } } }]
    assert _rules[1].matches == [{ path = { value = "/", type = "Exact" } }]
    assert _rules[1].filters[0].requestRedirect == { path = { replaceFullPath = "/app", type = "ReplaceFullPath" }, statusCode = 302 }
    assertConsistent(_rs)
}

test_route_rewrite_and_headers_combined = lambda {
    _rs = render(_appWithPorts({ http = { port = 8080, ingress = {
        app = schema.HttpRoute { prefix = "/app", backendPrefix = "/", headers = [{ action = "set", name = "X-A", value = "1" }] }
    } } }))
    assert [f.type for f in find(_rs, "HTTPRoute", "demo").spec.rules[0].filters] == ["URLRewrite", "RequestHeaderModifier"]
}

test_multiple_components_get_prefixed_services_and_routes = lambda {
    _a = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = {
            api = schema.ComponentService { units = { api = webUnit() } }
            ui = schema.ComponentService { units = { ui = webUnit() } }
        }
    }
    _rs = render(_a)
    assert names(_rs, "Service") == ["demo-api", "demo-ui"]
    assert names(_rs, "HTTPRoute") == ["demo-api", "demo-ui"]
    assert find(_rs, "Service", "demo-ui").spec.selector["app.kubernetes.io/component"] == "ui"
    assertConsistent(_rs)
}

test_stage_option_selects_gateway = lambda {
    _rs = renderWith(webApp(), { stage = "eval" })
    assert find(_rs, "HTTPRoute", "demo").spec.parentRefs[0].name == "gw-eval"
    assert "sectionName" not in find(_rs, "HTTPRoute", "demo").spec.parentRefs[0], "empty section is omitted"
}

test_session_affinity_client_ip = lambda {
    _rs = render(_appWithPorts({
        http = { port = 8080, sessionAffinity = "ClientIP" }
        mqtt = { port = 1883, protocol = "tcp", expose = "direct", sessionAffinity = "ClientIP" }
        admin = { port = 9000, protocol = "tcp", expose = "no", dnsSuffix = "admin" }
    }))
    assert find(_rs, "Service", "demo").spec.sessionAffinity == "ClientIP"
    _lb = [s for s in ofKind(_rs, "Service") if s.spec.type == "LoadBalancer"]
    assert len(_lb) == 1 and _lb[0].spec.sessionAffinity == "ClientIP"
    assert "sessionAffinity" not in find(_rs, "Service", "demo-admin").spec, "only ports that ask for it"
    assertConsistent(_rs)
}

test_session_affinity_not_set_by_default = lambda {
    _svcs = ofKind(render(webApp()), "Service")
    assert _svcs and all s in _svcs { "sessionAffinity" not in s.spec }
}

_twoComponents = lambda searchPorts: {str:}, url: schema.ValueResolver -> schema.Application {
    _a = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = {
            web = schema.ComponentService { units = { web = schema.ServiceUnit {
                image = image
                ports = { http = { port = 8000 } }
                env = { SEARCH_URL = { resolve = url } }
            } } }
            search = schema.ComponentService { units = { search = schema.ServiceUnit { image = image, ports = searchPorts } } }
        }
    }
    _a
}

_searchUrl = lambda app: schema.Application -> str {
    envOf(find(render(app), "Deployment", "demo-web"), "web").SEARCH_URL.value
}

test_component_url = lambda {
    _rs = render(_twoComponents({ http = { port = 7700, expose = "no" } }, { code = "component-url", param = "search" }))
    _url = envOf(find(_rs, "Deployment", "demo-web"), "web").SEARCH_URL.value
    assert _url == "http://demo-search", _url
    assert [s.metadata.name for s in ofKind(_rs, "Service") if s.metadata.name == "demo-search"], "the URL names an existing Service"
    assertConsistent(_rs)
}

test_component_url_scheme_and_port = lambda {
    _ports = {
        api = { port = 8443, protocol = "https", expose = "no" }
        admin = { port = 9000, expose = "no", svcPort = 9000 }
    }
    assert _searchUrl(_twoComponents(_ports, { code = "component-url", param = "search.api" })) == "https://demo-search-api-admin"
    assert _searchUrl(_twoComponents(_ports, { code = "component-url", param = "search.admin" })) == "http://demo-search-api-admin:9000"
}

test_component_url_errors = lambda {
    _http = { http = { port = 7700, expose = "no" } }
    _fails(lambda { render(_twoComponents(_http, { code = "component-url", param = "index" })) }, "'index' is not a service component of the package")
    _fails(lambda { render(_twoComponents({ a = { port = 1 }, b = { port = 2 } }, { code = "component-url", param = "search" })) }, "has several http/https ports (a, b); name one")
    _tcp = { db = { port = 5432, protocol = "tcp", expose = "no" } }
    _fails(lambda { render(_twoComponents(_tcp, { code = "component-url", param = "search" })) }, "has no http or https port with a Service")
    _fails(lambda { render(_twoComponents(_tcp, { code = "component-url", param = "search.db" })) }, "is 'tcp', not http or https")
}
