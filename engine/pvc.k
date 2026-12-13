import schema

_pvc = lambda _instance: InstanceData, app: schema.Application, dataName: str, persistence: schema.Persistence -> any {
    _spec = (app.metadata.persistence or {})[dataName]
    _size = persistence.volume.size or _spec?.size
    assert _size, "no size for volume '${dataName}': set `size` on the VolumeRequest in InstanceConfig.persistence, " + \
                  "or declare `metadata.persistence.${dataName}.size` in the package"
    {
        apiVersion = "v1"
        kind = "PersistentVolumeClaim"
        metadata = {
            name = _pvcName( _instance, app, dataName, persistence.volume as schema.VolumeRequest )
            namespace = _instance.namespace
            labels = _instance.labels_common | _instance.labels_selectors
            annotations = _instance.annotations_common
        }

        spec = {
            accessModes = [persistence.volume.accessMode]
            storageClassName = persistence.volume.class if persistence.volume.class else \
                               _instance.platform.persistence[_spec.pattern] if _spec?.pattern and _instance.platform.persistence[_spec.pattern] else \
                               _instance.platform.storageClass
            resources = {
                requests = {
                    storage = _size
                }
            }
        }
    }
}
