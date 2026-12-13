import schema
import file

schema InstanceData:
    name: str
    namespace: str
    stage: str
    labels_selectors: {str: str}
    labels_common: {str: str}
    annotations_common: {str: str}
    platform: schema.PlatformSettings

_instanceData = lambda app: schema.Application, settings: any -> any {
    InstanceData {
        name = instanceName() or ("${app.metadata.name}-${app.metadata.suffix}" if app.metadata.suffix else app.metadata.name)
        namespace = option( key="instanceNamespace", type="str", \
                            default=file.read_env( "ARGOCD_APP_NAMESPACE" ) or settings.defaultNamespace )
        stage = option( key="instanceStage", type="str", default=settings.stage )
        labels_selectors = {
            ("app") = name
            "app.kubernetes.io/name" = app.metadata.name
            "app.kubernetes.io/instance" = name
            "${settings.vendorLabel}/environment" = stage
        }
        labels_common = settings.commonLabels | {
            "${settings.vendorLabel}/intended_stage" = app.metadata.intendedStage
        } | ({
            "${settings.vendorLabel}/owner" = app.metadata.config.metadata.owner
        } if app.metadata.config and app.metadata.config.metadata and app.metadata.config.metadata.owner else {})
        annotations_common = settings.commonAnnotations | ({
            "${settings.vendorLabel}/contact" = app.metadata.config.metadata.contact
        } if app.metadata.config and app.metadata.config.metadata and app.metadata.config.metadata.contact else {})
        platform = settings
    }
}
