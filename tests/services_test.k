# Managed services (platform-provided or engine-deployed) and RBAC.
import schema

_withServices = lambda services: {str:} -> schema.Application {
    _a = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { web = schema.ComponentService { units = { web = webUnit() } } }
        services = services
    }
    _a
}

_env = lambda rs: [any] -> {str:} {
    envOf(find(rs, "Deployment", ofKind(rs, "Deployment")[0].metadata.name), "web")
}

test_database_env_and_credentials = lambda {
    _rs = render(_withServices({ db = schema.Database {
        type = "postgresql"
        env = { H = "server", P = "port", HP = "server:port", D = "database", T = "type", U = "username", PW = "password", URL = "url" }
    } }))
    _e = _env(_rs)
    assert [_e.H.value, _e.P.value, _e.HP.value, _e.D.value, _e.T.value] == ["pg.db.svc", "5432", "pg.db.svc:5432", "demo", "postgresql"]
    assert [_e.U.valueFrom.secretKeyRef.key, _e.PW.valueFrom.secretKeyRef.key, _e.URL.valueFrom.secretKeyRef.key] == ["dbUser", "dbPassword", "dbURL"]
    assert [d.secretKey for d in find(_rs, "ExternalSecret", "demo").spec.data] == ["dbUser", "dbPassword", "dbURL"]
    assertConsistent(_rs)
}

test_database_custom_credentials_and_name = lambda {
    _rs = render(_withServices({ db = schema.Database {
        type = "mariadb", database = "app_db"
        credentials = { name = "db-creds", usernameKey = "user", passwordKey = "pass" }
        env = { D = "database", U = "username", PW = "password" }
    } }))
    _e = _env(_rs)
    assert _e.D.value == "app_db"
    assert _e.U.valueFrom.secretKeyRef.name == "db-creds" and _e.U.valueFrom.secretKeyRef.key == "user"
    assert find(_rs, "ExternalSecret", "db-creds").spec.target.name == "db-creds"
    assertConsistent(_rs)
}

test_database_name_derived_from_instance = lambda {
    _a = _withServices({ db = schema.Database { env = { D = "database" } } })
    _a.metadata.name = "my-app"
    assert envOf(find(render(_a), "Deployment", "my-app"), "web").D.value == "my_app", "dashes are not valid in most database names"
}

test_redis_deploys_workload_and_service = lambda {
    _rs = render(_withServices({ redis = schema.Redis { env = { H = "server", P = "port", U = "url" } } }))
    _r = find(_rs, "Deployment", "demo-redis")
    assert containers(_r)[0].image == "redis:7.2"
    assert containers(_r)[0].startupProbe.tcpSocket.port == "redis"
    assert "H" not in envOf(_r, "redis"), "managed workloads do not receive application env"
    assert find(_rs, "Service", "demo-redis").spec.ports[0].port == 6379
    _e = _env(_rs)
    assert [_e.H.value, _e.P.value, _e.U.value] == ["demo-redis", "6379", "redis://demo-redis:6379"]
    assert not ofKind(_rs, "HTTPRoute") or names(_rs, "HTTPRoute") == ["demo-web"], "redis is never exposed via ingress"
    assertConsistent(_rs)
}

test_memcached_sizing_follows_memory = lambda {
    _size = lambda mem: int -> str {
        _rs = render(_withServices({ memcached = schema.Memcached { memory = mem } }))
        containers(find(_rs, "Deployment", "demo-memcached"))[0].resources.limits.memory
    }
    assert [_size(m) for m in [64, 256, 1024]] == ["128Mi", "256Mi", "512Mi"]
}

test_memcached_env = lambda {
    _rs = render(_withServices({ memcached = schema.Memcached { memory = 128, connections = 512, env = { H = "server", P = "port" } } }))
    _m = envOf(find(_rs, "Deployment", "demo-memcached"), "memcached")
    assert _m.MEMCACHED_MAX_MEMORY.value == "128" and _m.MEMCACHED_MAX_CONNECTIONS.value == "512"
    assert [_env(_rs).H.value, _env(_rs).P.value] == ["demo-memcached", "11211"]
    # Regression: "memory" and "connections" produced variables without a value
    _rs2 = render(_withServices({ memcached = schema.Memcached { memory = 128, connections = 512, env = { M = "memory", C = "connections" } } }))
    assert [_env(_rs2).M.value, _env(_rs2).C.value] == ["128", "512"]
    assertConsistent(_rs)
}

# Regression: NetTool without `component` (worker mode) crashed rendering.
test_nettool_as_sidecar_or_worker = lambda {
    _side = render(_withServices({ debug = schema.NetTool { component = ["web"] } }))
    assert [c.name for c in containers(find(_side, "Deployment", "demo"))] == ["web", "debug"]
    _worker = render(_withServices({ debug = schema.NetTool {} }))
    assert [c.name for c in containers(find(_worker, "Deployment", "demo-debug"))] == ["nettool"]
}

test_ldap_env = lambda {
    _rs = renderWith(_withServices({ ldap = schema.LDAPSettings {
        baseDN = "dc=example,dc=com"
        env = { H = "host", P = "port", U = "url", TLS = "tls", USER = "username" }
    } }), { ldapServer = { server = "ldap.example.com", port = 636, tls = { enable = True }, credentials = { name = "ldap-bind" } } })
    _e = _env(_rs)
    assert [_e.H.value, _e.P.value, _e.U.value, _e.TLS.value] == ["ldap.example.com", "636", "ldaps://ldap.example.com:636/", "True"]
    assert _e.USER.valueFrom.secretKeyRef.name == "ldap-bind" and _e.USER.valueFrom.secretKeyRef.key == "ldapUser"
    assertConsistent(_rs)
}

test_email_env_derived_from_sender = lambda {
    _rs = render(_withServices({ mail = schema.EMailSettings {
        sender = "Demo App <noreply@demo.example.com>"
        env = { S = "server", P = "port", F = "sender", E = "sender_email", N = "sender_name", D = "sender_domain", U = "sender_username", USER = "username" }
    } }))
    _e = _env(_rs)
    assert [_e.S.value, _e.P.value, _e.F.value, _e.E.value, _e.N.value, _e.D.value, _e.U.value] == [
        "smtp.example.com", "587", "Demo App <noreply@demo.example.com>", "noreply@demo.example.com", "Demo App", "demo.example.com", "noreply"
    ], "${_e}"
    assert "USER" not in _e, "credentials are only passed when the platform mail server defines them"
}

test_authentication_env = lambda {
    _rs = render(_withServices({ sso = schema.AuthenticationSettings {
        env = { I = "issuer", S = "scopes", C = "clientId", K = "clientSecret" }
    } }))
    _e = _env(_rs)
    assert _e.I.value == "https://sso.example.com/realms/demo"
    assert _e.S.value == "openid,profile"
    assert _e.C.valueFrom.secretKeyRef.key == "clientId" and _e.K.valueFrom.secretKeyRef.key == "clientSecret"
    assert [d.secretKey for d in find(_rs, "ExternalSecret", "demo").spec.data] == ["clientId", "clientSecret"]
    assertConsistent(_rs)
}

test_authentication_issuer_template = lambda {
    _auth = lambda issuer: str, id: str -> str {
        _rs = renderWith(_withServices({ sso = schema.AuthenticationSettings { applicationId = id, env = { I = "issuer" } } }), {
            authentication = schema.OIDC_OP { issuer = issuer, scopes = ["openid"] }
        })
        _env(_rs).I.value
    }
    # Authentik: the trailing slash is part of the issuer
    assert _auth("https://auth.example.com/application/o/{applicationId}/", "") == "https://auth.example.com/application/o/demo/"
    assert _auth("https://auth.example.com/application/o/{applicationId}/", "shop") == "https://auth.example.com/application/o/shop/"
    # one issuer for all applications (a single realm)
    assert _auth("https://sso.example.com/realms/apps", "shop") == "https://sso.example.com/realms/apps"
}

test_authentication_scopes_space = lambda {
    _rs = render(_withServices({ sso = schema.AuthenticationSettings { scopes = ["profile", "email"], env = { S = "scopes", SP = "scopes_space" } } }))
    assert [_env(_rs).S.value, _env(_rs).SP.value] == ["profile,email", "profile email"]
}

test_authentication_explicit_issuer = lambda {
    _rs = render(_withServices({ sso = schema.AuthenticationSettings { issuer = "https://idp.example.org", applicationId = "", scopes = ["email"], env = { I = "issuer", S = "scopes" } } }))
    assert [_env(_rs).I.value, _env(_rs).S.value] == ["https://idp.example.org", "email"]
}

test_service_component_filter = lambda {
    _a = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = {
            api = schema.ComponentService { units = { api = webUnit() } }
            ui = schema.ComponentService { units = { ui = webUnit() } }
        }
        services = { db = schema.Database { env = { DB = "server" }, component = ["api"] } }
    }
    _rs = render(_a)
    assert "DB" in envOf(find(_rs, "Deployment", "demo-api"), "api")
    assert "DB" not in envOf(find(_rs, "Deployment", "demo-ui"), "ui")
}

test_rbac_namespaced_and_cluster = lambda {
    _a = webApp() | {
        security = {
            access = schema.SecurityAccess { resources = ["configmaps"], actions = ["get", "list"] }
            nodes = schema.SecurityAccess { namespaced = False, resources = ["nodes"], actions = ["get"] }
        }
    }
    _rs = render(_a)
    _role = find(_rs, "Role", "demo")
    assert _role.metadata.namespace == "apps"
    assert _role.rules == [{ apiGroups = [""], resources = ["configmaps"], verbs = ["get", "list"] }]
    _rb = find(_rs, "RoleBinding", "demo")
    assert _rb.roleRef == { apiGroup = "rbac.authorization.k8s.io", kind = "Role", name = "demo" }
    assert _rb.subjects == [{ kind = "ServiceAccount", name = "demo" }]
    _cr = find(_rs, "ClusterRole", "demo-nodes")
    assert "namespace" not in _cr.metadata
    assert find(_rs, "ClusterRoleBinding", "demo-nodes").subjects == [{ kind = "ServiceAccount", name = "demo", namespace = "apps" }]
}

test_redis_credentials_are_left_out = lambda {
    _rs = render(_withServices({ redis = schema.Redis { env = { U = "username", PW = "password", URL = "url" } } }))
    _e = _env(_rs)
    assert "U" not in _e and "PW" not in _e, "the engine deploys Redis without authentication"
    assert _e.URL.value == "redis://demo-redis:6379"
    assert not ofKind(_rs, "ExternalSecret"), "no credentials Secret for Redis"
    assertConsistent(_rs)
}

test_database_server_by_extensions = lambda {
    _servers = { postgresql = [
        { server = "pg.db.svc", port = 5432 }
        { server = "pgvector.db.svc", port = 5433, extensions = ["vector", "vchord"] }
    ] }
    _a = _withServices({ db = schema.Database { type = "postgresql", extensions = ["vector"], env = { H = "server", P = "port" } } })
    _e = envOf(find(renderWith(_a, { databases = _servers }), "Deployment", "demo"), "web")
    assert [_e.H.value, _e.P.value] == ["pgvector.db.svc", "5433"]
    _plain = _withServices({ db = schema.Database { type = "postgresql", env = { H = "server" } } })
    assert envOf(find(renderWith(_plain, { databases = _servers }), "Deployment", "demo"), "web").H.value == "pg.db.svc", "without extensions: the first server"
}
