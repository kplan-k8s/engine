import schema

# runOnDeploy: the sync waits for the Job, so it must end: after this many seconds (unless the
# component sets `timeout`), or after this many retries
_RUN_ON_DEPLOY_TIMEOUT = 600
_RUN_ON_DEPLOY_RETRIES = 2

# the time limit of a run of the task (Job spec.activeDeadlineSeconds), None for none
_taskTimeout = lambda component: schema.ComponentTypes -> any {
    component.timeout or (_RUN_ON_DEPLOY_TIMEOUT if component.runOnDeploy else None)
}

_job = lambda _instance: InstanceData, app: schema.Application, name: str, component: schema.ComponentTypes -> any {
    selector_labels = _instance.labels_selectors | ({
        "app.kubernetes.io/component" = name
    } if len( app.components ) > 1 else {})
    labels = _instance.labels_common | selector_labels | { "app.kubernetes.io/version" = _componentVersion( component ) }
    componentName = _resourceName( _instance, len( app.components ), name )
    {
        apiVersion = "batch/v1"
        kind = "Job"
        metadata = {
            name = componentName
            namespace = _instance.namespace
            labels = labels
            annotations = _instance.annotations_common | ({
                "kplan.io/config" = _config2YAML( app.metadata.config )
            } if app.metadata.config else {}) | ({
                # runOnDeploy: an Argo CD Sync hook, run on every sync; deleted before the next run,
                # so that a changed pod template (immutable in a Job) replaces the Job
                "argocd.argoproj.io/hook" = "Sync"
                "argocd.argoproj.io/hook-delete-policy" = "BeforeHookCreation"
            } if component.runOnDeploy else {})
        }
        spec = {
            if _taskTimeout( component ):
                activeDeadlineSeconds = _taskTimeout( component )
            if component.runOnDeploy:
                backoffLimit = _RUN_ON_DEPLOY_RETRIES
            template = {
                metadata = {
                    labels = labels
                    annotations = _instance.annotations_common
                }
                spec = _pod( _instance, app, name, component )
            }
        }
    }
}

_cronjob = lambda _instance: InstanceData, app: schema.Application, name: str, component: schema.ComponentTypes -> any {
    selector_labels = _instance.labels_selectors | ({
        "app.kubernetes.io/component" = name
    } if len( app.components ) > 1 else {})
    labels = _instance.labels_common | selector_labels | { "app.kubernetes.io/version" = _componentVersion( component ) }
    componentName = _resourceName( _instance, len( app.components ), name )
    {
        apiVersion = "batch/v1"
        kind = "CronJob"
        metadata = {
            name = componentName
            namespace = _instance.namespace
            labels = labels
            annotations = _instance.annotations_common | ({
                "kplan.io/config" = _config2YAML( app.metadata.config )
            } if app.metadata.config else {})
        }
        spec = {
            schedule = component.schedule
            concurrencyPolicy = "Forbid"
            suspend = False
            successfulJobsHistoryLimit = 3
            failedJobsHistoryLimit = 1
            jobTemplate = {
                metadata = {
                    name = "${_instance.name.title()} Run"
                    annotations = _instance.annotations_common
                    labels = labels
                    annotations = _instance.annotations_common
                }
                spec = {
                    if _taskTimeout( component ):
                        activeDeadlineSeconds = _taskTimeout( component )
                    template = {
                        metadata = {
                            labels = labels | { "${_instance.platform.vendorLabel}/jobs" = _instance.name }
                            annotations = _instance.annotations_common
                        }
                        spec = _pod( _instance, app, name, component )
                    }
                }
            }
        }
    }
}
