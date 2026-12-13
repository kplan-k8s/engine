import schema

_deployment = lambda _instance: InstanceData, app: schema.Application, componentName: str, component: schema.ComponentTypes -> any {
    selector_labels = _instance.labels_selectors | ({
        "app.kubernetes.io/component" = componentName
    } if len( app.components ) > 1 else {})
    labels = _instance.labels_common | selector_labels | { "app.kubernetes.io/version" = _componentVersion( component ) }
    theName = _resourceName( _instance, len( app.components ), componentName )
    {
        apiVersion = "apps/v1"
        kind = "Deployment"
        metadata = {
            name = theName
            namespace = _instance.namespace
            labels = labels
            annotations = _instance.annotations_common | ({
                "kplan.io/config" = _config2YAML( app.metadata.config )
            } if app.metadata.config else {})
        }
        spec = {
            replicas = _nrReplicas( component )
            revisionHistoryLimit: _instance.platform.revisionHistoryLimit
            strategy = {
                if any _, vol in app.data { typeof( vol ) == "Persistence" and typeof( vol.volume ) == "VolumeExisting" }:
                    type = "Recreate"
                else:
                    type = "RollingUpdate" if component.rolling else "Recreate"
            }
            selector.matchLabels = selector_labels
            template = {
                metadata = {
                    labels = labels
                    annotations = _instance.annotations_common
                }
                spec = _pod( _instance, app, componentName, component )
            }
        }
    }
}

_statefulset = lambda _instance: InstanceData, app: schema.Application, componentName: str, component: schema.ComponentTypes -> any {
    selector_labels = _instance.labels_selectors | ({
        "app.kubernetes.io/component" = componentName
    } if len( app.components ) > 1 else {})
    labels = _instance.labels_common | selector_labels | { "app.kubernetes.io/version" = _componentVersion( component ) }
    theName = _resourceName( _instance, len( app.components ), componentName )
    {
        apiVersion = "apps/v1"
        kind = "StatefulSet"
        metadata = {
            name = theName
            namespace = _instance.namespace
            labels = labels
            annotations = _instance.annotations_common | ({
                "kplan.io/config" = _config2YAML( app.metadata.config )
            } if app.metadata.config else {})
        }
        spec = {
            replicas = _nrReplicas( component )
            revisionHistoryLimit: _instance.platform.revisionHistoryLimit
            selector.matchLabels = selector_labels
            template = {
                metadata = {
                    labels = labels
                    annotations = _instance.annotations_common
                }
                spec = _pod( _instance, app, componentName, component )
            }
        }
    }
}

_daemonset = lambda _instance: InstanceData, app: schema.Application, componentName: str, component: schema.ComponentTypes -> any {
    selector_labels = _instance.labels_selectors | ({
        "app.kubernetes.io/component" = componentName
    } if len( app.components ) > 1 else {})
    labels = _instance.labels_common | selector_labels | { "app.kubernetes.io/version" = _componentVersion( component ) }
    theName = _resourceName( _instance, len( app.components ), componentName )
    {
        apiVersion = "apps/v1"
        kind = "DaemonSet"
        metadata = {
            name = theName
            namespace = _instance.namespace
            labels = labels
            annotations = _instance.annotations_common | ({
                "kplan.io/config" = _config2YAML( app.metadata.config )
            } if app.metadata.config else {})
        }
        spec = {
            revisionHistoryLimit: _instance.platform.revisionHistoryLimit
            selector.matchLabels = selector_labels
            template = {
                metadata = {
                    labels = labels
                    annotations = _instance.annotations_common
                }
                spec = _pod( _instance, app, componentName, component )
            }
        }
    }
}
