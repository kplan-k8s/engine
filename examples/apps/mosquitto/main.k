# MQTT for the sensors of a building: they publish, a dashboard reads.
import packages.mosquitto as pkg
import platform

pkg.pkg( pkg.MosquittoConfig {
    accounts = {
        sensors = { write = ["building/+/temperature", "building/+/humidity"] }
        dashboard = { read = ["building/#"] }
    }
    external = True
    metadata = { owner = "Facilities", contact = "facilities@example.com" }
}, platform.settings )
