import schema

_serviceaccount = lambda _instance: InstanceData, app: schema.Application -> any {
    {
        apiVersion = "v1"
        kind = "ServiceAccount"
        metadata = {
            name = _instance.name
            namespace = _instance.namespace
            labels = _instance.labels_common | _instance.labels_selectors
            annotations = _instance.annotations_common
        }
    }
}
