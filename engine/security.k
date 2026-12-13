import regex
import schema

# Pod and container security contexts following the Pod Security Standards
# (https://kubernetes.io/docs/concepts/security/pod-security-standards/).

_LEVEL_RANK = { restricted = 0, baseline = 1, privileged = 2 }

# Capabilities added to a unit's container by the application's SecurityCapabilities.
_capabilities = lambda app: schema.Application, componentName: str, unitName: str -> [str] {
    _caps = [
        c
        for _, s in app.security or {}
        if typeof( s ) == "SecurityCapabilities" and schema.capabilitiesApply( s, componentName, unitName ) \
        for c in s.capabilities
    ]
    [c for c, _ in {(c): True for c in _caps}]
}

# Capabilities added to any container of a component.
_componentCapabilities = lambda app: schema.Application, componentName: str, component: schema.ComponentTypes -> [str] {
    _caps = [c for un, _ in component.units for c in _capabilities( app, componentName, un )]
    [c for c, _ in {(c): True for c in _caps}]
}

# NetTool services running as sidecar of a component; they run as root.
_netToolSidecars = lambda app: schema.Application, componentName: str -> [str] {
    [n for n, nt in app.services or {} if typeof( nt ) == "NetTool" and nt.component and componentName in nt.component]
}

# Pod Security Standard level the pods of a component require, with the reasons for it.
_securityRequirements = lambda app: schema.Application, componentName: str, component: schema.ComponentTypes -> [{str:}] {
    _caps = _componentCapabilities( app, componentName, component )
    [r for r in [
        { level = "baseline", reason = "it runs as root (uid = 0)" } if component.uid == 0 else None
        { level = "baseline", reason = "it has a NetTool sidecar" } if _netToolSidecars( app, componentName ) else None
        { level = schema.capabilitiesLevel( _caps ), reason = "it adds capabilities ${', '.join( [c for c in _caps if c != 'NET_BIND_SERVICE'] )}" } \
            if schema.capabilitiesLevel( _caps ) != "restricted" else None
    ] if r]
}

_securityLevel = lambda requirements: [{str:}] -> str {
    _levels = [r.level for r in requirements]
    "privileged" if "privileged" in _levels else "baseline" if _levels else "restricted"
}

# Most permissive level the platform allows in the instance's namespace: the first namespace
# pattern matching the whole name, else the cluster-wide level.
_securityLimit = lambda _instance: InstanceData -> str {
    _limits = _instance.platform.security or schema.SecurityLimits {}
    _matching = [l for p, l in _limits.namespaces if regex.match( _instance.namespace, "^(?:${p})$" )]
    _matching[0] if _matching else _limits.level
}

# The service account token is only needed to call the Kubernetes API, i.e. with RBAC entries.
_serviceAccountToken = lambda app: schema.Application -> bool {
    len( [n for n, s in app.security or {} if typeof( s ) == "SecurityAccess"] ) > 0
}

_podSecurityContext = lambda _instance: InstanceData, app: schema.Application, componentName: str, component: schema.ComponentTypes -> {str:} {
    _required = _securityRequirements( app, componentName, component )
    _level = _securityLevel( _required )
    _limit = _securityLimit( _instance )
    _volumeGid = _config( app ).volumeGid
    # volumes are writable for the component's group unless the instance names another one
    _fsGroup = _volumeGid if _volumeGid not in [None, Undefined] else ( component.gid if component.uid != 0 else None )
    assert _LEVEL_RANK[_level] <= _LEVEL_RANK[_limit], \
        "component '${componentName}' requires security level '${_level}' " + \
        "(${'; '.join( [r.reason for r in _required if _LEVEL_RANK[r.level] > _LEVEL_RANK[_limit]] )}), " + \
        "but the platform only allows '${_limit}' in namespace '${_instance.namespace}'. " + \
        "Run the image as non-root (uid), drop the capabilities or ask the platform operator."
    {
        # a NetTool sidecar overrides this in its own container only
        if component.uid != 0:
            runAsNonRoot = True
        runAsUser = component.uid
        runAsGroup = component.gid
        if _fsGroup not in [None, Undefined]:
            fsGroup = _fsGroup
            fsGroupChangePolicy = "OnRootMismatch"
        seccompProfile = { type = "RuntimeDefault" }
    }
}

# Non-root containers drop all capabilities; root containers keep the runtime's defaults (images
# that start as root usually switch users, which needs e.g. SETUID).
_containerSecurityContext = lambda app: schema.Application, componentName: str, component: schema.ComponentTypes, unitName: str, unit: schema.UnitTypes -> {str:} {
    _caps = _capabilities( app, componentName, unitName )
    {
        if component.uid != 0:
            allowPrivilegeEscalation = False
            capabilities = { drop = ["ALL"] } | ({ add = _caps } if _caps else {})
        elif _caps:
            capabilities = { add = _caps }
        if unit.readOnlyRootFilesystem:
            readOnlyRootFilesystem = True
    }
}
