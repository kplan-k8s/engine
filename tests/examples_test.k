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
        accounts = { sensors = { topics = ["building/#"], access = "write" }, dashboard = { access = "read" } }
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

