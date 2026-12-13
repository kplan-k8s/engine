import schema

# add httproute for ports
# - protocol: http, https
# - expose: yes
#
# rules:
# - / if no ingress
# - defined by ingress
#
# parent: pre-defined by platform
_httproute = lambda _instance: InstanceData, app: schema.Application, name: str, component: schema.ComponentService | schema.ComponentDaemon -> any {
    _check = {
        "v" = True
        #for _, component in app.components if typeof( component ) == "ComponentService" \
        for unitName, unit in component.units if typeof( unit ) == "ServiceUnit" \
        for portName, port in unit.ports if port.protocol in ["http", "https"] and port.expose == "ingress"
    }
    componentName = _resourceName( _instance, len( app.components ), name )
    {
        apiVersion = "gateway.networking.k8s.io/v1"
        kind = "HTTPRoute"
        metadata = {
            name = componentName
            namespace = _instance.namespace
            labels = _instance.labels_common | _instance.labels_selectors
            annotations = _instance.annotations_common
        }
        spec = {
            hostnames = [_dnsName( _instance, None )]
            parentRefs = [
                {
                    group = "gateway.networking.k8s.io"
                    kind = "Gateway"
                    name = _gateway( _instance ).name
                    namespace = _gateway( _instance ).namespace
                    if _gateway( _instance ).section:
                        sectionName = _gateway( _instance ).section
                }
            ]
            rules = [
                {
                    matches = [
                        {
                            path = {
                                value = "/"
                                type = "PathPrefix"
                            }
                        }
                    ]
                    backendRefs = [
                        {
                            group = ""
                            kind = "Service"
                            name = _serviceName( _instance, name, unitName, app, port.dnsSuffix )
                            # name = _serviceName( _instance, name, unitName, app, \
                            #                         "" if any p in [p for _, p in unit.ports if p.expose in exposure_types and p.dnsSuffix == suffix] {p.expose == "ingress"} else \
                            #                         "" if len( [port_name for port_name, p in unit.ports if p.expose == "ingress"] ) > 1 else \
                            #                         "-".join( [port_name for port_name, p in unit.ports if p.expose == "ingress"] ))
                            #                         # "" if len( unit.ports ) == len( [port_name for port_name, p in unit.ports if p.expose in exposure_types and p.dnsSuffix == suffix] ) else \
                            namespace = _instance.namespace
                            "port" = _portNr( port )
                        }
                    ]
                }
                for unitName, unit in component.units if typeof( unit ) == "ServiceUnit" \
                for portName, port in unit.ports if port.protocol in ["http", "https"] and port.expose == "ingress" and not port.ingress
            ] + [
                {
                    matches = [
                        {
                            path = {
                                value = ingress.prefix
                                type = "PathPrefix"
                            }
                        }
                    ]
                    backendRefs = [
                        {
                            group = ""
                            kind = "Service"
                            name = _serviceName( _instance, name, unitName, app, port.dnsSuffix )
                            namespace = _instance.namespace
                            "port" = _portNr( port )
                        }
                    ]
                    if ingress.timeout:
                        timeouts = {
                            backendRequest = "${ingress.timeout}s"
                        }
                    if ingress.backendPrefix or ingress.headers:
                        filters = [
                            {
                                type = "URLRewrite"
                                urlRewrite = {
                                    path = {
                                        replacePrefixMatch = ingress.backendPrefix
                                        type: "ReplacePrefixMatch"
                                    }
                                }
                            }
                        ] if ingress.backendPrefix else []
                        filters += [
                            {
                                type = "RequestHeaderModifier"
                                requestHeaderModifier = {
                                    if any h in ingress.headers { h.action == "set" }:
                                        set = [{ name = h.name, value = h.value } for h in ingress.headers if h.action == "set"]
                                    if any h in ingress.headers { h.action == "add" }:
                                        add = [{ name = h.name, value = h.value } for h in ingress.headers if h.action == "add"]
                                }
                            }
                        ] if ingress.headers else []
                }
                for unitName, unit in component.units if typeof( unit ) == "ServiceUnit" \
                for portName, port in unit.ports if (port.protocol in ["http", "https"] and port.expose == "ingress" and port.ingress) \
                for ingressName, ingress in port.ingress if typeof( ingress ) == "HttpRoute"
            ] + [
                {
                    matches = [
                        {
                            path = {
                                value = "/"
                                type = "Exact"
                            }
                        }
                    ]
                    filters = [
                        {
                            type = "RequestRedirect"
                            requestRedirect = {
                                path = {
                                    replaceFullPath = ingress.prefix
                                    type: "ReplaceFullPath"
                                }
                                statusCode = 302
                            }
                        }
                    ]
                }
                for unitName, unit in component.units if typeof( unit ) == "ServiceUnit" \
                for portName, port in unit.ports if (port.protocol in ["http", "https"] and port.expose == "ingress" and port.ingress) \
                for ingressName, ingress in port.ingress if typeof( ingress ) == "HttpRoute" and ingress.redirectRoot
            ]
        }
    } if _check.v else {}
}
