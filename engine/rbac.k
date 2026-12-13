import schema

_role = lambda _instance: InstanceData, app: schema.Application, name: str, access: schema.SecurityAccess -> any {
    {
        apiVersion = "rbac.authorization.k8s.io/v1"
        kind = "Role" if access.namespaced else "ClusterRole"
        metadata = {
            name = _instance.name if name == "access" else "${_instance.name}-${name}"
            if access.namespaced:
                namespace = _instance.namespace
            labels = _instance.labels_common | _instance.labels_selectors
            annotations = _instance.annotations_common
        }
        rules = [
            {
                apiGroups: [
                    apiGroup for apiGroup in (access.apiGroups if access.apiGroups else [""])
                ]
                resources: [
                    resource for resource in access.resources
                ]
                verbs: [
                    act for act in access.actions
                ]
            }
        ] if not access.advancedList else access.advancedList
    }
}

_roleBinding = lambda _instance: InstanceData, app: schema.Application, name:str, access: schema.SecurityAccess -> any {
    {
        apiVersion = "rbac.authorization.k8s.io/v1"
        kind = "RoleBinding" if access.namespaced else "ClusterRoleBinding"
        metadata = {
            name = _instance.name if name == "access" else "${_instance.name}-${name}"
            if access.namespaced:
                namespace = _instance.namespace
            labels = _instance.labels_common | _instance.labels_selectors
            annotations = _instance.annotations_common
        }
        roleRef = {
            apiGroup: "rbac.authorization.k8s.io"
            kind: "Role" if access.namespaced else "ClusterRole"
            name: _instance.name if name == "access" else "${_instance.name}-${name}"
        }
        subjects: [
            {
                kind: "ServiceAccount"
                name: _instance.name
                if not access.namespaced:
                    namespace = _instance.namespace
            }
        ]
    }
}
