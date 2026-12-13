# MQTT for the sensors of a building: they publish, a dashboard reads.
import packages.mosquitto as pkg
import platform.prod

pkg.pkg( pkg.MosquittoConfig {
    accounts = {
        sensors = { topics = ["building/+/temperature", "building/+/humidity"], access = "write" }
        dashboard = { topics = ["building/#"], access = "read" }
    }
    external = True
    metadata = { owner = "Facilities", contact = "facilities@example.com" }
}, prod.settings )
