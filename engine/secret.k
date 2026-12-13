import schema
#import platform

_secrets = lambda _instance: InstanceData, appData: {str: schema.DataTypes} -> any {
    # Build a set of Secret names.
    names_secret = {
        (d.name or _instance.name): True
        for _, d in appData
        if d and typeof( d ) == "SecretValue"
    }
    # Every (provider, target Secret) pair becomes exactly one ExternalSecret.
    _providers = [k for k, _ in _instance.platform.secretProviders]
    _external = {
        ("${d.provider or _providers[0]}/${_secretName( _instance, d )}") = {
            provider = d.provider or _providers[0]
            target = _secretName( _instance, d )
        }
        for _, d in appData
        if d and typeof( d ) == "Secret" and (d.provider or _providers or _assertNoProvider( _instance ))
    }
    _usedProviders = {(e.provider): True for _, e in _external}
    _targets = {(e.target): [e2.provider for _, e2 in _external if e2.target == e.target] for _, e in _external}
    _conflicts = ["${t} (${', '.join( p )})" for t, p in _targets if len( p ) > 1]
    assert not _conflicts, "Secret ${', '.join( _conflicts )} would be populated by more than one secret provider. " + \
                           "Kubernetes Secrets can only be owned by one ExternalSecret: set the same `provider` " + \
                           "on all items of that Secret, or give items of different providers a different `name`."

    # Emit Secrets per name.
    secrets = [
        {
            apiVersion = "v1"
            kind = "Secret"
            metadata = {
                name = sec_name
                namespace = _instance.namespace
                labels = _instance.labels_common | _instance.labels_selectors
                annotations = _instance.annotations_common
            }

            stringData = {
                (d.key or dataName): d.value
                for dataName, d in appData
                if d and typeof( d ) == "SecretValue" and (d.name or _instance.name) == sec_name
            }
        }
        for sec_name, _ in names_secret
    ]

    # Emit External Secrets per provider and target Secret.
    ext = [
        _external_secret( _instance, appData, e.provider, e.target, len( _usedProviders ) > 1 )
        for _, e in _external
    ]

    secrets + ext
}

_assertNoProvider = lambda _instance: InstanceData -> bool {
    assert False, "A `Secret` data item does not set `provider` and the platform settings define no " + \
                  "`secretProviders`. Set `provider` on the item or add a secret provider to the platform settings."
    False
}

# ExternalSecret for all `Secret` items of `provider` that target the Kubernetes Secret `target`.
# Named after the target; the provider is appended when the application uses several providers.
# Parameters are prefixed with '_' because inside a config block a bare name resolves to a sibling
# attribute first (`target = { name = target }` would refer to itself).
_external_secret = lambda _instance: InstanceData, appData: {str: schema.DataTypes}, _provider: str, _target: str, withProvider: bool -> any {
    _sec = {
        apiVersion = "external-secrets.io/v1"
        kind = "ExternalSecret"
        metadata = {
            name = "${_target}-${_provider}" if withProvider else _target
            namespace = _instance.namespace
            labels = _instance.labels_common | _instance.labels_selectors
            annotations = _instance.annotations_common
        }

        spec = {
            secretStoreRef = {
                name = _provider
                kind = "SecretStore"
            }
            refreshInterval = _instance.platform.secretProviders[_provider].refreshInterval if _provider in _instance.platform.secretProviders else "1h"
            target = {
                name = _target
            }
            data = [
                {
                    secretKey = d.key or dataName
                    remoteRef = {
                        key = "{}/${dataName}".format( d.path or "/${_instance.name}" )
                    }
                }
                for dataName, d in appData
                if d and typeof( d ) == "Secret" \
                    and (d.provider or [k for k, _ in _instance.platform.secretProviders][0]) == _provider \
                    and _secretName( _instance, d ) == _target
            ]
        }
    }
    _sec
}

