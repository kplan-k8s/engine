import schema

# Engine API for custom resource handlers (schema.CustomResourceHandler). Handlers import the
# engine and call these functions; their names and signatures are stable within a handler API
# version. Everything starting with `_` is internal.

# Handler API versions this engine supports.
HANDLER_API_VERSIONS = [1]

# Name of a resource of the instance: "<instance>-<key>".
resourceName = lambda instance: InstanceData, key: str -> str {
    "${instance.name}-${key}"
}

# Labels selecting the pods of a component (as used by the generated Services).
selectorLabels = lambda instance: InstanceData, app: schema.Application, component: str -> {str: str} {
    instance.labels_selectors | ({ "app.kubernetes.io/component" = component } if len( app.components ) > 1 else {})
}

# Name of the Service of a unit of a component, for ports without `dnsSuffix`.
serviceName = lambda instance: InstanceData, app: schema.Application, component: str, unit: str -> str {
    _serviceName( instance, component, unit, app, "" )
}

# Name of the ConfigMap holding Configuration item `dataName`.
configMapName = lambda instance: InstanceData, app: schema.Application, dataName: str -> str {
    _configMapNames( instance, app )[dataName]
}

# Name of the Secret holding Secret/SecretValue/SecretReference item `dataName`.
secretName = lambda instance: InstanceData, app: schema.Application, dataName: str -> str {
    _secretName( instance, app.data[dataName] )
}

# Public host name of the instance on the ingress gateway, with an optional suffix ("" for none).
hostName = lambda instance: InstanceData, suffix: str -> str {
    _dnsName( instance, suffix )
}

# The instance configuration (schema.InstanceConfig or a package schema extending it).
instanceConfig = lambda app: schema.Application -> any {
    _config( app )
}

# A custom resource rendered without handler: apiVersion, kind, metadata, spec and advancedDict.
# Handlers may start from it.
genericResource = lambda instance: InstanceData, key: str, resource: schema.CustomResourceExpert -> {str:} {
    _completeResource( instance, key, {
        apiVersion = resource.apiVersion
        kind = resource.kind
        metadata = {
            labels = resource.labels or {}
            annotations = resource.annotations or {}
        } | ({ name = resource.name } if resource.name else {})
        if resource.spec:
            spec = resource.spec
    } | (resource.advancedDict or {}) )
}

# An ExternalSecret filling the Secret `name` from the instance's secret store, as the engine does
# for `Secret` items: `keys` maps keys of the Secret to names of secrets in the store
# ("/<instance>/<store name>" of the platform's first secret provider), e.g.
# { "client.secret" = "clientSecret" }.
externalSecret = lambda instance: InstanceData, name: str, keys: {str: str} -> {str:} {
    _providers = [k for k, _ in instance.platform.secretProviders or {}]
    assert _providers, "externalSecret: the platform settings define no `secretProviders`"
    _items: {str: schema.DataTypes} = {
        (storeName) = schema.Secret { key = secretKey, name = name }
        for secretKey, storeName in keys
    }
    _external_secret( instance, _items, _providers[0], name, False )
}
