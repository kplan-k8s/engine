"""Shared fixtures and assertions for the KPlan test suite.

The `problems` checker verifies cross-resource consistency that neither KCL
type checking nor Kubernetes schema validation can detect (for example a
volumeMount without a matching volume, or an env var reading a Secret key that
is never populated). It is engine-agnostic: any engine implementation that
emits plain Kubernetes resources can reuse it.
"""
import engine
import platform.prod
import schema

settings: schema.PlatformSettings = prod.settings

WORKLOAD_KINDS = ["Deployment", "StatefulSet", "DaemonSet", "Job", "CronJob"]

# Render an application with the fixture platform settings.
render = lambda app: schema.Application -> [any] {
    engine.renderResources(app, settings)
}

# Render with a modified platform (settings are merged with `|`).
renderWith = lambda app: schema.Application, overrides: {str:} -> [any] {
    engine.renderResources(app, settings | overrides)
}

ofKind = lambda rs: [any], kind: str -> [any] {
    [r for r in rs if r.kind == kind]
}

names = lambda rs: [any], kind: str -> [str] {
    [r.metadata.name for r in rs if r.kind == kind]
}

find = lambda rs: [any], kind: str, name: str -> any {
    _m = [r for r in rs if r.kind == kind and r.metadata.name == name]
    assert len(_m) == 1, "expected exactly one ${kind}/${name}, found ${len(_m)}; available: ${names(rs, kind)}"
    _m[0]
}

# True if every selector label is present with the same value in `labels`.
selects = lambda selector: {str:str}, labels: {str:str} -> bool {
    all k, v in selector { labels[k] == v }
}

podSpec = lambda r: any -> any {
    r.spec.jobTemplate.spec.template.spec if r.kind == "CronJob" else r.spec.template.spec
}

podLabels = lambda r: any -> {str:str} {
    r.spec.jobTemplate.spec.template.metadata.labels if r.kind == "CronJob" else r.spec.template.metadata.labels
}

containers = lambda r: any -> [any] {
    (podSpec(r).initContainers or []) + (podSpec(r).containers or [])
}

envOf = lambda r: any, container: str -> {str:} {
    {(e.name): e for c in containers(r) if c.name == container for e in c.env or []}
}

# Return a list of human-readable consistency problems; empty means consistent.
problems = lambda rs: [any] -> [str] {
    _workloads = [r for r in rs if r.kind in WORKLOAD_KINDS]
    _cmKeys = {(r.metadata.name): [k for k, _ in r.data or {}] for r in rs if r.kind == "ConfigMap"}
    _secretKeys = {(r.metadata.name): [k for k, _ in r.data or {}] + [k for k, _ in r.stringData or {}] for r in rs if r.kind == "Secret"}
    _extKeys = {(r.spec.target.name): [d.secretKey for d in r.spec.data or []] for r in rs if r.kind == "ExternalSecret" and not r.spec.dataFrom}
    _extAll = {(r.spec.target.name): True for r in rs if r.kind == "ExternalSecret" and r.spec.dataFrom}
    _services = {(r.metadata.name): r for r in rs if r.kind == "Service"}
    _pvcs = [r.metadata.name for r in rs if r.kind == "PersistentVolumeClaim"]
    # Secrets this application generates, either directly or via ExternalSecret.
    _managedSecrets = [n for n, _ in _secretKeys] + [n for n, _ in _extKeys] + [n for n, _ in _extAll] + \
        [r.spec.secretName for r in rs if r.kind == "Certificate" and r.apiVersion == "cert-manager.io/v1"]

    _selector = [
        "${r.kind}/${r.metadata.name}: selector ${k}=${v} not in pod template labels"
        for r in _workloads
        for k, v in r.spec.selector?.matchLabels or {}
        if r.kind in ["Deployment", "StatefulSet", "DaemonSet"] and podLabels(r)[k] != v
    ]
    _mounts = [
        "${r.kind}/${r.metadata.name}: container ${c.name} mounts undefined volume '${m.name}'"
        for r in _workloads
        for c in containers(r)
        for m in c.volumeMounts or []
        if m.name not in [v.name for v in podSpec(r).volumes or []]
    ]
    _dupVolumes = [
        "${r.kind}/${r.metadata.name}: duplicate volume name '${n}'"
        for r in _workloads
        for n in [v.name for v in podSpec(r).volumes or []]
        if len([v for v in podSpec(r).volumes if v.name == n]) > 1
    ]
    _envCM = [
        "${r.kind}/${r.metadata.name}: env ${e.name} reads ConfigMap ${e.valueFrom.configMapKeyRef.name}[${e.valueFrom.configMapKeyRef.key}] which is not generated"
        for r in _workloads
        for c in containers(r)
        for e in c.env or []
        if e.valueFrom?.configMapKeyRef and e.valueFrom.configMapKeyRef.key not in (_cmKeys[e.valueFrom.configMapKeyRef.name] or [])
    ]
    _envSecret = [
        "${r.kind}/${r.metadata.name}: env ${e.name} reads Secret ${e.valueFrom.secretKeyRef.name}[${e.valueFrom.secretKeyRef.key}] which is not populated"
        for r in _workloads
        for c in containers(r)
        for e in c.env or []
        if e.valueFrom?.secretKeyRef and e.valueFrom.secretKeyRef.name in _managedSecrets \
            and not _extAll[e.valueFrom.secretKeyRef.name] \
            and e.valueFrom.secretKeyRef.key not in ((_secretKeys[e.valueFrom.secretKeyRef.name] or []) + (_extKeys[e.valueFrom.secretKeyRef.name] or []))
    ]
    _volCM = [
        "${r.kind}/${r.metadata.name}: volume ${v.name} references ConfigMap ${v.configMap.name} which is not generated"
        for r in _workloads
        for v in podSpec(r).volumes or []
        if v.configMap and v.configMap.name not in _cmKeys
    ]
    _volSecret = [
        "${r.kind}/${r.metadata.name}: volume ${v.name} references Secret ${v.secret.secretName} which is not generated"
        for r in _workloads
        for v in podSpec(r).volumes or []
        if v.secret and v.secret.secretName not in _managedSecrets
    ]
    _volPVC = [
        "${r.kind}/${r.metadata.name}: volume ${v.name} references PVC ${v.persistentVolumeClaim.claimName} which is not generated"
        for r in _workloads
        for v in podSpec(r).volumes or []
        if v.persistentVolumeClaim and v.persistentVolumeClaim.claimName not in _pvcs
    ]
    # Container port names of the pods each Service selects.
    _selected = {
        (n): [
            cp.name
            for w in _workloads if selects(s.spec.selector, podLabels(w)) \
            for c in containers(w)
            for cp in c.ports or []
        ]
        for n, s in _services
    }
    _svcSelect = [
        "Service/${n}: selector matches no pod template"
        for n, s in _services
        if not [w for w in _workloads if selects(s.spec.selector, podLabels(w))]
    ]
    _svcPorts = [
        "Service/${n}: targetPort '${p.targetPort}' is not a named container port of the selected pods"
        for n, s in _services
        for p in s.spec.ports
        if typeof(p.targetPort) == "str" and p.targetPort not in _selected[n]
    ]
    _routes = [
        "HTTPRoute/${r.metadata.name}: backendRef ${b.name}:${b.port} does not match a generated Service port"
        for r in rs if r.kind == "HTTPRoute" \
        for rule in r.spec.rules
        for b in rule.backendRefs or []
        if not _services[b.name] or b.port not in [p.port for p in _services[b.name].spec.ports]
    ]
    _names = [
        "duplicate resource ${k}"
        for k in ["${r.kind}/${r.metadata.namespace}/${r.metadata.name}" for r in rs]
        if len([r for r in rs if "${r.kind}/${r.metadata.namespace}/${r.metadata.name}" == k]) > 1
    ]
    _selector + _mounts + _dupVolumes + _envCM + _envSecret + _volCM + _volSecret + _volPVC + _svcSelect + _svcPorts + _routes + _names
}

assertConsistent = lambda rs: [any] {
    _p = problems(rs)
    assert not _p, "inconsistent manifests:\n  " + "\n  ".join(_p)
    True
}

# Violations of the "restricted" Pod Security Standard by container `c` of a pod with security
# context `pod`. Container settings override pod settings for runAsNonRoot, runAsUser and seccomp.
_restrictedContainerProblems = lambda pod: any, c: any -> [str] {
    _sc = c.securityContext or {}
    _nonRoot = _sc.runAsNonRoot if _sc.runAsNonRoot in [True, False] else pod.runAsNonRoot
    _user = _sc.runAsUser if _sc.runAsUser != None else pod.runAsUser
    _seccomp = (_sc.seccompProfile or pod.seccompProfile or {}).type
    _p = [
        "runAsNonRoot is not true" if _nonRoot != True else None
        "runAsUser is 0" if _user == 0 else None
        "seccompProfile is not RuntimeDefault" if _seccomp not in ["RuntimeDefault", "Localhost"] else None
        "allowPrivilegeEscalation is not false" if _sc.allowPrivilegeEscalation != False else None
        "capabilities do not drop ALL" if "ALL" not in (_sc.capabilities?.drop or []) else None
        "privileged" if _sc.privileged else None
    ] + ["capabilities add ${a}" for a in _sc.capabilities?.add or [] if a != "NET_BIND_SERVICE"]
    [p for p in _p if p]
}

# Violations of the "restricted" Pod Security Standard, as "<kind>/<workload>/<container>: <problem>".
restrictedProblems = lambda rs: [any] -> [str] {
    [
        "${r.kind}/${r.metadata.name}/${c.name}: ${p}"
        for r in [w for w in rs if w.kind in WORKLOAD_KINDS]
        for c in containers(r)
        for p in _restrictedContainerProblems(podSpec(r).securityContext or {}, c)
    ]
}

assertRestricted = lambda rs: [any] {
    _p = restrictedProblems(rs)
    assert not _p, "not restricted:\n  " + "\n  ".join(_p)
    True
}

# Minimal building blocks to keep tests short.
image = { repository = "registry.example.com/demo", tag = "1.0.0" }

webUnit = lambda -> schema.ServiceUnit {
    # A statement starting with `schema.` is parsed as a schema declaration, hence the assignment.
    _u = schema.ServiceUnit {
        image = image
        ports = { http = { port = 8080 } }
    }
    _u
}

webApp = lambda -> schema.Application {
    _a = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { web = schema.ComponentService { units = { web = webUnit() } } }
    }
    _a
}
