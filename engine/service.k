import schema

_service = lambda _instance: InstanceData, app: schema.Application, componentName: str, unitName: str, unit: schema.ServiceUnit, svc_type: str, exposure_types: [str] -> any {
    selector_labels = _instance.labels_selectors | ({
        "app.kubernetes.io/component" = componentName
    } if len( app.components ) > 1 else {})
    labels = _instance.labels_common | selector_labels
    _suffixes = {
        (p.dnsSuffix or ""): True
        for _, p in unit.ports
        if p.expose in exposure_types
    }
    # sessionAffinity is set per port, but Kubernetes applies it to the whole Service
    _mixed = [
        ", ".join( [port_name for port_name, p in unit.ports if p.expose in exposure_types and p.dnsSuffix == suffix] )
        for suffix, _ in _suffixes
        if len( {(p.sessionAffinity or "None"): True for _, p in unit.ports if p.expose in exposure_types and p.dnsSuffix == suffix} ) > 1
    ]
    assert not _mixed, "ports ${'; '.join( _mixed )} of component '${componentName}', unit '${unitName}' share a Service but differ in " + \
                       "sessionAffinity; set the same value, or give them different dnsSuffix values"
    _lst = [
        {
            apiVersion = "v1"
            kind = "Service"
            metadata = {
                name = _serviceName( _instance, componentName, unitName, app, _serviceSuffix( unit, suffix, exposure_types ) )
                namespace = _instance.namespace
                labels = labels
                annotations = _instance.annotations_common | ({
                    (_instance.platform.networking.keyLBAllocation): " ".join( [p.lbAllocation for _, p in unit.ports if p.expose == "direct" and p.dnsSuffix == suffix])
                } if _instance.platform.networking.keyLBAllocation and any _, p in unit.ports {p.expose == "direct" and p.dnsSuffix == suffix and p.lbAllocation} else {}) | ({
                    # servicename = _serviceName( _instance, componentName, unitName, app, suffix if suffix else "" )
                    # p1 = [c_n for c_n, c in app.components if typeof( c ) == "ComponentService"]
                    # p2 = len([c.units for _, c in app.components if typeof(c) == "ComponentService"])
                    # p3_0 = [u_n for u_n, u in [c.units for _, c in app.components if typeof( c ) == "ComponentService"][0] if typeof( u ) == "ServiceUnit"]
                    # # p3_1 = [c.units for _, c in app.components if typeof( c ) == "ComponentService"][1] # if typeof( u ) == "ServiceUnit"
                    # p4 = len( [u_n for u_n, u in [c.units for _, c in app.components if typeof( c ) == "ComponentService"][0] if typeof( u ) == "ServiceUnit"] )
                })
                if (_instance.platform.networking.keyDNSAllocation) and (suffix or (svc_type == "LoadBalancer" and _hostForDirect( app ))):
                    annotations = annotations | {
                        (_instance.platform.networking.keyDNSAllocation) = _dnsName( _instance, suffix )
                    }
            }
            spec = {
                selector = selector_labels
                ports = [
                    {
                        name = port_name
                        port = _portNr( p )
                        protocol = "TCP" if p.protocol in ["http", "https", "tcp"] else "UDP"
                        targetPort = port_name
                    }
                    for port_name, p in unit.ports if p.expose in exposure_types and p.dnsSuffix == suffix
                ]
                type = svc_type
                if any _, p in unit.ports { p.expose in exposure_types and p.dnsSuffix == suffix and p.sessionAffinity == "ClientIP" }:
                    sessionAffinity = "ClientIP"
            }
        }
        for suffix, _ in _suffixes
    ]
    _lst
}


# Whether the application's only LoadBalancer Service without a dnsSuffix may take the instance's
# host name "<instance>.<domain>": only if no port is published on the gateway (whose HTTP routes
# use that name) and no other unit also has direct ports without a suffix.
_hostForDirect = lambda app: schema.Application -> bool {
    _ports = [
        { unit = "${cName}/${uName}", port = p }
        for cName, c in app.components
        for uName, u in ( c.units if typeof( c ) == "ComponentService" else {} )
        for _, p in ( u.ports or {} if typeof( u ) == "ServiceUnit" else {} )
    ]
    _units = {e.unit: True for e in _ports if e.port.expose == "direct" and not e.port.dnsSuffix}
    not any e in _ports { e.port.expose == "ingress" and e.port.protocol in ["http", "https"] } and len( _units ) == 1
}

_serviceCluster = lambda _instance: InstanceData, app: schema.Application, componentName: str, unitName: str, unit: schema.ServiceUnit -> any {
    _service( _instance, app, componentName, unitName, unit, "ClusterIP", ["no", "ingress"] )
}

_serviceLB = lambda _instance: InstanceData, app: schema.Application, componentName: str, unitName: str, unit: schema.ServiceUnit -> any {
    _service( _instance, app, componentName, unitName, unit, "LoadBalancer", ["direct"] )
}

# Name suffix of the Service for the ports of `unit` with `dnsSuffix` `suffix` ("" for none) and an
# `expose` in `exposure_types`.
_serviceSuffix = lambda unit: schema.ServiceUnit, suffix: str, exposure_types: [str] -> str {
    _ports = [port_name for port_name, p in unit.ports if p.expose in exposure_types and p.dnsSuffix == suffix]
    _r = suffix if suffix else \
         "" if any port_name in _ports { unit.ports[port_name].expose == "ingress" } else \
         "" if len( unit.ports ) == 1 else \
         "-".join( _ports )
    _r
}

# URL by which other components of the package reach port `param` ("<component>" or
# "<component>.<port>"; without a port name, its only http or https port) of a component: the Service's name, the scheme of the port's protocol and
# the Service's port if it is not the scheme's default.
_componentUrl = lambda _instance: InstanceData, app: schema.Application, param: str -> str {
    _parts = param.split( "." ) if param else []
    _cName = _parts[0] if _parts else ""
    _pName = _parts[1] if len( _parts ) > 1 else ""
    _c = app.components[_cName] if _cName and _cName in app.components else None
    assert _c and typeof( _c ) in ["ComponentService", "ComponentDaemon"], \
        "resolve code 'component-url': '${_cName}' is not a service component of the package; param is '<component>' or '<component>.<port>'"
    _found = [
        [unitName, portName]
        for unitName, u in _c.units
        for portName, p in ( u.ports if typeof( u ) == "ServiceUnit" else {} )
        if ( portName == _pName if _pName else p.protocol in ["http", "https"] ) and p.expose in ["no", "ingress", "direct"]
    ]
    assert _found, "resolve code 'component-url': component '${_cName}' has no ${'port \'' + _pName + '\'' if _pName else 'http or https port'} with a Service"
    assert len( _found ) == 1, "resolve code 'component-url': component '${_cName}' has several http/https ports (${', '.join( [f[1] for f in _found] )}); name one: '${_cName}.<port>'"
    _unit = _c.units[_found[0][0]]
    _port = _unit.ports[_found[0][1]]
    assert _port.protocol in ["http", "https"], \
        "resolve code 'component-url': port '${_found[0][1]}' of component '${_cName}' is '${_port.protocol}', not http or https; use 'incluster'"
    _host = _serviceName( _instance, _cName, _found[0][0], app, \
                          _serviceSuffix( _unit, _port.dnsSuffix or "", ["direct"] if _port.expose == "direct" else ["no", "ingress"] ) )
    _n = _portNr( _port )
    _url = "${_port.protocol}://${_host}" + ( "" if _n == ( 80 if _port.protocol == "http" else 443 ) else ":${_n}" )
    _url
}
