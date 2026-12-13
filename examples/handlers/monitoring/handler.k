# Custom resource handler for ServiceMonitors of the Prometheus operator (example).
#
# Packages declare what to scrape (schema ServiceMonitor, schemas.k); the handler finds the
# Service and its labels.
import engine
import schema

# Settings of the handler, set by the platform operator.
schema Settings:
    # label the Prometheus operator selects ServiceMonitors on, e.g. { release = "kube-prometheus" }
    selectorLabels?: {str: str}

# `resource` is a ServiceMonitor or, in plain form, a schema.CustomResourceExpert with the attributes
# of ServiceMonitor in `spec`.
_render = lambda instance: engine.InstanceData, app: schema.Application, key: str, resource: any, settings: {str:} -> [{str:}] {
    _s = resource if typeof( resource ) == "ServiceMonitor" else ServiceMonitor {
        **(resource.spec or {})
        name = resource.name
        labels = resource.labels
        annotations = resource.annotations
    }
    _cfg = Settings { **settings }
    _unit = _s.unit or _s.component
    assert _s.component in app.components, \
        "ServiceMonitor '${key}': component '${_s.component}' does not exist (available: ${', '.join( [n for n, _ in app.components] )})"
    _units = app.components[_s.component].units
    assert _unit in _units, \
        "ServiceMonitor '${key}': component '${_s.component}' has no unit '${_unit}' (available: ${', '.join( [n for n, _ in _units] )})"
    _ports = _units[_unit].ports or {}
    assert _s.port in _ports, \
        "ServiceMonitor '${key}': unit '${_unit}' of component '${_s.component}' has no port '${_s.port}' (available: ${', '.join( [n for n, _ in _ports] )})"
    [{
        apiVersion = _s.apiVersion
        kind = _s.kind
        metadata = {
            labels = (_s.labels or {}) | (_cfg.selectorLabels or {})
            annotations = _s.annotations or {}
        } | ({ name = _s.name } if _s.name else {})
        spec = {
            selector.matchLabels = engine.selectorLabels( instance, app, _s.component )
            endpoints = [{ port = _s.port, path = _s.path, interval = _s.interval }]
        }
    }]
}

_checkSettings = lambda settings: {str:} -> bool {
    _cfg = Settings { **settings }
    True
}

# Entry point: the functions of the handler (engine handler API 1).
handler = lambda -> {str:} {
    {
        getAPI = lambda -> int { 1 }
        kinds = lambda -> [str] { ["monitoring.coreos.com/v1/ServiceMonitor"] }
        render = _render
        checkSettings = _checkSettings
    }
}
