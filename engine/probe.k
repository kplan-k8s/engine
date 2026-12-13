import schema

_probe = lambda _instance: InstanceData, probe_type: str, app: schema.Application, probe: schema.HealthProbeTypes, unit: schema.UnitTypes -> any {
    # readiness and liveness: the platform's profile "normal" with the attributes the profile
    # the instance chooses sets
    _timing = _probeTiming( _instance.platform, _config( app ).probeTiming or "normal" )
    _base = {
        periodSeconds = 1 if probe_type == "startup" else \
                        (_timing.livenessInterval or _timing.interval) if probe_type == "live" else \
                        _timing.interval
        timeoutSeconds = _instance.platform.probes.normal.timeout if probe_type == "startup" else _timing.timeout
        if probe_type == "startup":
            failureThreshold = probe?.budget or _instance.platform.probes.normal.startupFailures
        else:
            failureThreshold = _timing.failures
        initialDelaySeconds = _timing.delay if probe_type != "startup" else 2

        if probe.command:
            exec = {command = probe.command}
        if probe.socket:
            tcpSocket = {
                port = probe.socket
            }
        if probe.http:
            httpGet = {
                if typeof( probe.http ) == "str":
                    path = probe.http
                    port = [k for k,v in unit.ports][0]
                else:
                    path = probe.http.path
                    port = probe.http.port
                    if probe.http.hostHeader:
                        httpHeaders = [{
                            name = "Host"
                            value = _dnsName( _instance, None )
                        }]
            }
    }
    _base
}

# Probe timing of a profile (`InstanceConfig.probeTiming`): the profile "normal", overridden attribute by
# attribute by the platform's entry for the profile, if any.
_probeTiming = lambda platform: schema.PlatformSettings, timing: str -> {str:} {
    _p = platform.probes.normal
    _e = platform.probes[timing] or {}
    _set = lambda v: any -> bool { v != Undefined and v != None }
    {
        interval = _e.interval if _set( _e.interval ) else _p.interval
        livenessInterval = _e.livenessInterval if _set( _e.livenessInterval ) else _p.livenessInterval
        timeout = _e.timeout if _set( _e.timeout ) else _p.timeout
        failures = _e.failures if _set( _e.failures ) else _p.failures
        delay = _e.delay if _set( _e.delay ) else _p.delay
    }
}
