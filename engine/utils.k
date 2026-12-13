import schema
import file

instanceName = lambda -> str {
    option( key="instanceName", type="str", \
            default=file.read_env( "ARGOCD_APP_NAME" ) or "")
}

_resourceName = lambda _instance: InstanceData, count: int, name: str -> str {
    if count > 1 and _instance.name.replace( "-", "_" ) != name.replace( "-", "_" ):
        _the_name = "${_instance.name}-${name}"
    else:
        _the_name = _instance.name    
    _the_name
}

_dataResourceName = lambda _instance: InstanceData, item: schema.DataResource, dataName: str -> any {
    _r = {
        volume = item.volume or dataName
        # an explicit name is used as is; otherwise items with a volume get their own resource
        name = item.name or ("${_instance.name}-${item.volume}" if item.volume else _instance.name)
    }
    _r
}

# Name of the ConfigMap holding each Configuration item (data name -> ConfigMap name).
# Items with an explicit `name` go into that ConfigMap; other items with `volume` are grouped into
# "<instance>-<volume>" ConfigMaps. If only one ConfigMap results and no explicit `name` is given,
# it is named after the instance. This is the single source of
# truth for ConfigMap names, used by the ConfigMap generator, env vars and volumes.
_configMapNames = lambda _instance: InstanceData, app: schema.Application -> {str:str} {
    _rn = {
        (dataName) = _dataResourceName( _instance, d as schema.Configuration, dataName ).name
        for dataName, d in app.data if d and typeof( d ) == "Configuration"
    } if app.data else {}
    _distinct = {(n): True for _, n in _rn}
    {
        (dataName) = n if len( _distinct ) > 1 or app.data[dataName].name else _instance.name
        for dataName, n in _rn
    }
}

# Pod volume name for a data item without `volume`: the data name with '_' replaced by '-'
# (pod volume names must be DNS labels). Every pod volume named after a data item uses it.
_volumeName = lambda dataName: str -> str {
    dataName.replace( "_", "-" )
}

# Name of the Secret holding a Secret/SecretValue/SecretReference item.
_secretName = lambda _instance: InstanceData, item: any -> str {
    item.name or _instance.name
}

_componentVersion = lambda component: schema.ComponentTypes -> str {
    [unit for unitName, unit in component.units][0].image.tag
}

# Name of the Service for unit `unitName` of component `name`. Every producer and consumer of a
# Service name (Service, HTTPRoute backendRefs, env vars of managed services) must use this function.
_serviceName = lambda _instance: InstanceData, name: str, unitName: str app: schema.Application, suffix: str -> str {
    _count = len( [c_n for c_n, c in app.components if typeof( c ) in ["ComponentService", "ComponentDaemon"]] )
    if _count > 1 and _instance.name.replace( "-", "_" ) != name.replace( "-", "_" ):
        the_name = "${_instance.name}-${name}-${unitName}" if name != unitName else "${_instance.name}-${name}"
    else:
        # count the service units of this component (not of the first one, which caused duplicate names)
        _count = len( [u_n for u_n, u in app.components[name].units if typeof( u ) == "ServiceUnit"] )
        if _count == 1:
            the_name = _instance.name
        else:
            the_name = "${_instance.name}-${unitName}" if _instance.name.replace( "-", "_" ) != unitName.replace( "-", "_" ) else _instance.name
    "{}{}".format( the_name, "-${suffix}" if suffix else "" )
}

# Volumes of VolumeSets do not count for the single-claim name.
_pvcName = lambda _instance: InstanceData, app: schema.Application, name: str, vol: schema.VolumeRequest -> str {
    vol.name if vol.name else \
    _instance.name if len( [n for n,d in app.data if d and typeof( d ) == "Persistence" and typeof( d.volume ) in ["VolumeRequest", "VolumeExisting", "VolumeRemote"] and n not in _volumeSetItems( app )] ) == 1 else \
    "${_instance.name}-${vol.suffix}" if vol.suffix else \
    "${_instance.name}-${name}"
    # _instance.name if len( [n for n,d in app.data if d and typeof( d ) == "VolumeRequest"] ) == 1 else \
}

# Gateway used for the instance stage; stages without an own entry fall back to the 'eval' gateway.
_gateway = lambda _instance: InstanceData -> schema.GatewayAPIGateway {
    _ingress = _instance.platform.networking.ingress
    _gw = _ingress[_instance.stage] or _ingress["eval"]
    assert _gw, "platform settings: networking.ingress has no entry for stage '${_instance.stage}' and no 'eval' fallback. " + \
                "Add an ingress gateway for this stage to the platform settings."
    _gw
}

_dnsName = lambda _instance: InstanceData, suffix: str -> str {
    hostname = "${_instance.name}-${suffix}" if suffix else _instance.name
    "${hostname}.${_gateway( _instance ).domain}"
}

_inclusterName = lambda _instance: InstanceData, suffix: str -> str {
    hostname = "${_instance.name}-${suffix}" if suffix else _instance.name
    hostname
}

_domainName = lambda _instance: InstanceData, param: str -> str {
    _parts = _dnsName( _instance, "" ).split( "." )
    _parts = _parts[1:] if not param else _parts[int(param):]
    ".".join( _parts )
}

_urlClientView = lambda _instance: InstanceData, path: str -> str {
    the_url = "https://${_dnsName( _instance, None )}" if path == Undefined else "https://${_dnsName( _instance, None )}${path}"
    the_url
}

_portNr = lambda port: schema.Port -> int {
    if port.svcPort:
        n = port.svcPort
    else:
        n = 80 if port.protocol == "http" else 443 if port.protocol == "https" else port.port
    n
}

_portByName = lambda unit: schema.UnitTypes, param: str -> str {
    _key = param if param else [k for k,v in unit.ports][0]
    str( unit.ports[_key].port )
}

_networkRange = lambda _instance: InstanceData, param: str -> str {
    _r = _instance.platform.networking.rangeHosts if param == "hosts" else \
         _instance.platform.networking.rangeServices if param == "services" else \
         "invalid selector"
    _r
}

_nrReplicas = lambda component: schema.ComponentTypes -> int {
    _r = 3 if component.criticality == "critical" else 2 if component.criticality == "high" else 1
    _r
}

_config2YAML = lambda value: any -> any {
    '"{}"'.format( value ) if typeof( value ) == "str" else \
    "{}".format( value ) if typeof( value ) == "list" else \
    value if typeof( value ) in ["int", "bool", "float", "UndefinedType"] else \
        ", ".join( ["{} = {}".format( k, _value2YAML( v )) for k, v in value if typeof( v ) != "UndefinedType" and k != "metadata"] ).replace( "} }", "}}" )
}

_value2YAML = lambda value: any -> str {
    "{}{}{}{}".format( _type2Text( value ), "{" if _type2Text( value ) else "", _config2YAML( value ), "}" if _type2Text( value ) else "" )
}

_type2Text = lambda value: any -> str {
    "" if typeof( value ) in ["str", "int", "bool", "float", "list", "UndefinedType"] else \
    "{} ".format( typeof( value ))
}

# OpenID Connect issuer of an application: its own; else the platform's, with the application id
# (default: the instance name) filled in (issuer) or appended (issuerBase).
_issuer = lambda _instance: InstanceData, auth: schema.AuthenticationSettings -> str {
    _id = auth.applicationId or _instance.name
    _r = auth.issuer if auth.issuer \
         else _instance.platform.authentication.issuer.replace( "{applicationId}", _id ) if _instance.platform.authentication.issuer \
         else "${_instance.platform.authentication.issuerBase}${_id}"
    _r
}

# The platform's OpenID Connect endpoints for an application, with its id filled in.
_oidcEndpoints = lambda _instance: InstanceData, auth: schema.AuthenticationSettings -> schema.OIDCEndpoints {
    _e = _instance.platform.authentication.endpoints
    _id = auth.applicationId or _instance.name
    _r = schema.OIDCEndpoints {
        authorization = _e.authorization.replace( "{applicationId}", _id )
        token = _e.token.replace( "{applicationId}", _id )
        jwks = _e.jwks.replace( "{applicationId}", _id )
    }
    _r
}
