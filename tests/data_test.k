# Data: ConfigMaps, Secrets, ExternalSecrets, persistence and volume mounts.
import runtime
import engine
import schema

_REQUIREMENTS = ["files", "db", "logs"]

# Persistence items named like a storage requirement are bound by the instance
# (InstanceConfig.persistence), all others are package data.
_app = lambda data: {str:}, storage: {str:}, env: {str:} -> schema.Application {
    _a = schema.Application {
        metadata = {
            name = "demo", owner = "team-a", category = "test"
            persistence = {
                files = { pattern = "objects", size = "5Gi", optional = True }
                db = { pattern = "database", size = "1Gi", optional = True }
                logs = { size = "100Mi", optional = True }
            }
            config = schema.InstanceConfig {
                persistence = {(n) = d.volume for n, d in data if n in _REQUIREMENTS}
            }
        }
        components = { web = schema.ComponentService { units = { web = schema.ServiceUnit {
            image = image, ports = { http = { port = 8080 } }, storage = storage, env = env
        } } } }
        data = {(n) = d for n, d in data if n not in _REQUIREMENTS}
    }
    _a
}

test_configuration_as_env_and_file = lambda {
    _rs = render(_app({
        level = schema.Configuration { value = "debug", env = "LOG_LEVEL" }
        conf = schema.Configuration { value = "x = 1", key = "app.conf" }
    }, { conf = { mountPath = "/etc/app" } }, {}))
    _cm = find(_rs, "ConfigMap", "demo")
    assert _cm.data == { level = "debug", "app.conf" = "x = 1" }, "${_cm.data}"
    _d = find(_rs, "Deployment", "demo")
    _ref = envOf(_d, "web").LOG_LEVEL.valueFrom.configMapKeyRef
    assert _ref.name == "demo" and _ref.key == "level", "${_ref}"
    assert containers(_d)[0].volumeMounts == [{ mountPath = "/etc/app", name = "conf" }], "${containers(_d)[0].volumeMounts}"
    assertConsistent(_rs)
}

test_configuration_explicit_name_is_honoured = lambda {
    _rs = render(_app({ conf = schema.Configuration { value = "x", name = "shared-config" } }, { conf = { mountPath = "/etc/app" } }, { CONF = { ref = "conf" } }))
    find(_rs, "ConfigMap", "shared-config")
    assert envOf(find(_rs, "Deployment", "demo"), "web").CONF.valueFrom.configMapKeyRef.name == "shared-config"
    assertConsistent(_rs)
}

test_secret_value_creates_secret = lambda {
    _rs = render(_app({ token = schema.SecretValue { value = "c2VjcmV0", env = "TOKEN" } }, {}, {}))
    assert find(_rs, "Secret", "demo").stringData == { token = "c2VjcmV0" }
    _ref = envOf(find(_rs, "Deployment", "demo"), "web").TOKEN.valueFrom.secretKeyRef
    assert _ref.name == "demo" and _ref.key == "token", "${_ref}"
    assertConsistent(_rs)
}

test_external_secret_default_provider = lambda {
    _rs = render(_app({
        apiKey = schema.Secret { env = "API_KEY" }
        tls = schema.Secret { volume = "tls", key = "tls.crt" }
    }, { tls = { mountPath = "/tls" } }, {}))
    _es = find(_rs, "ExternalSecret", "demo")
    assert _es.spec.secretStoreRef == { name = "vault", kind = "SecretStore" }
    assert _es.spec.refreshInterval == "15m"
    assert _es.spec.target == { name = "demo" }
    assert _es.spec.data == [
        { secretKey = "apiKey", remoteRef = { key = "/demo/apiKey" } }
        { secretKey = "tls.crt", remoteRef = { key = "/demo/tls" } }
    ], "${_es.spec.data}"
    _d = find(_rs, "Deployment", "demo")
    assert [v for v in podSpec(_d).volumes if v.name == "tls"] == [{ name = "tls", secret = { secretName = "demo", defaultMode = 420, items = [{ key = "tls.crt", path = "tls.crt" }] } }]
    assertConsistent(_rs)
}

# Two volumes of one Secret each hold only their own items.
test_secret_volumes_of_one_secret = lambda {
    _rs = render(_app({
        apiKey = schema.Secret { env = "API_KEY" }
        alice = schema.Secret { volume = "accounts" }
        bob = schema.Secret { volume = "accounts" }
        bridge = schema.Secret { volume = "bridge" }
    }, { accounts = { mountPath = "/accounts" }, bridge = { mountPath = "/bridge" } }, {}))
    _volumes = { v.name = v.secret for v in podSpec(find(_rs, "Deployment", "demo")).volumes if v.secret }
    assert _volumes == {
        accounts = { secretName = "demo", defaultMode = 420, items = [{ key = "alice", path = "alice" }, { key = "bob", path = "bob" }] }
        bridge = { secretName = "demo", defaultMode = 420, items = [{ key = "bridge", path = "bridge" }] }
    }, "${_volumes}"
    assertConsistent(_rs)
}

test_external_secret_custom_path = lambda {
    _rs = render(_app({ apiKey = schema.Secret { env = "API_KEY", path = "/shared/team-a" } }, {}, {}))
    assert find(_rs, "ExternalSecret", "demo").spec.data[0].remoteRef.key == "/shared/team-a/apiKey"
}

# Regression: mixing secrets with and without an explicit target name produced two ExternalSecrets
# with the same resource name.
test_external_secrets_with_different_targets_have_unique_names = lambda {
    _rs = render(_app({
        a = schema.Secret { env = "A" }
        b = schema.Secret { env = "B", name = "other" }
    }, {}, {}))
    assertConsistent(_rs)
    assert sorted([r.spec.target.name for r in ofKind(_rs, "ExternalSecret")]) == ["demo", "other"]
    assert [len(r.spec.data) for r in ofKind(_rs, "ExternalSecret")] == [1, 1], "each target only receives its own keys"
}

# Regression: a secret using the default provider and one naming that same provider explicitly
# produced duplicate ExternalSecrets.
test_external_secrets_default_and_explicit_same_provider = lambda {
    _rs = render(_app({
        a = schema.Secret { env = "A" }
        b = schema.Secret { env = "B", provider = "vault" }
    }, {}, {}))
    assertConsistent(_rs)
    assert len(ofKind(_rs, "ExternalSecret")) == 1
    assert [d.secretKey for d in find(_rs, "ExternalSecret", "demo").spec.data] == ["a", "b"]
}

test_secret_reference_is_only_referenced = lambda {
    _rs = render(_app({ existing = schema.SecretReference { name = "precreated", env = "PW", key = "password" } }, {}, {}))
    assert not ofKind(_rs, "Secret") and not ofKind(_rs, "ExternalSecret")
    _ref = envOf(find(_rs, "Deployment", "demo"), "web").PW.valueFrom.secretKeyRef
    assert _ref.name == "precreated" and _ref.key == "password", "${_ref}"
}

test_volume_request_creates_pvc_with_platform_class = lambda {
    _rs = render(_app({
        files = schema.Persistence { volume = schema.VolumeRequest {} }
        db = schema.Persistence { volume = schema.VolumeRequest { size = "2Gi", accessMode = "ReadWriteOncePod" } }
        logs = schema.Persistence { volume = schema.VolumeRequest { class = "custom" } }
    }, { files = { mountPath = "/files" }, db = { mountPath = "/db" }, logs = { mountPath = "/logs" } }, {}))
    _f = find(_rs, "PersistentVolumeClaim", "demo-files")
    assert _f.spec == { accessModes = ["ReadWriteOnce"], storageClassName = "fast-rwo", resources = { requests = { storage = "5Gi" } } }, "${_f.spec}"
    _db = find(_rs, "PersistentVolumeClaim", "demo-db")
    assert _db.spec.accessModes == ["ReadWriteOncePod"] and _db.spec.resources.requests.storage == "2Gi"
    assert find(_rs, "PersistentVolumeClaim", "demo-logs").spec.storageClassName == "custom"
    assertConsistent(_rs)
}

test_single_volume_request_pvc_named_after_instance = lambda {
    _rs = render(_app({ files = schema.Persistence { volume = schema.VolumeRequest {} } }, { files = { mountPath = "/files" } }, {}))
    find(_rs, "PersistentVolumeClaim", "demo")
    assertConsistent(_rs)
}

test_pattern_without_platform_class_uses_default_storage_class = lambda {
    _rs = render(_app({
        files = schema.Persistence { volume = schema.VolumeRequest {} }
        logs = schema.Persistence { volume = schema.VolumeRequest {} }
    }, {}, {}))
    assert find(_rs, "PersistentVolumeClaim", "demo-logs").spec.storageClassName == "standard"
}

test_other_volume_types = lambda {
    _rs = render(_app({
        files = schema.Persistence { volume = schema.VolumeExisting { claim = "shared-files", subpath = "demo" } }
        db = schema.Persistence { volume = schema.VolumeRemote { type = "nfs", server = "nfs.example.com", path = "/export/db" } }
        logs = schema.Persistence { volume = schema.VolumeEmpty {} }
    }, { files = { mountPath = "/files" }, db = { mountPath = "/db" }, logs = { mountPath = "/logs", readOnly = True } }, {}))
    _d = find(_rs, "Deployment", "demo")
    assert podSpec(_d).volumes == [
        { name = "files", persistentVolumeClaim = { claimName = "shared-files" } }
        { name = "db", nfs = { server = "nfs.example.com", path = "/export/db" } }
        { name = "logs", emptyDir = {} }
    ], "${podSpec(_d).volumes}"
    assert containers(_d)[0].volumeMounts == [
        { mountPath = "/files", name = "files", subPath = "demo" }
        { mountPath = "/db", name = "db" }
        { mountPath = "/logs", name = "logs", readOnly = True }
    ], "${containers(_d)[0].volumeMounts}"
    assert not ofKind(_rs, "PersistentVolumeClaim")
}

test_volume_subpath_mounts_parent = lambda {
    _rs = render(_app({
        files = schema.Persistence { volume = schema.VolumeRequest {} }
        db = schema.Persistence { volume = schema.VolumeSubpath { parent = "files", path = "database" } }
    }, { files = { mountPath = "/files" }, db = { mountPath = "/db" } }, {}))
    _d = find(_rs, "Deployment", "demo")
    assert containers(_d)[0].volumeMounts[1] == { mountPath = "/db", name = "files", subPath = "database" }, "${containers(_d)[0].volumeMounts}"
    assertConsistent(_rs)
}

test_volumes_only_for_mounted_persistence = lambda {
    _rs = render(_app({ files = schema.Persistence { volume = schema.VolumeRequest {} } }, {}, {}))
    assert not podSpec(find(_rs, "Deployment", "demo")).volumes, "unmounted persistence must not add pod volumes"
    find(_rs, "PersistentVolumeClaim", "demo")
}

test_component_filter_on_data = lambda {
    _a = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = {
            api = schema.ComponentService { units = { api = webUnit() } }
            ui = schema.ComponentService { units = { ui = webUnit() } }
        }
        data = { level = schema.Configuration { value = "debug", env = "LOG_LEVEL", component = ["api"] } }
    }
    _rs = render(_a)
    assert "LOG_LEVEL" in envOf(find(_rs, "Deployment", "demo-api"), "api")
    assert "LOG_LEVEL" not in envOf(find(_rs, "Deployment", "demo-ui"), "ui")
}

test_secrets_from_two_providers_get_provider_suffix = lambda {
    _rs = renderWith(_app({
        a = schema.Secret { env = "A" }
        b = schema.Secret { env = "B", provider = "aws", name = "aws-creds" }
    }, {}, {}), { secretProviders = { vault = { refreshInterval = "15m" }, aws = { refreshInterval = "1h" } } })
    assertConsistent(_rs)
    assert names(_rs, "ExternalSecret") == ["demo-vault", "aws-creds-aws"], "${names(_rs, 'ExternalSecret')}"
    assert find(_rs, "ExternalSecret", "aws-creds-aws").spec.secretStoreRef.name == "aws"
}

test_volume_request_size_overrides_package_default = lambda {
    _rs = render(_app({ files = schema.Persistence { volume = schema.VolumeRequest { size = "20Gi" } } }, {}, {}))
    assert find(_rs, "PersistentVolumeClaim", "demo").spec.resources.requests.storage == "20Gi"
}

test_storage_binding_is_validated = lambda {
    _app0 = _app({}, {}, {})
    _app0.metadata.persistence.files.optional = False
    _missing = runtime.catch(lambda { render(_app0) })
    assert "storage requirement 'files' of the package is not bound" in _missing, _missing
    _unknown = runtime.catch(lambda {
        _a = _app({}, {}, {})
        _a.metadata.config = schema.InstanceConfig { persistence = { cache = schema.VolumeEmpty {} } }
        render(_a)
    })
    assert "InstanceConfig.persistence binds 'cache', which the package does not declare in metadata.persistence (declared: files, db, logs)" in _unknown, _unknown
    _inData = runtime.catch(lambda {
        _a = _app({}, {}, {})
        _a.data = { files = schema.Persistence { volume = schema.VolumeEmpty {} } }
        render(_a)
    })
    assert "data item 'files' has the name of a storage requirement" in _inData, _inData
}

# Storage requirements are declared in metadata.persistence; storage keys are checked by the
# engine.
test_storage_requirements_in_metadata = lambda {
    _requirements = { files = schema.PersistenceSpecs { pattern = "objects", size = "1Gi" } }
    _unit = lambda storage: {str:} -> schema.Application {
        _a = schema.Application {
            metadata = { name = "demo", owner = "team-a", category = "test", persistence = _requirements }
            components = { web = schema.ComponentService { units = { web = schema.ServiceUnit {
                image = { repository = "nginx", tag = "1.27" }, ports = { http = { port = 8080 } }, storage = storage
            } } } }
        }
        _a
    }
    _config = schema.InstanceConfig { persistence = { files = schema.VolumeRequest {} } }
    _rs = render(engine.instantiate(_unit({ files = { mountPath = "/files" } }), _config))
    assert find(_rs, "PersistentVolumeClaim", "demo").spec.resources.requests.storage == "1Gi"
    _msg = runtime.catch(lambda {
        render(engine.instantiate(_unit({ fils = { mountPath = "/files" } }), _config))
    })
    assert "storage 'fils' of unit 'web' (component 'web') does not reference an item in `data`" in _msg, _msg
}

test_volume_size_at_least_min_size = lambda {
    _a = _app({ files = schema.Persistence { volume = schema.VolumeRequest { size = "500Mi" } } }, {}, {})
    _a.metadata.persistence.files.minSize = "1Gi"
    _msg = runtime.catch(lambda { render(_a) })
    assert "volume 'files' (500Mi < 1Gi) is smaller than the minSize the package requires" in _msg, _msg
    _a.metadata.config.persistence.files.size = "1Gi"
    assert find(render(_a), "PersistentVolumeClaim", "demo").spec.resources.requests.storage == "1Gi"
}

test_unbound_optional_storage_is_not_mounted = lambda {
    _rs = render(_app({ db = schema.Persistence { volume = schema.VolumeRequest {} } }, { files = { mountPath = "/files" }, db = { mountPath = "/db" } }, {}))
    _d = find(_rs, "Deployment", "demo")
    assert containers(_d)[0].volumeMounts == [{ mountPath = "/db", name = "db" }], "${containers(_d)[0].volumeMounts}"
    assert [v.name for v in podSpec(_d).volumes] == ["db"]
    assertConsistent(_rs)
}

# Regression: `component = []` meant "all components" for env variables but "none" for volumes.
test_empty_component_list_selects_no_component = lambda {
    _a = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { web = schema.ComponentService { units = { web = webUnit() } } }
        data = { level = schema.Configuration { value = "debug", env = "LOG_LEVEL", component = [] } }
    }
    assert "LOG_LEVEL" not in envOf(find(render(_a), "Deployment", "demo"), "web")
}

# --- volume sets (PersistenceSpecs.multiple) -----------------------------------------------------

_mediaRequirements = {
    config = schema.PersistenceSpecs { size = "1Gi" }
    music = schema.PersistenceSpecs { pattern = "import", multiple = True, optional = True }
}

_mediaApp = lambda storage: {str:} -> schema.Application {
    _a = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test", persistence = _mediaRequirements }
        components = { web = schema.ComponentService { units = { web = schema.ServiceUnit {
            image = { repository = "nginx", tag = "1.27" }, ports = { http = { port = 8080 } }, storage = storage
        } } } }
    }
    _a
}

_renderMedia = lambda storage: {str:}, persistence: {str:} -> [any] {
    render(engine.instantiate(_mediaApp(storage), schema.InstanceConfig { persistence = persistence }))
}

_library = {
    jazz = schema.VolumeRemote { type = "nfs", server = "nas", path = "/export/jazz" }
    classic = schema.VolumeExisting { claim = "media-classic" }
}

test_volume_set_mounts_each_volume_below_mount_path = lambda {
    _rs = _renderMedia({ config = { mountPath = "/config" }, music = { mountPath = "/media/music/", readOnly = True } }, {
        config = schema.VolumeRequest {}
        music = schema.VolumeSet { volumes = _library }
    })
    # media-classic is an existing claim, not generated
    assert [p for p in problems(_rs) if "PVC media-classic" not in p] == []
    _pod = podSpec(find(_rs, "Deployment", "demo"))
    assert [m for m in _pod.containers[0].volumeMounts if m.name.startswith("music")] == [
        { mountPath = "/media/music/jazz", name = "music-jazz", readOnly = True }
        { mountPath = "/media/music/classic", name = "music-classic", readOnly = True }
    ]
    assert { name = "music-jazz", nfs = { server = "nas", path = "/export/jazz" } } in _pod.volumes
    assert { name = "music-classic", persistentVolumeClaim = { claimName = "media-classic" } } in _pod.volumes
    # the volumes of the set do not rename the instance's own claim
    assert names(_rs, "PersistentVolumeClaim") == ["demo"]
}

test_unbound_or_empty_optional_volume_set_is_not_mounted = lambda {
    _storage = { config = { mountPath = "/config" }, music = { mountPath = "/media/music" } }
    _unbound = podSpec(find(_renderMedia(_storage, { config = schema.VolumeRequest {} }), "Deployment", "demo"))
    _empty = podSpec(find(_renderMedia(_storage, { config = schema.VolumeRequest {}, music = schema.VolumeSet {} }), "Deployment", "demo"))
    assert [m.name for m in _unbound.containers[0].volumeMounts] == ["config"]
    assert [m.name for m in _empty.containers[0].volumeMounts] == ["config"]
}

test_volume_set_binding_is_validated = lambda {
    _storage = { config = { mountPath = "/config" }, music = { mountPath = "/media/music" } }
    _single = runtime.catch(lambda {
        _renderMedia(_storage, { config = schema.VolumeRequest {}, music = schema.VolumeExisting { claim = "x" } })
    })
    assert "storage requirement 'music' takes several volumes: bind a schema.VolumeSet" in _single, _single
    _set = runtime.catch(lambda {
        _renderMedia(_storage, { config = schema.VolumeSet { volumes = _library }, music = schema.VolumeSet {} })
    })
    assert "storage requirement 'config' takes one volume, not a VolumeSet" in _set, _set
    _clash = runtime.catch(lambda {
        _a = _mediaApp(_storage)
        _a.data = { "music-jazz" = schema.Persistence { volume = schema.VolumeEmpty {} } }
        render(engine.instantiate(_a, schema.InstanceConfig { persistence = {
            config = schema.VolumeRequest {}
            music = schema.VolumeSet { volumes = { jazz = _library.jazz } }
        } }))
    })
    assert "volume 'music-jazz' of a VolumeSet has the same name as a data item" in _clash, _clash
    _subpath = runtime.catch(lambda {
        _storageSubpath = { config = { mountPath = "/config" }, music = { mountPath = "/media/music", subpath = { volume = "config" } } }
        _renderMedia(_storageSubpath, { config = schema.VolumeRequest {}, music = schema.VolumeSet { volumes = _library } })
    })
    assert "storage 'music' of unit 'web' (component 'web') mounts a VolumeSet and must not set `subpath`" in _subpath, _subpath
}

test_required_volume_set_needs_a_volume = lambda {
    _msg = runtime.catch(lambda {
        _a = _mediaApp({ music = { mountPath = "/media/music" } })
        _c = schema.InstanceConfig { persistence = { music = schema.VolumeSet {} } }
        _a.metadata.persistence = { music = schema.PersistenceSpecs { multiple = True } }
        render(engine.instantiate(_a, _c))
    })
    assert "storage requirement 'music' is not optional: its VolumeSet needs at least one volume" in _msg, _msg
}

test_secret_reference_mounted_with_volume = lambda {
    _rs = render(_app({
        "tls.crt" = schema.SecretReference { name = "precreated-tls", volume = "tls" }
        "tls.key" = schema.SecretReference { name = "precreated-tls", volume = "tls" }
    }, { tls = { mountPath = "/etc/tls", readOnly = True } }, {}))
    assert not ofKind(_rs, "Secret") and not ofKind(_rs, "ExternalSecret")
    _d = find(_rs, "Deployment", "demo")
    _v = [v for v in podSpec(_d).volumes if v.name == "tls"][0]
    assert _v.secret.secretName == "precreated-tls" and [i.key for i in _v.secret.items] == ["tls.crt", "tls.key"], "${_v}"
    _m = [m for m in containers(_d)[0].volumeMounts if m.name == "tls"][0]
    assert _m.mountPath == "/etc/tls" and _m.readOnly, "${_m}"
    # the referenced Secret exists already: the only "problem" is that it is not generated
    _p = problems(_rs)
    assert all p in _p { "Secret precreated-tls which is not generated" in p }, "${_p}"
}

_certApp = lambda dnsSuffix: str -> schema.Application {
    _a = schema.Application {
        metadata = { name = "demo", owner = "team-a", category = "test" }
        components = { web = schema.ComponentService { units = { web = schema.ServiceUnit {
            image = image
            ports = {
                http = { port = 8080 }
                imaps = { port = 993, protocol = "tcp", expose = "direct", dnsSuffix = "mail" }
            }
            storage = { tls = { mountPath = "/etc/tls" } }
        } } } }
        data = { tls = schema.Certificate { dnsSuffix = dnsSuffix } if dnsSuffix else schema.Certificate {} }
    }
    _a
}

test_certificate_issued_by_platform_and_mounted = lambda {
    _rs = renderWith(_certApp(""), { certificates = { name = "letsencrypt" } })
    _c = find(_rs, "Certificate", "demo-tls")
    assert _c.apiVersion == "cert-manager.io/v1", "${_c.apiVersion}"
    assert _c.spec.secretName == "demo-tls", "${_c.spec}"
    assert _c.spec.issuerRef == { name = "letsencrypt", kind = "ClusterIssuer", group = "cert-manager.io" }, "${_c.spec.issuerRef}"
    _host = find(_rs, "HTTPRoute", "demo").spec.hostnames[0]
    assert _c.spec.dnsNames == [_host], "${_c.spec.dnsNames} (route: ${_host})"
    _d = find(_rs, "Deployment", "demo")
    _v = [v for v in podSpec(_d).volumes if v.name == "tls"][0]
    assert _v.secret.secretName == "demo-tls" and _v.secret.defaultMode == 288, "${_v}"
    _m = [m for m in containers(_d)[0].volumeMounts if m.name == "tls"][0]
    assert _m.mountPath == "/etc/tls" and _m.readOnly, "${_m}"
    assertConsistent(_rs)
}

test_certificate_for_direct_ports = lambda {
    _rs = renderWith(_certApp("mail"), { certificates = { name = "internal-ca", kind = "Issuer" } })
    _c = find(_rs, "Certificate", "demo-tls")
    _host = find(_rs, "HTTPRoute", "demo").spec.hostnames[0]
    assert _c.spec.dnsNames == ["demo-mail" + _host[4:]], "${_c.spec.dnsNames}"
    assert _c.spec.issuerRef.kind == "Issuer"
}

test_certificate_needs_platform_issuer = lambda {
    _msg = runtime.catch(lambda { render(_certApp("")) })
    assert "is a Certificate, but the platform issues no certificates" in _msg, _msg
}
