import schema

_svcNetTool_Unit = lambda _instance: InstanceData, nt: schema.NetTool -> schema.ExecutableUnit {
    nettool = schema.ExecutableUnit {
        image = {
            repository = _instance.platform.nettool.repository
            tag = _instance.platform.nettool.tag
        }
        command = ["ping", "-i", "10", "localhost"]
        resources = {}
        # network debugging needs root and the runtime's default capabilities (level "baseline");
        # as sidecar it overrides the user of the pod
        if _instance.platform.security.enable:
            advancedDict = { securityContext = { allowPrivilegeEscalation = False, runAsNonRoot = False, runAsUser = 0, runAsGroup = 0 } }
    }
    nettool
}
