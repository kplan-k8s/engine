# Security defaults: "restricted" Pod Security Standard, uid/gid, capabilities, platform limits and
# service account tokens.
import runtime
import schema

_execUnit = lambda -> schema.ExecutableUnit {
    _u = schema.ExecutableUnit { image = image, command = ["run"] }
    _u
}

_withWeb = lambda component: schema.ComponentService -> schema.Application {
    _a = webApp() | { components = { web = component } }
    _a
}

test_pods_meet_restricted_standard_by_default = lambda {
    _rs = render(webApp())
    _pod = podSpec(find(_rs, "Deployment", "demo"))
    assert _pod.securityContext == {
        runAsNonRoot = True, runAsUser = 1000, runAsGroup = 1000, fsGroup = 1000
        fsGroupChangePolicy = "OnRootMismatch", seccompProfile = { type = "RuntimeDefault" }
    }, "${_pod.securityContext}"
    assert _pod.enableServiceLinks == False, "no service link variables"
    assert containers(find(_rs, "Deployment", "demo"))[0].securityContext == {
        allowPrivilegeEscalation = False, capabilities = { drop = ["ALL"] }
    }
    assertRestricted(_rs)
}

test_all_workload_kinds_and_init_containers_are_restricted = lambda {
    _rs = render(schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = {
            web = schema.ComponentService { units = { init = schema.InitUnit { image = image }, web = webUnit() } }
            db = schema.ComponentService { stateful = True, units = { db = webUnit() } }
            worker = schema.ComponentWorker { units = { worker = _execUnit() } }
            once = schema.ComponentTask { units = { once = _execUnit() } }
            nightly = schema.ComponentTask { schedule = "0 3 * * *", units = { nightly = _execUnit() } }
            agent = schema.ComponentDaemon { units = { agent = _execUnit() } }
        }
    })
    assert len([r for r in _rs if r.kind in WORKLOAD_KINDS]) == 6
    assert [c.name for c in containers(find(_rs, "Deployment", "demo-web"))] == ["init", "web"]
    assertRestricted(_rs)
}

test_restricted_checker_reports_violations = lambda {
    _rs = render(_withWeb(schema.ComponentService { units = { web = schema.ServiceUnit {
        image = image
        ports = { http = { port = 8080 } }
        advancedDict = { securityContext = { privileged = True } }
    } } }))
    _p = restrictedProblems(_rs)
    assert "Deployment/demo/web: allowPrivilegeEscalation is not false" in _p, "${_p}"
    assert "Deployment/demo/web: capabilities do not drop ALL" in _p
    assert "Deployment/demo/web: privileged" in _p
}

_withCaps = lambda component: schema.ComponentTypes, caps: [str] -> schema.Application {
    _a = webApp() | {
        components = { web = component }
        security = { caps = schema.SecurityCapabilities { capabilities = caps } }
    }
    _a
}

# Volumes are writable for the component's group by default; root components get no fsGroup.
test_fs_group_defaults_to_the_component_gid = lambda {
    _rs = render(_withWeb(schema.ComponentService { uid = 101, gid = 102, units = { web = webUnit() } }))
    assert podSpec(find(_rs, "Deployment", "demo")).securityContext.fsGroup == 102
    _root = render(_withWeb(schema.ComponentService { uid = 0, units = { web = webUnit() } }))
    assert "fsGroup" not in podSpec(find(_root, "Deployment", "demo")).securityContext
}

# Images with a different numeric USER (or a non-numeric one) set uid/gid and stay "restricted";
# the instance may name another group owning the volumes.
test_uid_gid_and_instance_fs_group_stay_restricted = lambda {
    _app = _withWeb(schema.ComponentService { uid = 101, gid = 102, units = { web = webUnit() } })
    _app.metadata.config = schema.InstanceConfig { volumeGid = 2000 }
    _rs = render(_app)
    assert podSpec(find(_rs, "Deployment", "demo")).securityContext == {
        runAsNonRoot = True, runAsUser = 101, runAsGroup = 102, fsGroup = 2000
        fsGroupChangePolicy = "OnRootMismatch", seccompProfile = { type = "RuntimeDefault" }
    }
    assertRestricted(_rs)
}

test_read_only_root_filesystem_and_net_bind_service = lambda {
    _rs = render(_withCaps(schema.ComponentService { units = { web = schema.ServiceUnit {
        image = image
        ports = { http = { port = 80 } }
        readOnlyRootFilesystem = True
    } } }, ["NET_BIND_SERVICE"]))
    assert containers(find(_rs, "Deployment", "demo"))[0].securityContext == {
        allowPrivilegeEscalation = False, capabilities = { drop = ["ALL"], add = ["NET_BIND_SERVICE"] }
        readOnlyRootFilesystem = True
    }
    assertRestricted(_rs)
}

test_capabilities_apply_to_listed_components = lambda {
    _rs = render(webApp() | {
        components = {
            web = schema.ComponentService { units = { web = webUnit() } }
            worker = schema.ComponentWorker { units = { worker = _execUnit() } }
        }
        security = {
            low = schema.SecurityCapabilities { capabilities = ["NET_BIND_SERVICE"], component = ["web"] }
            shared = schema.SecurityCapabilities { capabilities = ["CHOWN", "NET_BIND_SERVICE"] }
        }
    })
    assert containers(find(_rs, "Deployment", "demo-web"))[0].securityContext.capabilities.add == ["NET_BIND_SERVICE", "CHOWN"]
    assert containers(find(_rs, "Deployment", "demo-worker"))[0].securityContext.capabilities.add == ["CHOWN", "NET_BIND_SERVICE"]
}

test_capabilities_apply_to_listed_units = lambda {
    _rs = render(webApp() | {
        components = {
            web = schema.ComponentService { units = { init = schema.InitUnit { image = image }, proxy = webUnit(), web = webUnit() } }
            other = schema.ComponentService { units = { proxy = webUnit() } }
        }
        security = { low = schema.SecurityCapabilities { capabilities = ["NET_BIND_SERVICE"], component = ["web"], unit = ["proxy", "init"] } }
    })
    _d = find(_rs, "Deployment", "demo-web")
    _sc = {c.name: c.securityContext for c in podSpec(_d).initContainers + podSpec(_d).containers}
    assert _sc.init.capabilities == { drop = ["ALL"], add = ["NET_BIND_SERVICE"] }
    assert _sc.proxy.capabilities == { drop = ["ALL"], add = ["NET_BIND_SERVICE"] }
    assert _sc.web.capabilities == { drop = ["ALL"] }
    assert containers(find(_rs, "Deployment", "demo-other"))[0].securityContext.capabilities == { drop = ["ALL"] }
    assertRestricted(_rs)
}

test_level_counts_capabilities_of_listed_units_only = lambda {
    _app = webApp() | {
        components = {
            web = schema.ComponentService { units = { web = webUnit() } }
            agent = schema.ComponentWorker { uid = 0, units = { agent = _execUnit() } }
        }
        security = { net = schema.SecurityCapabilities { capabilities = ["NET_ADMIN"], unit = ["agent"] } }
    }
    _msg = runtime.catch(lambda { render(_app) })
    assert "component 'agent' requires security level 'privileged'" in _msg, _msg
    _rs = renderWith(_app, { security = { level = "restricted", namespaces = { "apps" = "privileged" } } })
    assertRestricted([find(_rs, "Deployment", "demo-web")])
}

# Images that must start as root (e.g. built for docker-compose) set uid 0: level "baseline".
test_root_keeps_runtime_capabilities = lambda {
    _rs = render(_withCaps(schema.ComponentService {
        uid = 0, gid = 0
        units = { web = webUnit() }
    }, ["CHOWN", "SETUID", "SETGID"]))
    _d = find(_rs, "Deployment", "demo")
    assert podSpec(_d).securityContext == { runAsUser = 0, runAsGroup = 0, seccompProfile = { type = "RuntimeDefault" } }
    assert containers(_d)[0].securityContext == { capabilities = { add = ["CHOWN", "SETUID", "SETGID"] } }
}

test_privileged_capabilities_with_root = lambda {
    _app = _withCaps(schema.ComponentService { uid = 0, units = { web = webUnit() } }, ["NET_ADMIN"])
    _msg = runtime.catch(lambda { render(_app) })
    assert "component 'web' requires security level 'privileged' (it adds capabilities NET_ADMIN), but the platform only allows 'baseline' in namespace 'apps'" in _msg, _msg
    _rs = renderWith(_app, { security = { level = "privileged" } })
    assert containers(find(_rs, "Deployment", "demo"))[0].securityContext == { capabilities = { add = ["NET_ADMIN"] } }
}

test_platform_limits_level = lambda {
    _app = _withWeb(schema.ComponentService { uid = 0, units = { web = webUnit() } })
    _msg = runtime.catch(lambda { renderWith(_app, { security = { level = "restricted" } }) })
    assert "component 'web' requires security level 'baseline' (it runs as root (uid = 0)), but the platform only allows 'restricted' in namespace 'apps'" in _msg, _msg
    assert renderWith(_app, {}), "default limit is 'baseline'"
    assert renderWith(webApp(), { security = { level = "restricted" } }), "default components are 'restricted'"
}

test_namespace_patterns_replace_platform_level = lambda {
    _app = _withCaps(schema.ComponentService { uid = 0, units = { web = webUnit() } }, ["SYS_PTRACE"])
    _limits = { level = "restricted", namespaces = { "kube-.*|monitoring" = "privileged", "team-.*" = "baseline", "team-a" = "privileged" } }
    assert renderWith(_app, { defaultNamespace = "monitoring", security = _limits })
    assert renderWith(_app, { defaultNamespace = "kube-system", security = _limits })
    _partial = runtime.catch(lambda { renderWith(_app, { defaultNamespace = "my-monitoring", security = _limits }) })
    assert "only allows 'restricted' in namespace 'my-monitoring'" in _partial, "patterns match the whole name: ${_partial}"
    _first = runtime.catch(lambda { renderWith(_app, { defaultNamespace = "team-a", security = _limits }) })
    assert "only allows 'baseline' in namespace 'team-a'" in _first, "the first matching pattern wins: ${_first}"
}

test_service_account_token_only_with_api_access = lambda {
    _plain = render(webApp())
    assert podSpec(find(_plain, "Deployment", "demo")).automountServiceAccountToken == False
    _withNet = render(webApp() | { security = { net = schema.SecurityNetwork { s = {} } } })
    assert podSpec(find(_withNet, "Deployment", "demo")).automountServiceAccountToken == False, "NetworkPolicies grant no API access"
    _rbac = render(webApp() | { security = { pods = schema.SecurityAccess { resources = ["pods"], actions = ["get", "list"] } } })
    assert podSpec(find(_rbac, "Deployment", "demo")).automountServiceAccountToken == True
    assert podSpec(find(_rbac, "Deployment", "demo")).serviceAccountName == "demo"
}

test_advanced_dict_still_replaces_security_context = lambda {
    _rs = render(_withWeb(schema.ComponentService {
        advancedDict = { securityContext = { runAsNonRoot = True, runAsUser = 1000, seccompProfile = { type = "RuntimeDefault" } } }
        units = { web = webUnit() }
    }))
    assert podSpec(find(_rs, "Deployment", "demo")).securityContext == { runAsNonRoot = True, runAsUser = 1000, seccompProfile = { type = "RuntimeDefault" } }
}

test_managed_services_run_with_numeric_users = lambda {
    _rs = render(webApp() | { services = {
        cache = schema.Redis { env = { REDIS_HOST = "server" } }
        sessions = schema.Memcached { env = { MC_HOST = "server" } }
    } })
    _redisPod = podSpec(find(_rs, "Deployment", "demo-cache")).securityContext
    _mcPod = podSpec(find(_rs, "Deployment", "demo-sessions")).securityContext
    assert [_redisPod.runAsUser, _redisPod.runAsGroup] == [999, 999]
    assert [_mcPod.runAsUser, _mcPod.runAsGroup] == [11211, 11211]
    assert podSpec(find(_rs, "Deployment", "demo-cache")).automountServiceAccountToken == False
    assertRestricted(_rs)
}

test_nettool_runs_as_root_with_baseline = lambda {
    _rs = render(webApp() | { services = { debug = schema.NetTool {} } })
    assert restrictedProblems(_rs) == [
        "Deployment/demo-debug/nettool: runAsNonRoot is not true"
        "Deployment/demo-debug/nettool: runAsUser is 0"
        "Deployment/demo-debug/nettool: capabilities do not drop ALL"
    ], "${restrictedProblems(_rs)}"
    assert "runAsNonRoot" not in podSpec(find(_rs, "Deployment", "demo-debug")).securityContext
}

test_nettool_sidecar_requires_baseline = lambda {
    _app = webApp() | { services = { debug = schema.NetTool { component = ["web"] } } }
    assert restrictedProblems(render(_app)) == [
        "Deployment/demo/debug: runAsNonRoot is not true"
        "Deployment/demo/debug: runAsUser is 0"
        "Deployment/demo/debug: capabilities do not drop ALL"
    ], "${restrictedProblems(render(_app))}"
    _msg = runtime.catch(lambda { renderWith(_app, { security = { level = "restricted" } }) })
    assert "requires security level 'baseline' (it has a NetTool sidecar)" in _msg, _msg
}
