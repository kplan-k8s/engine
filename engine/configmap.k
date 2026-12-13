import schema

_configmaps = lambda _instance: InstanceData, app: schema.Application -> any {
    # Build a set of ConfigMap names.
    _cmOf = _configMapNames( _instance, app )
    names = {(n): True for _, n in _cmOf}

    # Emit ConfigMaps per name.
    [
        {
            apiVersion = "v1"
            kind = "ConfigMap"
            metadata = {
                name = cm_name
                namespace = _instance.namespace
                labels = _instance.labels_common | _instance.labels_selectors
                annotations = _instance.annotations_common
            }

            data = {
                (d.key or dataName): d.value

                for dataName, d in app.data
                if d and typeof( d ) == "Configuration" and _cmOf[dataName] == cm_name
            }
        }
        for cm_name, _ in names
    ]
}
