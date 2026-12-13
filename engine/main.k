import schema
import manifests

type ComponentServiceCast = {str: schema.ComponentTypes}

render = lambda app: schema.Application, settings: any, instance_config: any -> str {
    _r = renderResources( instantiate( app, instance_config ), settings )
    manifests.yaml_stream( _r )
}

# The application with the instance configuration stored in its metadata, as `renderResources`
# expects it. The package's storage requirements are in its metadata (`metadata.persistence`).
instantiate = lambda app: schema.Application, instance_config: any -> schema.Application {
    if instance_config:
        app.metadata.config = instance_config
    app
}

renderResources = lambda app: schema.Application, settings: any -> any {
    _checkStorageReferences( app )
    _instance = _instanceData( app, settings )

    # volumes the instance binds to the package's storage requirements
    app.data = {
        **(app.data or {})
        **_boundPersistence( app )
    }
    app.components = _componentsWithVolumeSets( app )

    app.components = {
        **app.components
        **{
            (svcName) = schema.ComponentService {
                _isManaged = True
                # numeric user of the official image, required to run as non-root
                uid = 999
                gid = 999
                units = {
                    redis = _svcRedis_Unit( _instance, svc as schema.Redis )
                }
            }
            for svcName, svc in app.services if app.services and typeof( svc ) == "Redis"
        }
        **{
            (svcName) = schema.ComponentService {
                _isManaged = True
                # numeric id of user "memcache" of the official image, required to run as non-root
                uid = 11211
                gid = 11211
                units = {
                    memcached = _svcMemcached_Unit( _instance, svc as schema.Memcached )
                }
            }
            for svcName, svc in app.services if app.services and typeof( svc ) == "Memcached"
        }
        **{
            (ntName) = schema.ComponentWorker {
                _isManaged = True
                # network debugging needs root (level "baseline")
                uid = 0
                gid = 0
                units = {
                    nettool = _svcNetTool_Unit( _instance, nt as schema.NetTool )
                }
            }
            for ntName, nt in app.services if app.services and typeof( nt ) == "NetTool" and not nt.component
        }
    }

    # instance overrides, also for engine-managed components
    app.components = _componentsWithOverrides( app )

    if app.security:
        roles = [
            _role( _instance, app, name, security as schema.SecurityAccess )
            for name, security in app.security
            if typeof( security ) == "SecurityAccess"
        ]
        roleBindings = [
            _roleBinding( _instance, app, name, security as schema.SecurityAccess )
            for name, security in app.security
            if typeof( security ) == "SecurityAccess"
        ]
    else:
        roles = []
        roleBindings = []
    
    configmaps = _configmaps( _instance, app ) if app.data else []

    # login at the gateway: upfront authentication services, used if the instance requires a login
    _upfront: {str: schema.AuthenticationSettings} = {
        (n) = s as schema.AuthenticationSettings
        for n, s in app.services or {}
        if typeof( s ) == "AuthenticationSettings" and s.upfront
    } if _config( app )?.requireLogin else {}
    assert not _config( app )?.requireLogin or _upfront, \
        "requireLogin is set, but the package has no upfront AuthenticationSettings: it either logs users in itself or offers no login"

    _data: {str: schema.DataTypes} = {
        **app.data
        # Secret for Database credentials
        **{
            (svc.credentials.usernameKey or "dbUser" if v_type == "username" else \
             svc.credentials.passwordKey or "dbPassword" if v_type == "password" else \
             svc.urlKey or "dbURL" if v_type == "url" else "") = schema.Secret {
                if svc.credentials.name:
                    name = svc.credentials.name
                if svc.component:
                    component = svc.component
            }
            for svcName, svc in app.services
            for v_name, v_type in svc.env
            if app.services and typeof( svc ) == "Database" and svc.env and svc.credentials and v_type in ["username", "password", "url"]
        }
        # Secret for LDAP credentials
        **{
            (svc.credentials?.usernameKey or _instance.platform.ldapServer.credentials?.usernameKey or "ldapUser" if v_type == "username" else \
             svc.credentials?.passwordKey or _instance.platform.ldapServer.credentials?.passwordKey or "ldapPassword" if v_type == "password" else "") = schema.Secret {
                if svc.credentials?.name:
                    name = svc.credentials?.name
                elif _instance.platform.ldapServer.credentials?.name:
                    name = _instance.platform.ldapServer.credentials?.name
                if svc.component:
                    component = svc.component
            }
            for svcName, svc in app.services
            for v_name, v_type in svc.env
            if app.services and typeof( svc ) == "LDAPSettings" and svc.env and (svc.credentials or _instance.platform.ldapServer.credentials) and v_type in ["username", "password"]
        }
        # Secret for Mail server credentials
        **{
            (_instance.platform.email.server.credentials.usernameKey or "smtpUser" if v_type == "username" else \
             _instance.platform.email.server.credentials.passwordKey or "smtpPassword" if v_type == "password" else "") = schema.Secret {
                if _instance.platform.email.server.credentials.name:
                    name = _instance.platform.email.server.credentials.name
                if svc.component:
                    component = svc.component
            }
            for svcName, svc in app.services
            for v_name, v_type in svc.env
            if app.services and typeof( svc ) == "EMailSettings" and svc.env and _instance.platform.email.server.credentials and v_type in ["username", "password"]
        }
        # Secret for OIDC client credentials
        **{
            (svc.oidcClient.usernameKey or "clientId" if v_type == "clientId" else \
             svc.oidcClient.passwordKey or "clientSecret" if v_type == "clientSecret" else "") = schema.Secret {
                if svc.oidcClient.name:
                    name = svc.oidcClient.name
                if svc.component:
                    component = svc.component
            }
            for svcName, svc in app.services
            for v_name, v_type in svc.env
            if app.services and typeof( svc ) == "AuthenticationSettings" and svc.env and svc.oidcClient and v_type in ["clientId", "clientSecret"]
        }
    }
    secrets = _secrets( _instance, _data ) if _data else []
    certificates = _certificates( _instance, app )
    
    pvcs = [
        _pvc( _instance, app, dataName, data as schema.Persistence )
        for dataName, data in app.data
        if data and typeof( data ) == "Persistence" and typeof( data.volume ) == "VolumeRequest"
    ] if app.data else []
    
    _svc_1 = [
        _serviceCluster( _instance, app, componentName, unitName, unit )
        for componentName, component in app.components
        for unitName, unit in component.units
        if typeof( component ) in ["ComponentService", "ComponentDaemon"] and typeof( unit ) == "ServiceUnit" and unit.ports and any _, p in unit.ports { p.expose in ["no", "ingress"] }
    ]
    _svc_2 = [
        _serviceLB( _instance, app, componentName, unitName, unit )
        for componentName, component in app.components
        for unitName, unit in component.units
        if typeof( component ) in ["ComponentService", "ComponentDaemon"] and typeof( unit ) == "ServiceUnit" and unit.ports and any _, p in unit.ports { p.expose == "direct" }
    ]
    services = [i for x in _svc_1 for i in x] + [i for x in _svc_2 for i in x]
    _longNames = [s.metadata.name for s in services if len( s.metadata.name ) > 63]
    assert not _longNames, "Service name(s) ${', '.join( _longNames )} exceed the Kubernetes limit of 63 characters; " + \
                           "shorten metadata.name, metadata.suffix, component, unit or port names"


    _routes = [
        _httproute( _instance, app, componentName, component as schema.ComponentService )
        for componentName, component in app.components
        if typeof( component ) == "ComponentService"
    ] + [
        _httproute( _instance, app, componentName, component as schema.ComponentDaemon )
        for componentName, component in app.components
        if typeof( component ) == "ComponentDaemon"
    ]
    routes = [r for r in _routes if r != {}]        # remove empty items

    # a GatewayAuthentication per upfront authentication service, rendered by the platform's handler
    _gaKind = "kplan.io/v1alpha1/GatewayAuthentication"
    assert not _upfront or _gaKind in _handlersByKind( _instance.platform ), \
        "requireLogin is set, but the platform has no handler for ${_gaKind}: it cannot authenticate users at the gateway"
    assert not _upfront or routes, "requireLogin is set, but the application has no HTTP route to protect"
    _clash = [n for n, _ in _upfront if n in (app.customResources or {})]
    assert not _clash, "custom resource '${', '.join( _clash )}' has the name of an authentication service; rename one"
    _routeNames = [r.metadata.name for r in routes]
    _routeHosts = [h for r in routes for h in r.spec.hostnames]
    if _upfront:
        app.customResources = {
            **(app.customResources or {})
            **{
                (n) = schema.GatewayAuthentication {
                    # names from outside: inside this block, `routes` is the attribute
                    routes = _routeNames
                    hosts = _routeHosts
                    issuer = _issuer( _instance, s )
                    applicationId = s.applicationId or _instance.name
                    scopes = [sc for sc in s.scopes or _instance.platform.authentication.scopes if sc != "openid"]
                    if _instance.platform.authentication.endpoints:
                        endpoints = _oidcEndpoints( _instance, s )
                    clientId = s.clientId or s.applicationId or _instance.name
                    clientSecret = s.oidcClient.passwordKey or "clientSecret"
                }
                for n, s in _upfront
            }
        }
    
    serviceaccount = [_serviceaccount( _instance, app )] if app.components else []

    deployments = [
        _deployment( _instance, app, componentName, component )
        for componentName, component in app.components
        if typeof( component ) in ["ComponentService", "ComponentWorker"] and component.stateful == False
    ]
    
    statefulsets = [
        _statefulset( _instance, app, componentName, component )
        for componentName, component in app.components
        if typeof( component ) in ["ComponentService", "ComponentWorker"] and component.stateful == True
    ]
    
    daemonsets = [
        _daemonset( _instance, app, componentName, component )
        for componentName, component in app.components
        if typeof( component ) == "ComponentDaemon"
    ]
    
    jobs = [
        _job( _instance, app, componentName, component )
        for componentName, component in app.components
        if typeof( component ) == "ComponentTask" and not component.schedule
    ]
    
    cronjobs = [
        _cronjob( _instance, app, componentName, component )
        for componentName, component in app.components
        if typeof( component ) == "ComponentTask" and component.schedule
    ]
    
    _additionalResources = app.advancedList if app.advancedList else []

    _resources = serviceaccount + roles + roleBindings + configmaps + secrets + certificates + pvcs + _customResources( _instance, app ) + _additionalResources + services + routes + daemonsets + statefulsets + deployments + cronjobs + jobs
    _duplicates = _duplicateResources( [r for r in _resources if r] )
    assert not _duplicates, \
        "resource '${', '.join( _duplicates )}' is generated more than once; give the custom resource another key or `name`"
    _resources
}
