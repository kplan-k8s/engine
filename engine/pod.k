import schema
import k8s.api.core.v1 as io
import regex

_envVar = lambda _instance: InstanceData, app: schema.Application, unit: schema.UnitTypes, var_name: str, value: schema.ValueReference -> any {
    _v: io.EnvVar = None
    if var_name != "TZ":
        if value.value or (not value.ref and not value.resolve):
            _v = io.EnvVar {
                name = var_name
                value = value.value
            }
        elif value.resolve:
            _v = io.EnvVar {
                name = var_name
                value = _evalResolve( _instance, app, unit, value.resolve )
            }
        else:
            _d = app.data[value.ref]
            if _d and typeof( _d ) == "Configuration":
                _v = io.EnvVar {
                    name = var_name
                    valueFrom = {
                        configMapKeyRef = {
                            name = _configMapNames( _instance, app )[value.ref]
                            key = _d.key if _d.key else value.ref
                        }
                    }
                }
            elif _d and typeof( _d ) in ["Secret", "SecretValue", "SecretReference"]:
                _v = io.EnvVar {
                    name = var_name
                    valueFrom = {
                        secretKeyRef = {
                            name = _secretName( _instance, _d )
                            key = _d.key if _d.key else value.ref
                        }
                    }
                }
    _v
}

# Codes supported by ValueResolver.code.
RESOLVE_CODES = ["url", "fqdn", "incluster", "component-url", "domain", "port", "net-range", "tz", "name", "namespace", "clusterDomain", "defaultSenderDomain"]

_evalResolve = lambda _instance: InstanceData, app: schema.Application, unit: schema.UnitTypes, resolve: schema.ValueResolver -> str {
    assert resolve.code in RESOLVE_CODES, "unknown resolve code '${resolve.code}'; supported codes: ${', '.join( RESOLVE_CODES )}"
    assert resolve.code != "port" or typeof( unit ) == "ServiceUnit", "resolve code 'port' can only be used in a ServiceUnit"
    assert resolve.code != "net-range" or resolve.param in ["hosts", "services"], "resolve code 'net-range' requires param 'hosts' or 'services'"
    _v1 = _urlClientView( _instance, resolve.param ) if resolve.code == "url" else \
          _dnsName( _instance, resolve.param ) if resolve.code == "fqdn" else \
          _inclusterName( _instance, resolve.param ) if resolve.code == "incluster" else \
          _componentUrl( _instance, app, resolve.param ) if resolve.code == "component-url" else \
          _domainName( _instance, resolve.param ) if resolve.code == "domain" else \
          _portByName( unit, resolve.param ) if resolve.code == "port" and typeof( unit ) == "ServiceUnit" else \
          _networkRange( _instance, resolve.param ) if resolve.code == "net-range" else \
          _instance.platform.timezone if resolve.code == "tz" else \
          _instance.name if resolve.code == "name" else \
          _instance.namespace if resolve.code == "namespace" else \
          _instance.platform.networking.clusterDomain if resolve.code == "clusterDomain" else \
          _instance.platform.email.defaultSenderDomain if resolve.code == "defaultSenderDomain" else \
          ""
    _v2 = _evalResolve( _instance, app, unit, resolve.value ) if resolve.value else Undefined
    _v = _v1 if not resolve.format else resolve.format.format( _v1 ) if _v2 == Undefined else resolve.format.format( _v1, _v2 )
    _v
}

_pod = lambda _instance: InstanceData, app: schema.Application, componentName: str, component: schema.ComponentTypes -> any {
    _additionalUnit = {
        (ntName) = _svcNetTool_Unit( _instance, nt as schema.NetTool )
        for ntName, nt in app.services if app.services and typeof( nt ) == "NetTool" and nt.component and componentName in nt.component
    }
    _s: any = {
        serviceAccountName = _instance.name
        automountServiceAccountToken = _serviceAccountToken( app )
        if _instance.platform.security.enable:
            securityContext = _podSecurityContext( _instance, app, componentName, component )
        dnsPolicy = "ClusterFirst"
        # no <SERVICE>_PORT variables of other Services, which clash with applications' own
        enableServiceLinks = False
        if any _, u in component.units { u.image.secret }:
            imagePullSecrets = [
                { name = secretName }
                for secretName, _ in {(u.image.secret): True for _, u in component.units if u.image.secret}
            ]
        if typeof( component ) == "ComponentTask":
            # runOnDeploy: a new pod per attempt, so that failed ones stay with their logs
            restartPolicy: "Never" if component.runOnDeploy else "OnFailure"
        if any _, unit in component.units { typeof( unit ) == "InitUnit" }:
            initContainers = [
                _container( _instance, app, componentName, component, unitName, unit )
                for unitName, unit in component.units
                if typeof( unit ) == "InitUnit"
            ]
        containers = [
            _container( _instance, app, componentName, component, unitName, unit )
            for unitName, unit in component.units | _additionalUnit
            if typeof( unit ) in ["ExecutableUnit", "ServiceUnit"]
        ]
    }
    if app.data:
        # Data items whose volumes the units mount: storage keys, volumes of subpath mounts and
        # parents of VolumeSubpath items (a volume may be mounted only through sub paths).
        _volnames = {
            (_n): True
            for _, u in component.units
            for s_name, s_spec in u.storage
            if _mounted( app, s_name, s_spec ) \
            for _n in [
                s_name
                s_spec.subpath?.volume
                app.data[s_name].volume.parent if typeof( app.data[s_name] ) == "Persistence" and typeof( app.data[s_name].volume ) == "VolumeSubpath" else None
            ]
            if _n
        }
        _cmnames = _configMapVolumes( _instance, app, componentName, component )
        _secretnames = _secretVolumes( _instance, app, componentName, component )
        _volumes = [
            {
                name = _volumeName( data_name )
                if typeof( data.volume ) in ["VolumeRequest", "VolumeExisting"]:
                    persistentVolumeClaim = {
                        if typeof( data.volume ) == "VolumeRequest":
                            claimName = _pvcName( _instance, app, name, data.volume as schema.VolumeRequest )
                        else:
                            claimName = data.volume.claim
                    }
                elif typeof( data.volume ) == "VolumeEmpty":
                    emptyDir = { sizeLimit = data.volume.maxSize } if data.volume.maxSize else {}
                elif typeof( data.volume ) == "VolumeRemote":
                    if data.volume.type == "nfs":
                        nfs = {
                            server = data.volume.server
                            path = data.volume.path
                        }
                # elif typeof( data.volume ) == "VolumeAdvanced":
                #     data.volume.advancedDict
                # VolumeSubpath: not specified as volume, effect is on volumeMounts
            }
            for data_name, data in app.data
            if data and typeof( data ) == "Persistence" and typeof( data.volume ) not in ["VolumeSubpath", "VolumeAdvanced"] and data_name in _volnames
        ] + [
            {
                name = _volumeName( data_name )
            } | data.volume.advancedDict
            for data_name, data in app.data
            if data and typeof( data ) == "Persistence" and typeof( data.volume ) == "VolumeAdvanced" and data_name in _volnames
        ] + [
        #     {
        #         name = data_name
        #         if typeof( data ) in ["VolumeRequest", "VolumeExisting"]:
        #             persistentVolumeClaim = {
        #                 if typeof( data ) == "VolumeRequest":
        #                     claimName = _pvcName( _instance, app, name, data as schema.VolumeRequest )
        #                 else:
        #                     claimName = data.claim
        #             }
        #         elif typeof( data ) == "VolumeEmpty":
        #             emptyDir = {}
        #         elif typeof( data ) == "VolumeRemote":
        #             if data.type == "nfs":
        #                 nfs = {
        #                     server = data.server
        #                     path = data.path
        #                 }
        #     }
        #     for data_name, data in app.data
        #     if data and typeof( data ) in ["VolumeRequest", "VolumeExisting", "VolumeRemote", "VolumeEmpty"] \
        #         and data_name in _volnames
        #         #and (data.component == Undefined or (data.component and componentName in data.component))
        # ] + [
            {
                name = _volumeName( data_name )
                if typeof( data ) == "VolumeSecret":
                    secret = {
                        secretName = data.resourceName or _instance.name
                    }
                elif typeof( data ) == "VolumeConfigmap":
                    configMap = {
                        name = data.resourceName or _instance.name
                    }
            }
            for data_name, data in app.data
            if data and typeof( data ) in ["VolumeSecret", "VolumeConfigmap"] \
                and data_name in _volnames
        ] + [
            {
                name = volName
                configMap = {
                    name = v.configMap
                    defaultMode: 420
                    if v.item:
                        items = [{ key = v.key, path = v.key }]
                }
            }
            for volName, v in _cmnames
            # an item's own volume only if a unit mounts it
            if not v.item or v.item in _volnames
        ] + [
            {
                name = volName
                secret = {
                    secretName = secret_name
                    defaultMode: 420
                    items = [{ key = k, path = k } for k in _secretVolumeKeys( app, componentName, component, volName )]
                }
            }
            for volName, secret_name in _secretnames
        ] + [
            {
                name = _volumeName( data_name )
                secret = {
                    secretName = _certificateName( _instance, data_name )
                    # the private key: readable by the owner and the pod's group only
                    defaultMode: 288
                }
            }
            for data_name, data in app.data
            if data and typeof( data ) == "Certificate" and data_name in _volnames
        ] + [
            {
                name = _volumeName( data_name )
            } | data.advancedDict
            for data_name, data in app.data
            if data and typeof( data ) == "VolumeAdvanced" and data_name in _volnames
        ]
        _vn = [v.name for v in _volumes]
        _dups = [n for n, _ in {(n): True for n in _vn if len( [m for m in _vn if m == n] ) > 1}]
        assert not _dups, "component '${componentName}': pod volume '${', '.join( _dups )}' is defined more than once " + \
            "(data items ${', '.join( [dn for dn, d in app.data if d and (_volumeName( dn ) in _dups or (typeof( d ) in ['Configuration', 'Secret', 'SecretValue', 'SecretReference'] and d.volume in _dups))] )}); " + \
            "rename a data item or set or change its `volume`"
        _invalid = [n for n in _vn if len( n ) > 63 or not regex.match( n, r"^[a-z0-9]([-a-z0-9]*[a-z0-9])?$" )]
        assert not _invalid, "component '${componentName}': pod volume '${', '.join( _invalid )}' is not a valid Kubernetes name; " + \
            "name the data item with lowercase letters, digits, '-' and '_' (max. 63 characters) or set its `volume`"
        _s = _s | ({ volumes = _volumes } if _volumes else {})
    _s = _s | component.advancedDict
    if typeof( component ) != "ComponentDaemon" and component.criticality in ["critical", "high"]:
        _s = _s | {
            affinity = {
                podAntiAffinity = {
                    requiredDuringSchedulingIgnoredDuringExecution = [
                        {
                            labelSelector = {
                                matchExpressions = [
                                    {
                                        key = "app"
                                        operator = "In"
                                        values = [_instance.name]
                                    },
                                    if len( app.components ) > 1:
                                        {
                                            key = "app.kubernetes.io/component"
                                            operator = "In"
                                            values = [componentName]
                                        }
                                ]
                            }
                            topologyKey = "kubernetes.io/hostname"
                        }
                    ]
                }
            }
        } #if component.criticality in ["critical", "high"] else {}
    _s
}

# The platform's database server for a service: of the servers of its type, the first that
# provides all extensions the service requires; None if there is none.
_dbServer = lambda _instance: InstanceData, db: schema.Database -> any {
    _offered = _instance.platform.databases[db.type] if db.type in _instance.platform.databases else []
    _servers = _offered if typeof( _offered ) == "list" else [_offered]
    _matching = [server for server in _servers if _provides( server.extensions or [], db.extensions or [] )]
    _matching[0] if _matching else None
}

_provides = lambda offered: [str], required: [str] -> bool {
    all e in required { e in offered }
}

_container = lambda _instance: InstanceData, app: schema.Application, componentName: str, component: schema.ComponentTypes, unitName: str, unit: schema.UnitTypes -> any {
    _svcDB: {str: schema.Database} = {
        (dbName) = db as schema.Database
        for dbName, db in app.services
        if typeof( db ) == "Database" and db.env and component._isManaged == False and (db.component == Undefined or (db.component and componentName in db.component))
    }
    _svcRedis: {str: schema.Redis} = {
        (redisName) = redis as schema.Redis
        for redisName, redis in app.services
        if typeof( redis ) == "Redis" and redis.env and component._isManaged == False and ((redis.component == Undefined and componentName != "redis") or (redis.component and componentName in redis.component))
    }
    _svcMemcached: {str: schema.Memcached} = {
        (memcachedName) = memcached as schema.Memcached
        for memcachedName, memcached in app.services
        if typeof( memcached ) == "Memcached" and memcached.env and component._isManaged == False and ((memcached.component == Undefined and componentName != "memcached") or (memcached.component and componentName in memcached.component))
    }
    _svcLDAP: {str: schema.LDAPSettings} = {
        (ldapName) = ldap as schema.LDAPSettings
        for ldapName, ldap in app.services
        if typeof( ldap ) == "LDAPSettings" and ldap.env and component._isManaged == False and (ldap.component == Undefined or (ldap.component and componentName in ldap.component))
    }
    _svcMail: {str: schema.EMailSettings} = {
        (msName) = ms as schema.EMailSettings
        for msName, ms in app.services
        if typeof( ms ) == "EMailSettings" and ms.env and component._isManaged == False and (ms.component == Undefined or (ms.component and componentName in ms.component))
    }
    _svcAuth: {str: schema.AuthenticationSettings} = {
        (authName) = auth as schema.AuthenticationSettings
        for authName, auth in app.services
        if typeof( auth ) == "AuthenticationSettings" and auth.env and component._isManaged == False and (auth.component == Undefined or (auth.component and componentName in auth.component))
    }
    _missingDB = [
        "${dbName} (${db.type})" for dbName, db in _svcDB
        if db.type not in _instance.platform.databases and any _, t in db.env { t in ["server", "server:port", "port"] }
    ]
    assert not _missingDB, "database type '${', '.join( [db.type for _, db in _svcDB if db.type not in _instance.platform.databases] )}' " + \
        "is not provided by the platform (available: ${', '.join( [k for k, _ in _instance.platform.databases] )}); " + \
        "used by service ${', '.join( _missingDB )}"
    _dbNoExtensions = [
        "${dbName} (${db.type}: ${', '.join( db.extensions )})" for dbName, db in _svcDB
        if db.type in _instance.platform.databases and db.extensions and not _dbServer( _instance, db )
    ]
    assert not _dbNoExtensions, "no database server of the platform provides the extensions required by service ${', '.join( _dbNoExtensions )}"
    _c: any = {
        name = unitName
        image = "${unit.image.repository}:${unit.image.tag}"
        imagePullPolicy: "IfNotPresent"
        command = unit.command
        args = unit.args
        if _instance.platform.security.enable and _containerSecurityContext( app, componentName, component, unitName, unit ):
            securityContext = _containerSecurityContext( app, componentName, component, unitName, unit )
        env = [
            # TZ is set from the platform settings below; _envVar returns None for it
            _envVar( _instance, app, unit, e_name, e_value ) for e_name, e_value in unit.env if e_name != "TZ"
        ] + [
            io.EnvVar {
                name = v_name
                if v_type == "username":
                    valueFrom = {
                        secretKeyRef = {
                            name = db.credentials?.name or _instance.name
                            key = db.credentials?.usernameKey or "dbUser"
                        }
                    }
                elif v_type == "password":
                    valueFrom = {
                        secretKeyRef = {
                            name = db.credentials?.name or _instance.name
                            key = db.credentials?.passwordKey or "dbPassword"
                        }
                    }
                elif v_type == "url":
                    valueFrom = {
                        secretKeyRef = {
                            name = db.credentials?.name or _instance.name
                            key = db.urlKey or "dbURL"
                        }
                    }
                elif v_type == "server":
                    value = _dbServer( _instance, db ).server
                elif v_type == "server:port":
                    value = "${_dbServer( _instance, db ).server}:${_dbServer( _instance, db ).port}"
                elif v_type == "port":
                    value = str( _dbServer( _instance, db ).port )
                elif v_type == "database":
                    value = db.database or _instance.name.replace( '-', '_' )
                elif v_type == "type":
                    value = db.type
            }
            for dbName, db in _svcDB
            for v_name, v_type in db.env
        ] + [
            # Redis runs without authentication: the codes "username" and "password" are left out
            io.EnvVar {
                name = v_name
                if v_type == "server":
                    value = _serviceName( _instance, redisName, "redis", app, "" )
                elif v_type == "port":
                    value = "6379"
                elif v_type == "url":
                    value = "redis://${_serviceName( _instance, redisName, 'redis', app, '' )}:6379"
            }
            for redisName, redis in _svcRedis
            for v_name, v_type in redis.env
            if v_type not in ["username", "password"]
        ] + [
            io.EnvVar {
                name = v_name
                if v_type == "server":
                    value = _serviceName( _instance, memcachedName, "memcached", app, "" )
                elif v_type == "port":
                    value = "11211"
                elif v_type == "memory":
                    value = str( memcached.memory )
                elif v_type == "connections":
                    value = str( memcached.connections )
            }
            for memcachedName, memcached in _svcMemcached
            for v_name, v_type in memcached.env
        ] + [
            io.EnvVar {
                name = v_name
                if v_type == "host":
                    value = _instance.platform.ldapServer.server
                elif v_type == "port":
                    value = str( _instance.platform.ldapServer.port )
                elif v_type == "url":
                    value = "ldap{}://{}:{}/".format( "s" if _instance.platform.ldapServer.tls.enable else "", \
                                                      _instance.platform.ldapServer.server, \
                                                      _instance.platform.ldapServer.port )
                elif v_type == "tls":
                    value = str( _instance.platform.ldapServer.tls.enable )
                elif v_type == "username":
                    valueFrom = {
                        secretKeyRef = {
                            name = ldap.credentials?.name or _instance.platform.ldapServer.credentials?.name or _instance.name
                            key = ldap.credentials?.usernameKey or _instance.platform.ldapServer.credentials?.usernameKey or "ldapUser"
                        }
                    }
                elif v_type == "password":
                    valueFrom = {
                        secretKeyRef = {
                            name = ldap.credentials?.name or _instance.platform.ldapServer.credentials?.name or _instance.name
                            key = ldap.credentials?.passwordKey or _instance.platform.ldapServer.credentials?.passwordKey or "ldapPassword"
                        }
                    }
            }
            for ldapName, ldap in _svcLDAP
            for v_name, v_type in ldap.env
        ] + [
            io.EnvVar {
                name = v_name
                if v_type == "server" or v_type == "host":
                    value = _instance.platform.email.server.server
                elif v_type == "port":
                    value = str( _instance.platform.email.server.port )
                elif v_type == "sender":
                    value = emailconfig.sender
                elif v_type == "sender_email":
                    value = regex.replace( regex.replace( emailconfig.sender, ".*<", "" ), ">.*", "" )
                elif v_type == "sender_name":
                    value = regex.replace( emailconfig.sender, " *<.*", "" )
                elif v_type == "sender_domain":
                    value = regex.replace( regex.replace( emailconfig.sender, ".*<", "" ), ">.*", "" ).split( "@" )[1]
                elif v_type == "sender_username":
                    value = regex.replace( regex.replace( emailconfig.sender, ".*<", "" ), ">.*", "" ).split( "@" )[0]
                elif v_type == "username" and _instance.platform.email.server.credentials:
                    valueFrom = {
                        secretKeyRef = {
                            name = _instance.platform.email.server.credentials?.name or _instance.name
                            key = _instance.platform.email.server.credentials?.usernameKey or "smtpUser"
                        }
                    }
                elif v_type == "password" and _instance.platform.email.server.credentials:
                    valueFrom = {
                        secretKeyRef = {
                            name = _instance.platform.email.server.credentials?.name or _instance.name
                            key = _instance.platform.email.server.credentials?.passwordKey or "smtpPassword"
                        }
                    }
            }
            for msName, emailconfig in _svcMail
            for v_name, v_type in emailconfig.env
            if _instance.platform.email.server.credentials or v_type not in ["username", "password"]
        ] + [
            io.EnvVar {
                name = v_name
                if v_type == "issuer":
                    value = _issuer( _instance, auth )
                elif v_type in ["scopes", "scopes_space"]:
                    value = ( " " if v_type == "scopes_space" else "," ).join( auth.scopes if auth.scopes else _instance.platform.authentication.scopes )
                elif v_type == "clientId":
                    valueFrom = {
                        secretKeyRef = {
                            name = auth.oidcClient.name or _instance.name
                            key = auth.oidcClient.usernameKey or "clientId"
                        }
                    }
                elif v_type == "clientSecret":
                    valueFrom = {
                        secretKeyRef = {
                            name = auth.oidcClient.name or _instance.name
                            key = auth.oidcClient.passwordKey or "clientSecret"
                        }
                    }
            }
            for authName, auth in _svcAuth
            for v_name, v_type in auth.env
        ] + [
            io.EnvVar {
                name = data.env
                valueFrom = {
                    configMapKeyRef = {
                        name = _configMapNames( _instance, app )[data_name]
                        key = data.key or data_name
                    }
                }
            }
            for data_name, data in app.data
            if data and typeof( data ) in ["Configuration"] and data.env and component._isManaged == False and (data.component == Undefined or (data.component and componentName in data.component))
        ] + [
            io.EnvVar {
                name = data.env
                valueFrom = {
                    secretKeyRef = {
                        name = data.name or _instance.name
                        key = data.key or data_name
                    }
                }
            }
            for data_name, data in app.data
            if data and typeof( data ) in ["Secret", "SecretValue", "SecretReference"] and data.env and component._isManaged == False and (data.component == Undefined or (data.component and componentName in data.component))

        ] + [
            io.EnvVar {
                name = "TZ"
                value = _instance.platform.timezone
            }
        ]
        if typeof( unit ) == "ServiceUnit":
            ports = [
                {
                    name = n
                    containerPort = p.port
                    protocol = "TCP" if p.protocol != "udp" else "UDP"
                } for n, p in unit.ports
            ] if unit.ports else []
        if typeof( unit ) != "InitUnit":
            if unit.health?.liveness:
                livenessProbe = _probe( _instance, "live", app, unit.health.liveness, unit )
            if unit.health?.readiness:
                readinessProbe = _probe( _instance, "ready", app, unit.health.readiness, unit )
            if unit.health?.startup:
                startupProbe = _probe( _instance, "startup", app, unit.health.startup, unit )
            if _sizing( unit ):
                resources = _resources( _instance, _sizing( unit ) )
        if unit.storage:
            volumeMounts = [
                {
                    mountPath = storage.mountPath
                    if typeof( app.data[storage_name] ) == "Persistence":
                        if storage.subpath or typeof( app.data[storage_name].volume ) == "VolumeSubpath":
                            name = _volumeName( app.data[storage_name].volume.parent ) if typeof( app.data[storage_name].volume ) == "VolumeSubpath" else \
                                   _dataVolumeName( _instance, app, componentName, component, storage.subpath.volume ) if storage.subpath else \
                                   _volumeName( storage_name )
                            subPath = storage.subpath.path if storage.subpath else \
                                      app.data[storage_name].volume.path if app.data[storage_name].volume.path else \
                                      storage_name
                        elif typeof( app.data[storage_name].volume ) not in ["VolumeEmpty", "VolumeAdvanced"] and app.data[storage_name].volume.subpath:
                            name = _volumeName( storage_name )
                            subPath = app.data[storage_name].volume.subpath
                        else:
                            name = _volumeName( storage_name )
                    elif storage.subpath is not Undefined:
                        name = _dataVolumeName( _instance, app, componentName, component, storage.subpath.volume )
                        subPath = storage.subpath.path if storage.subpath.path else storage_name
                    else:
                        name = _dataVolumeName( _instance, app, componentName, component, storage_name )
                    if typeof( app.data[storage_name] ) in ["VolumeConfigmap", "VolumeSecret", "Certificate"] or storage.readOnly:
                        readOnly = True
                } for storage_name, storage in unit.storage
                # storage_name must match a name in data; unbound optional storage is not mounted
                if _mounted( app, storage_name, storage )
            ]
    } | unit.advancedDict
    _c
}

# Pod volumes of a component's ConfigMap items, by volume name: `configMap` (its ConfigMap name)
# and, for an item without `volume`, `item` (its data name) and `key`. Items with `volume` share
# that volume, which mounts their whole ConfigMap; an item without one gets a volume of its own,
# named after the item, that holds only the item's key.
_configMapVolumes = lambda _instance: InstanceData, app: schema.Application, componentName: str, component: schema.ComponentTypes -> {str:} {
    _cm = _configMapNames( _instance, app )
    _items = {
        (dataName) = d
        for dataName, d in app.data
        if d and typeof( d ) == "Configuration" \
            and not d.env \
            and component._isManaged == False \
            and (d.component == Undefined or (d.component and componentName in d.component))
    } if app.data else {}
    _volumes = {
        **{(d.volume) = { configMap = _cm[n] } for n, d in _items if d.volume}
        **{(_volumeName( n )) = { configMap = _cm[n], item = n, key = d.key or n } for n, d in _items if not d.volume}
    }
    _shared = [d.volume for _, d in _items if d.volume]
    _clashes = [n for n, d in _items if not d.volume and _volumeName( n ) in _shared]
    assert not _clashes, \
        "component '${componentName}': pod volume '${', '.join( [_volumeName( n ) for n in _clashes] )}' is defined more than once " + \
        "(data items ${', '.join( _clashes )} and the items with this `volume`); rename a data item or set or change its `volume`"
    assert all n, d in _items { not d.volume or _volumes[d.volume].configMap == _cm[n] }, \
        "component '${componentName}': configuration items of volume '${', '.join( [d.volume for n, d in _items if d.volume and _volumes[d.volume].configMap != _cm[n]] )}' must all be in the same ConfigMap (same `name`)"
    _volumes
}

# Secrets mounted into the pods of a component: Secret name -> volume name.
# `Secret` items are only mounted if they set `volume`; `SecretValue` items are always mounted.
# Secret items a component mounts, by data name: Secret items with a volume, SecretValue items.
_mountedSecrets = lambda app: schema.Application, componentName: str, component: schema.ComponentTypes -> {str:} {
    {
        (dataName) = d
        for dataName, d in app.data
        if d and ((typeof( d ) in ["Secret", "SecretReference"] and d.volume) or typeof( d ) == "SecretValue") \
            and not d.env \
            and component._isManaged == False \
            and (d.component == Undefined or (d.component and componentName in d.component))
    } if app.data else {}
}

# Pod volumes of a component's secret items: Secret name by volume name (the item's `volume`, or
# the volume name of its data name). A volume holds only its own items, so one Secret may back several volumes.
_secretVolumes = lambda _instance: InstanceData, app: schema.Application, componentName: str, component: schema.ComponentTypes -> {str:str} {
    _items = _mountedSecrets( app, componentName, component )
    _volumes = {
        (d.volume or _volumeName( dataName )) = _secretName( _instance, d )
        for dataName, d in _items
    }
    assert all dataName, d in _items { _volumes[d.volume or _volumeName( dataName )] == _secretName( _instance, d ) }, \
        "component '${componentName}': secret volume items must all come from the same Secret (same `name`)"
    _volumes
}

# Keys of the items of secret volume `volName` of a component, mounted as files of that name.
_secretVolumeKeys = lambda app: schema.Application, componentName: str, component: schema.ComponentTypes, volName: str -> [str] {
    [
        d.key or dataName
        for dataName, d in _mountedSecrets( app, componentName, component )
        if (d.volume or _volumeName( dataName )) == volName
    ]
}

# Name of the pod volume that provides data item `dataName` (for volumeMounts).
_dataVolumeName = lambda _instance: InstanceData, app: schema.Application, componentName: str, component: schema.ComponentTypes, dataName: str -> str {
    _d = app.data[dataName]
    _n = _d.volume if typeof( _d ) in ["Configuration", "Secret", "SecretValue", "SecretReference"] else None
    _n or _volumeName( dataName )
}


# Sizing of a unit; `resources` is the deprecated alias of `sizing`.
_sizing = lambda unit: schema.UnitTypes -> any {
    unit.sizing if unit.sizing not in [None, Undefined] else unit.resources if unit.resources not in [None, Undefined] else None
}

# Requests and limits of a Sizing; classes default to memory "small" and speed "economic".
_resources = lambda _instance: InstanceData, sizing: schema.Sizing -> any {
    _memory = sizing.memory or sizing.size or "small"
    _speed = sizing.speed or "economic"
    {
        requests = {
            cpu = _instance.platform.sizingCPU[_speed].request if _speed != "advanced" else sizing.advancedDict.requests.cpu
            memory = _instance.platform.sizingRAM[_memory].request if _memory != "advanced" else sizing.advancedDict.requests.memory
        }
        limits = {
            cpu = _instance.platform.sizingCPU[_speed].limit if _speed != "advanced" else sizing.advancedDict.limits.cpu
            memory = _instance.platform.sizingRAM[_memory].limit if _memory != "advanced" else sizing.advancedDict.limits.memory
        }
    }
}
