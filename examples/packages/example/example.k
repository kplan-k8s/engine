import schema
import engine

schema ConfigReitti(schema.InstanceConfig):
    photonURL?: str
    logLevel?: str

# Identity and requirements of the package, also for instance owners (kplan describe).
metadata = schema.Metadata {
    name = "reitti"
    owner = "team-a"
    persistence = {
        tracks = schema.PersistenceSpecs { pattern = "objects", size = "100Mi" }
        tiles = schema.PersistenceSpecs { pattern = "objects", size = "1Gi" }
    }
    images = {
        # Renovate updates the tag here; the tile cache follows it
        reitti = {
            repository = "dedicatedcode/reitti"
            tag = "5.6.1"
            # the git tags of the releases are "v" and the version
            releaseNotes = "https://github.com/dedicatedcode/reitti/releases/tag/v{version}"
        }
    }
}

pkg = lambda _instance_config: ConfigReitti, settings: any -> any {
    _application = schema.Application {
        metadata = metadata
        components = {
            (metadata.name) = schema.ComponentService {
                # The image starts as root and switches to user 1000 (built for docker-compose);
                # started as 1000 directly (default uid/gid) it meets "restricted". The instance
                # sets volumeGid to make /data writable.
                units = {
                    (metadata.name) = schema.ServiceUnit {
                        image = metadata.images.reitti
                        env = {
                            PHOTON_BASE_URL = {
                                value = "http://photon:80" if not _instance_config.photonURL else _instance_config.photonURL
                            }
                            TILES_CACHE = {
                                resolve = { code = "component-url", param = "tiles" }
                            }
                            if _instance_config.logLevel:
                                LOGGING_LEVEL = {
                                    value = _instance_config.logLevel
                                }
                        }
                        ports = {
                            http = {
                                port = 8080
                                protocol = "http"
                            }
                        }
                        sizing = { memory = "xlarge", speed = "fast" }
                        health = {
                            startup = {
                                http = "/actuator/health/liveness"
                                budget = 300
                            }
                            readiness = {
                                http = "/actuator/health/readiness"
                            }
                            liveness = {
                                http = "/actuator/health/liveness"
                            }
                        }
                        storage = {
                            tracks = schema.Storage {
                                mountPath = "/data"
                           }
                        }
                    }
                }
            }
            tiles = schema.ComponentService {
                # nginx master process runs as root (port 80, user switch to "nginx")
                uid = 0
                gid = 0
                units = {
                    tiles = schema.ServiceUnit {
                        # released with Reitti, under the same version
                        image = { repository = "dedicatedcode/reitti-tile-cache", tag = metadata.images.reitti.tag }
                        ports = {
                            http = {
                                port = 80
                                protocol = "http"
                                expose = "no"
                            }
                        }
                        resources = {
                            memory = "medium"
                        }
                        health = {
                            startup = {
                                http = "/osm/0/0/0.png"
                            }
                            readiness = {
                                http = "/osm/0/0/0.png"
                            }
                            liveness = {
                                http = "/osm/0/0/0.png"
                            }
                        }
                        storage = {
                            tiles = schema.Storage {
                                mountPath = "/var/cache/nginx"
                           }
                        }
                    }
                }
            }
        }
        services = {
            db = schema.Database {
                type = "postgresql"
                env = {
                    POSTGIS_HOST = "server"
                    POSTGIS_PORT = "port"
                    POSTGIS_DB = "database"
                    POSTGIS_USERNAME = "username"
                    POSTGIS_PASSWORD = "password"
                }
                component = ["reitti"]
            }
            redis = schema.Redis {
                env = {
                    REDIS_HOST = "server"
                    REDIS_PORT = "port"
                }
                component = ["reitti"]
            }
        }
    }

    _manifests = engine.render( _application, settings, _instance_config )
    _manifests
}

