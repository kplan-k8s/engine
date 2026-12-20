# Composition tests over the example packages: every example must render consistent manifests.
import packages.hello
import packages.media
import packages.mosquitto
import packages.shop
import schema
import engine

# Render the shop package with an instance configuration, as its `pkg` does.
_renderShop = lambda config: shop.ShopConfig -> [any] {
    render(engine.instantiate(shop.application(config), config))
}

test_hello_example = lambda {
    _rs = render(hello.application(hello.HelloConfig { greeting = "Hi" }))
    assertConsistent(_rs)
    assert envOf(find(_rs, "Deployment", "hello"), "hello").GREETING.value == "Hi"
}

test_shop_example = lambda {
    _rs = _renderShop(shop.ShopConfig {})
    assertConsistent(_rs)
    _web = find(_rs, "Deployment", "shop-web")
    assert podSpec(_web).imagePullSecrets == [{ name = "registry-pull" }]
    assert envOf(_web, "web").REDIS_URL.value == "redis://shop-cache-redis:6379"
    assert envOf(_web, "web").PUBLIC_URL.value == "https://shop.apps.example.com"
    assert "DB_HOST" in envOf(find(_rs, "CronJob", "shop-cleanup"), "cleanup")
    assert "PAYMENT_API_KEY" not in envOf(find(_rs, "CronJob", "shop-cleanup"), "cleanup"), "component filter on data"
    assert find(_rs, "PersistentVolumeClaim", "shop").spec.resources.requests.storage == "10Gi"
    assert find(_rs, "ConfigMap", "shop-settings").data == { "shop.toml" = "log_level = \"info\"" }
}

test_shop_instance_overrides = lambda {
    _rs = _renderShop(shop.ShopConfig {
        logLevel = "warn"
        persistence = { uploads = schema.VolumeRequest { size = "50Gi" } }
    })
    assert find(_rs, "PersistentVolumeClaim", "shop").spec.resources.requests.storage == "50Gi"
    assert find(_rs, "ConfigMap", "shop-settings").data["shop.toml"] == "log_level = \"warn\""
}

test_media_example = lambda {
    _config = media.MediaConfig { persistence = {
        config = schema.VolumeRequest {}
        music = schema.VolumeSet { volumes = { jazz = schema.VolumeRemote { type = "nfs", server = "nas", path = "/jazz" } } }
    } }
    _rs = render(engine.instantiate(media.application(_config), _config))
    assertConsistent(_rs)
    _mounts = podSpec(find(_rs, "Deployment", "media")).containers[0].volumeMounts
    assert [m.mountPath for m in _mounts] == ["/config", "/cache", "/media/music/jazz"]
}

# The brokers reach the hub by its Service; each pod mounts only the secrets it needs.
test_mosquitto_example = lambda {
    _config = mosquitto.MosquittoConfig {
        accounts = { sensors = { write = ["building/#"] }, dashboard = { read = ["#"] } }
        criticality = { broker = "critical" }
    }
    _rs = render(engine.instantiate(mosquitto.application(_config), _config))
    assertConsistent(_rs)
    _broker = find(_rs, "Deployment", "mosquitto-broker")
    _hub = find(_rs, "Deployment", "mosquitto-hub")
    assert _broker.spec.replicas == 3 and _hub.spec.replicas == 1
    assert _hub.spec.strategy == { type = "Recreate" }
    assert [e.value for e in podSpec(_broker).initContainers[0].env if e.name == "HUB_HOST"] == ["mosquitto-hub"]
    assert find(_rs, "Service", "mosquitto-hub").spec.selector["app.kubernetes.io/component"] == "hub"
    assert find(_rs, "Service", "mosquitto-broker").spec.type == "ClusterIP", "external only on request"
    assert find(_rs, "Service", "mosquitto-broker").spec.sessionAffinity == "ClientIP"
    _secrets = lambda d -> {str:} { { v.name = [i.key for i in v.secret.items] for v in podSpec(d).volumes if v.secret } }
    assert _secrets(_broker) == { bridge = ["bridge"], accounts = ["sensors", "dashboard"] }, "${_secrets(_broker)}"
    assert _secrets(_hub) == { bridge = ["bridge"] }, "the hub gets no account passwords"
    assert find(_rs, "ConfigMap", "mosquitto-broker-config").data.acl == "user sensors\ntopic write building/#\n\nuser dashboard\ntopic read #\n\n"
}

# Connections and messages are logged only on request; switching restarts brokers and hub (CONFIG changes).
test_mosquitto_log = lambda {
    _quiet = mosquitto.MosquittoConfig { accounts = { dashboard = { read = ["#"] } } }
    _loud = mosquitto.MosquittoConfig { accounts = { dashboard = { read = ["#"] } }, log = "connections" }
    _all = mosquitto.MosquittoConfig { accounts = { dashboard = { read = ["#"] } }, log = "messages" }
    _rs = render(engine.instantiate(mosquitto.application(_quiet), _quiet))
    _rs2 = render(engine.instantiate(mosquitto.application(_loud), _loud))
    _rs3 = render(engine.instantiate(mosquitto.application(_all), _all))
    assert "connection_messages false" in find(_rs, "ConfigMap", "mosquitto-broker-config").data["mosquitto.conf"]
    assert "connection_messages false" in find(_rs, "ConfigMap", "mosquitto-hub-config").data["mosquitto.conf"]
    assert "connection_messages" not in find(_rs2, "ConfigMap", "mosquitto-broker-config").data["mosquitto.conf"]
    assert "log_type" not in find(_rs2, "ConfigMap", "mosquitto-broker-config").data["mosquitto.conf"]
    assert "log_type all" in find(_rs3, "ConfigMap", "mosquitto-broker-config").data["mosquitto.conf"]
    assert "connection_messages" not in find(_rs3, "ConfigMap", "mosquitto-hub-config").data["mosquitto.conf"]
    _config = lambda rs, d -> [str] { [e.value for e in podSpec(find(rs, "Deployment", d)).initContainers[0].env if e.name == "CONFIG"] }
    assert _config(_rs, "mosquitto-broker") != _config(_rs2, "mosquitto-broker")
    assert _config(_rs, "mosquitto-hub") != _config(_rs2, "mosquitto-hub")
}

# Without the volume `retained`, nothing is saved; with it, only the hub saves, on its volume.
test_mosquitto_retained = lambda {
    _accounts = { dashboard = { read = ["#"] } }
    _without = mosquitto.MosquittoConfig { accounts = _accounts }
    _rs = render(engine.instantiate(mosquitto.application(_without), _without))
    assert "persistence false" in find(_rs, "ConfigMap", "mosquitto-hub-config").data["mosquitto.conf"]
    assert not [r for r in _rs if r.kind == "PersistentVolumeClaim"], "no volume unless bound"
    _with = mosquitto.MosquittoConfig { accounts = _accounts, persistence = { retained = schema.VolumeRequest {} } }
    _rs2 = render(engine.instantiate(mosquitto.application(_with), _with))
    assertConsistent(_rs2)
    assert "persistence true\npersistence_location /mosquitto/data/" in find(_rs2, "ConfigMap", "mosquitto-hub-config").data["mosquitto.conf"]
    assert "persistence false" in find(_rs2, "ConfigMap", "mosquitto-broker-config").data["mosquitto.conf"], "brokers never save"
    _mounts = lambda d -> [str] { [m.mountPath for c in podSpec(d).containers for m in c.volumeMounts] }
    assert "/mosquitto/data" in _mounts(find(_rs2, "Deployment", "mosquitto-hub"))
    assert "/mosquitto/data" not in _mounts(find(_rs2, "Deployment", "mosquitto-broker"))
}

