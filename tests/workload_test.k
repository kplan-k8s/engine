# Workload generation: component types, naming, labels, replicas, strategies, pods and containers.
import runtime
import engine
import schema

_unit = lambda -> schema.ExecutableUnit {
    _u = schema.ExecutableUnit { image = image }
    _u
}

test_component_types_map_to_workload_kinds = lambda {
    _app = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = {
            web = schema.ComponentService { units = { web = webUnit() } }
            db = schema.ComponentService { stateful = True, units = { db = webUnit() } }
            worker = schema.ComponentWorker { units = { worker = _unit() } }
            once = schema.ComponentTask { units = { once = _unit() } }
            nightly = schema.ComponentTask { schedule = "0 3 * * *", units = { nightly = _unit() } }
            agent = schema.ComponentDaemon { units = { agent = _unit() } }
        }
    }
    _rs = render(_app)
    assert names(_rs, "Deployment") == ["demo-web", "demo-worker"], "${names(_rs, 'Deployment')}"
    assert names(_rs, "StatefulSet") == ["demo-db"]
    assert names(_rs, "Job") == ["demo-once"]
    assert names(_rs, "CronJob") == ["demo-nightly"]
    assert names(_rs, "DaemonSet") == ["demo-agent"]
    assert find(_rs, "CronJob", "demo-nightly").spec.schedule == "0 3 * * *"
    assert podSpec(find(_rs, "Job", "demo-once")).restartPolicy == "OnFailure"
    assertConsistent(_rs)
}

test_run_on_deploy_job_is_a_sync_hook = lambda {
    _app = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = {
            web = schema.ComponentService { units = { web = webUnit() } }
            migrate = schema.ComponentTask { runOnDeploy = True, units = { migrate = _unit() } }
            once = schema.ComponentTask { units = { once = _unit() } }
        }
    }
    _rs = render(_app)
    _a = find(_rs, "Job", "demo-migrate").metadata.annotations
    assert _a["argocd.argoproj.io/hook"] == "Sync", "${_a}"
    assert _a["argocd.argoproj.io/hook-delete-policy"] == "BeforeHookCreation", "${_a}"
    assert "argocd.argoproj.io/hook" not in (find(_rs, "Job", "demo-once").metadata.annotations or {})
    assert "argocd.argoproj.io/hook" not in (find(_rs, "Job", "demo-migrate").spec.template.metadata.annotations or {}), "only on the Job"
    assertConsistent(_rs)
}

test_tasks_are_bounded = lambda {
    _app = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = {
            web = schema.ComponentService { units = { web = webUnit() } }
            migrate = schema.ComponentTask { runOnDeploy = True, units = { migrate = _unit() } }
            bigmigrate = schema.ComponentTask { runOnDeploy = True, timeout = 3600, units = { bigmigrate = _unit() } }
            once = schema.ComponentTask { units = { once = _unit() } }
            limited = schema.ComponentTask { timeout = 120, units = { limited = _unit() } }
            nightly = schema.ComponentTask { schedule = "0 3 * * *", timeout = 1800, units = { nightly = _unit() } }
            weekly = schema.ComponentTask { schedule = "@weekly", units = { weekly = _unit() } }
        }
    }
    _rs = render(_app)
    # runOnDeploy: the sync waits for it, so it always ends; a pod per attempt keeps the logs
    _m = find(_rs, "Job", "demo-migrate").spec
    assert _m.activeDeadlineSeconds == 600 and _m.backoffLimit == 2, "${_m}"
    assert _m.template.spec.restartPolicy == "Never"
    assert find(_rs, "Job", "demo-bigmigrate").spec.activeDeadlineSeconds == 3600
    # other tasks: a limit only if set; retries and restarts as before
    _o = find(_rs, "Job", "demo-once").spec
    assert "activeDeadlineSeconds" not in _o and "backoffLimit" not in _o, "${_o}"
    assert _o.template.spec.restartPolicy == "OnFailure"
    assert find(_rs, "Job", "demo-limited").spec.activeDeadlineSeconds == 120
    assert find(_rs, "CronJob", "demo-nightly").spec.jobTemplate.spec.activeDeadlineSeconds == 1800
    assert "activeDeadlineSeconds" not in find(_rs, "CronJob", "demo-weekly").spec.jobTemplate.spec
    assertConsistent(_rs)
}

test_single_component_named_after_instance_without_component_label = lambda {
    _rs = render(webApp())
    _d = find(_rs, "Deployment", "demo")
    assert "app.kubernetes.io/component" not in _d.spec.selector.matchLabels
    assert _d.spec.selector.matchLabels == {
        "app" = "demo", "app.kubernetes.io/name" = "demo", "app.kubernetes.io/instance" = "demo", "example.com/environment" = "prod"
    }, "${_d.spec.selector.matchLabels}"
    assert _d.metadata.labels["app.kubernetes.io/version"] == "1.0.0"
    assert _d.metadata.labels["example.com/managed-by"] == "kplan", "platform commonLabels are applied"
    assert _d.metadata.labels["example.com/intended_stage"] == "dev"
    assert _d.metadata.namespace == "apps", "platform default namespace"
}

test_metadata_suffix_extends_instance_name = lambda {
    _app = webApp()
    _app.metadata.suffix = "blue"
    _rs = render(_app)
    find(_rs, "Deployment", "demo-blue")
    find(_rs, "ServiceAccount", "demo-blue")
}

test_replicas_follow_criticality = lambda {
    _replicas = lambda c: str -> int {
        _a = schema.Application {
            metadata = { name = "demo", owner = "team-a", category = "test" }
            components = { web = schema.ComponentService { criticality = c, units = { web = webUnit() } } }
        }
        find(render(_a), "Deployment", "demo").spec.replicas
    }
    assert [_replicas(c) for c in ["low", "normal", "high", "critical"]] == [1, 1, 2, 3]
}

test_high_criticality_adds_pod_anti_affinity = lambda {
    _a = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { web = schema.ComponentService { criticality = "high", units = { web = webUnit() } } }
    }
    _aff = podSpec(find(render(_a), "Deployment", "demo")).affinity.podAntiAffinity.requiredDuringSchedulingIgnoredDuringExecution[0]
    assert _aff.topologyKey == "kubernetes.io/hostname"
    assert _aff.labelSelector.matchExpressions == [{ key = "app", operator = "In", values = ["demo"] }]
    assert not podSpec(find(render(webApp()), "Deployment", "demo")).affinity, "normal criticality has no affinity"
}

test_rolling_false_and_existing_volume_force_recreate = lambda {
    _a = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { web = schema.ComponentService { rolling = False, units = { web = webUnit() } } }
    }
    assert find(render(_a), "Deployment", "demo").spec.strategy.type == "Recreate"
    assert find(render(webApp()), "Deployment", "demo").spec.strategy.type == "RollingUpdate"
    _b = webApp() | { data = { files = schema.Persistence { volume = schema.VolumeExisting { claim = "shared" } } } }
    assert find(render(_b), "Deployment", "demo").spec.strategy.type == "Recreate"
}

test_container_basics = lambda {
    _a = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { web = schema.ComponentService { units = {
            init = schema.InitUnit { image = image, command = ["sh", "-c"], args = ["migrate"] }
            web = webUnit()
        } } }
    }
    _spec = podSpec(find(render(_a), "Deployment", "demo"))
    assert [c.name for c in _spec.initContainers] == ["init"]
    assert [c.name for c in _spec.containers] == ["web"]
    assert _spec.initContainers[0].command == ["sh", "-c"] and _spec.initContainers[0].args == ["migrate"]
    _c = _spec.containers[0]
    assert _c.image == "registry.example.com/demo:1.0.0"
    assert _c.ports == [{ name = "http", containerPort = 8080, protocol = "TCP" }]
    assert _spec.serviceAccountName == "demo"
}

test_timezone_env_always_from_platform = lambda {
    _a = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { web = schema.ComponentService { units = { web = schema.ServiceUnit {
            image = image, ports = { http = { port = 8080 } }, env = { TZ = { value = "UTC" }, A = { value = "1" } }
        } } } }
    }
    # Regression: a package-defined TZ used to produce a `null` env entry
    _env = [e for e in containers(find(render(_a), "Deployment", "demo"))[0].env]
    assert None not in _env, "env must not contain null entries: ${_env}"
    assert [e.name for e in _env] == ["A", "TZ"], "${_env}"
    assert _env[1].value == "Europe/Zurich", "TZ is a platform policy and overrides package values"
}

test_sizing_from_platform = lambda {
    _a = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { web = schema.ComponentService { units = { web = schema.ServiceUnit {
            image = image, ports = { http = { port = 8080 } }, sizing = { memory = "large", speed = "fast" }
        } } } }
    }
    assert containers(find(render(_a), "Deployment", "demo"))[0].resources == {
        requests = { cpu = "250m", memory = "512Mi" }
        limits = { cpu = "2", memory = "512Mi" }
    }
}

test_sizing_advanced_escape_hatch = lambda {
    _a = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { web = schema.ComponentService { units = { web = schema.ServiceUnit {
            image = image, ports = { http = { port = 8080 } }
            sizing = { memory = "advanced", speed = "advanced", advancedDict = {
                requests = { cpu = "3", memory = "3Gi" }, limits = { cpu = "6", memory = "6Gi" }
            } }
        } } } }
    }
    assert containers(find(render(_a), "Deployment", "demo"))[0].resources == {
        requests = { cpu = "3", memory = "3Gi" }
        limits = { cpu = "6", memory = "6Gi" }
    }
}

test_deprecated_resources_still_supported = lambda {
    _a = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { web = schema.ComponentService { units = { web = schema.ServiceUnit {
            image = image, ports = { http = { port = 8080 } }, resources = { size = "medium" }
        } } } }
    }
    assert containers(find(render(_a), "Deployment", "demo"))[0].resources.requests == { cpu = "50m", memory = "256Mi" }
}

test_deprecated_size_alias_of_memory = lambda {
    _a = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { web = schema.ComponentService { units = { web = schema.ServiceUnit {
            image = image, ports = { http = { port = 8080 } }, sizing = { size = "large" }
        } } } }
    }
    assert containers(find(render(_a), "Deployment", "demo"))[0].resources.requests == { cpu = "50m", memory = "512Mi" }
}

_overridable = lambda config: schema.InstanceConfig -> schema.Application {
    _a = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test", config = config }
        components = {
            web = schema.ComponentService { criticality = "high", units = {
                init = schema.InitUnit { image = image }
                web = schema.ServiceUnit { image = image, ports = { http = { port = 8080 } }, sizing = { memory = "large", speed = "fast" } }
                side = schema.ExecutableUnit { image = image }
            } }
            nightly = schema.ComponentTask { schedule = "0 3 * * *", units = { nightly = schema.ExecutableUnit { image = image } } }
        }
    }
    _a
}

test_instance_overrides_criticality = lambda {
    _rs = render(_overridable(schema.InstanceConfig { criticality = { web = "low" } }))
    _d = find(_rs, "Deployment", "demo-web")
    assert _d.spec.replicas == 1 and not podSpec(_d).affinity
    _msg = runtime.catch(lambda { render(_overridable(schema.InstanceConfig { criticality = { nightly = "high" } })) })
    assert "InstanceConfig.criticality sets 'nightly', which is not a service or worker component (available: web)" in _msg, _msg
}

test_instance_overrides_sizing_attributes = lambda {
    _rs = render(_overridable(schema.InstanceConfig { sizing = { web = { web = { speed = "power" }, side = { memory = "xlarge" } } } }))
    _r = {c.name: c.resources for c in containers(find(_rs, "Deployment", "demo-web"))}
    assert _r.web.requests == { cpu = "1", memory = "512Mi" }, "memory of the package is kept: ${_r.web}"
    assert _r.side.requests == { cpu = "50m", memory = "1Gi" }, "units without sizing get one: ${_r.side}"
    _msg = runtime.catch(lambda { render(_overridable(schema.InstanceConfig { sizing = { web = { init = { memory = "large" }, api = {} } } })) })
    assert "InstanceConfig.sizing sets 'web.init, web.api', which is not a unit with sizing (available: web.web, web.side, nightly.nightly)" in _msg, _msg
}

test_advanced_dict_escape_hatches = lambda {
    _a = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { web = schema.ComponentService {
            advancedDict = { priorityClassName = "high" }
            units = { web = schema.ServiceUnit {
                image = image, ports = { http = { port = 8080 } }
                advancedDict = { securityContext = { readOnlyRootFilesystem = True } }
            } }
        } }
        advancedList = [{ apiVersion = "v1", kind = "ConfigMap", metadata = { name = "extra", namespace = "apps" }, data = { a = "b" } }]
    }
    _rs = render(_a)
    _d = find(_rs, "Deployment", "demo")
    assert podSpec(_d).priorityClassName == "high"
    assert containers(_d)[0].securityContext == { readOnlyRootFilesystem = True }
    find(_rs, "ConfigMap", "extra")
}

test_probes = lambda {
    _a = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { web = schema.ComponentService { units = { web = schema.ServiceUnit {
            image = image
            ports = { http = { port = 8080 }, admin = { port = 9090, expose = "no" } }
            health = {
                startup = { socket = "admin", budget = 120 }
                readiness = { http = { path = "/ready", port = "admin", hostHeader = True } }
                liveness = { command = ["true"] }
            }
        } } } }
    }
    _c = containers(find(render(_a), "Deployment", "demo"))[0]
    assert _c.startupProbe.tcpSocket == { port = "admin" }
    assert _c.startupProbe.failureThreshold == 120 and _c.startupProbe.periodSeconds == 1
    assert _c.readinessProbe.httpGet == { path = "/ready", port = "admin", httpHeaders = [{ name = "Host", value = "demo.apps.example.com" }] }, "${_c.readinessProbe.httpGet}"
    assert _c.livenessProbe.exec == { command = ["true"] }
    assert _c.livenessProbe.failureThreshold == 3 and _c.livenessProbe.periodSeconds == 10
}

# InstanceConfig.probeTiming selects a profile of the platform's probes, overriding the profile
# "normal" attribute by attribute; liveness uses livenessInterval, else interval.
test_probe_timing = lambda {
    _app = lambda timing: str -> schema.Application {
        _a = schema.Application {
            metadata = { name = "demo", owner = "team-a", category = "test" }
            components = { web = schema.ComponentService { units = { web = schema.ServiceUnit {
                image = image
                ports = { http = { port = 8080 } }
                health = {
                    startup = { socket = "http" }
                    readiness = { socket = "http" }
                    liveness = { socket = "http" }
                }
            } } } }
        }
        engine.instantiate(_a, schema.InstanceConfig { probeTiming = timing })
    }
    _normal = { interval = 10, timeout = 2, failures = 3, startupFailures = 60, delay = 0 }
    _profiles = {
        fast = { interval = 5, failures = 2 }
        relaxed = { interval = 30, livenessInterval = 120, delay = 5 }
        slow = { interval = 60, livenessInterval = 300 }
    }
    _periods = lambda c: any -> [int] {
        [c.startupProbe.periodSeconds, c.readinessProbe.periodSeconds, c.livenessProbe.periodSeconds]
    }
    _render = lambda timing: str, normal: {str:} -> any {
        containers(find(renderWith(_app(timing), { probes = _profiles | { normal = normal } }), "Deployment", "demo"))[0]
    }

    # normal: liveness with livenessInterval if set
    _c = _render("normal", _normal)
    assert _periods(_c) == [1, 10, 10], "${_periods(_c)}"
    _c = _render("normal", _normal | { livenessInterval = 60 })
    assert _periods(_c) == [1, 10, 60], "${_periods(_c)}"

    # relaxed: all its attributes; startup keeps the timeout and budget of normal
    _c = _render("relaxed", _normal | { livenessInterval = 60 })
    assert _periods(_c) == [1, 30, 120], "${_periods(_c)}"
    assert _c.readinessProbe.initialDelaySeconds == 5 and _c.readinessProbe.failureThreshold == 3
    assert _c.startupProbe.failureThreshold == 60 and _c.startupProbe.timeoutSeconds == 2

    # slow
    _c = _render("slow", _normal)
    assert _periods(_c) == [1, 60, 300], "${_periods(_c)}"
    assert _c.livenessProbe.failureThreshold == 3

    # fast: no livenessInterval of its own, so that of normal
    _c = _render("fast", _normal | { livenessInterval = 60 })
    assert _periods(_c) == [1, 5, 60], "${_periods(_c)}"
    assert _c.livenessProbe.failureThreshold == 2
    _c = _render("fast", _normal)
    assert _periods(_c) == [1, 5, 5], "${_periods(_c)}"

    # a profile the platform does not define (the fixture platform has "relaxed" only): normal
    _c = containers(find(renderWith(_app("slow"), { probes = { normal = _normal | { livenessInterval = 60 } } }), "Deployment", "demo"))[0]
    assert _periods(_c) == [1, 10, 60], "${_periods(_c)}"
}
