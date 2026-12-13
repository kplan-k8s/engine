# Negative tests of engine checks: invalid configurations must fail early with an actionable message.
# Pure schema checks are tested in the schema repository (schema/tests/).
# Assertions match stable message fragments only, not full KCL error formatting.
import runtime
import schema

_fails = lambda f: () -> any, fragment: str {
    _msg = runtime.catch(f)
    assert _msg, "expected a failure mentioning '${fragment}', but evaluation succeeded"
    assert fragment in _msg, "expected failure mentioning '${fragment}', got: ${_msg}"
    True
}

_svcApp = lambda unit: schema.ServiceUnit -> schema.Application {
    _a = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { web = schema.ComponentService { units = { web = unit } } }
    }
    _a
}

# --- engine: platform/instance dependent checks -------------------------------------------------

test_missing_ingress_gateway_is_explained = lambda {
    _ingress = { prod = settings.networking.ingress.prod }
    _fails(lambda {
        renderWith(webApp(), { stage = "dev", networking = settings.networking | { ingress = _ingress } })
    }, "networking.ingress has no entry for stage 'dev'")
}

test_volume_request_needs_size = lambda {
    _a = schema.Application {
        metadata = { name = "demo", owner = "t", category = "c" }
        components = { web = schema.ComponentService { units = { web = webUnit() } } }
        data = { files = schema.Persistence { volume = schema.VolumeRequest {} } }
    }
    _fails(lambda { render(_a) }, "no size for volume 'files'")
}

test_unknown_resolve_code_rejected = lambda {
    _fails(lambda {
        render(_svcApp(schema.ServiceUnit { image = image, ports = { http = { port = 8080 } }, env = { A = { resolve = { code = "hostname" } } } }))
    }, "unknown resolve code 'hostname'")
}

test_database_type_must_be_offered_by_platform = lambda {
    _fails(lambda {
        render(_svcApp(webUnit()) | { services = { db = schema.Database { type = "mongodb", env = { H = "server" } } } })
    }, "database type 'mongodb' is not provided by the platform")
}

test_secret_provider_must_exist = lambda {
    _a = _svcApp(webUnit()) | { data = { k = schema.Secret { env = "K" } } }
    _fails(lambda { renderWith(_a, { secretProviders = {} }) }, "platform settings define no `secretProviders`")
}

test_secret_target_with_two_providers_rejected = lambda {
    _a = _svcApp(webUnit()) | { data = { a = schema.Secret { env = "A" }, b = schema.Secret { env = "B", provider = "aws" } } }
    _fails(lambda { render(_a) }, "would be populated by more than one secret provider")
}

test_session_affinity_mixed_in_one_service_fails = lambda {
    _fails(lambda { render(_svcApp(schema.ServiceUnit {
        image = image
        ports = { http = { port = 8080, sessionAffinity = "ClientIP" }, api = { port = 9090, expose = "no" } }
    })) }, "share a Service but differ in sessionAffinity")
}

# Two data items must not lead to the same pod volume name.
test_duplicate_pod_volume_names = lambda {
    _a = _svcApp(schema.ServiceUnit { image = image, ports = { http = { port = 8080 } }, storage = {
        my_conf = { mountPath = "/etc/a" }, "my-conf" = { mountPath = "/etc/b" }
    } }) | { data = {
        my_conf = schema.Configuration { value = "a" }
        "my-conf" = schema.Persistence { volume = schema.VolumeEmpty {} }
    } }
    _fails(lambda { render(_a) }, "pod volume 'my-conf' is defined more than once (data items my_conf, my-conf)")
}

# A data name that does not yield a valid pod volume name fails at render, not at apply.
test_invalid_pod_volume_name = lambda {
    _a = _svcApp(schema.ServiceUnit { image = image, ports = { http = { port = 8080 } }, storage = { Data = { mountPath = "/data" } } }) | {
        data = { Data = schema.Persistence { volume = schema.VolumeEmpty {} } }
    }
    _fails(lambda { render(_a) }, "pod volume 'Data' is not a valid Kubernetes name")
}

# An item without `volume` must not take the name of another item's `volume`.
test_configmap_volume_clash = lambda {
    _a = _svcApp(schema.ServiceUnit { image = image, ports = { http = { port = 8080 } }, storage = { cfg = { mountPath = "/etc/a" } } }) | { data = {
        cfg = schema.Configuration { value = "a" }
        other = schema.Configuration { value = "b", volume = "cfg" }
    } }
    _fails(lambda { render(_a) }, "pod volume 'cfg' is defined more than once (data items cfg and the items with this `volume`)")
}

test_database_extensions_must_be_provided = lambda {
    _fails(lambda {
        render(_svcApp(webUnit()) | { services = { db = schema.Database { type = "postgresql", extensions = ["vector"], env = { H = "server" } } } })
    }, "no database server of the platform provides the extensions required by service db (postgresql: vector)")
}
