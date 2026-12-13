# Media server package: the instance binds any number of media libraries (VolumeSet).
import schema
import engine

schema MediaConfig(schema.InstanceConfig):
    persistence?: {str: schema.PersistenceTypes} = { config = schema.VolumeRequest {} }

# Identity and requirements of the package, also for instance owners (kplan describe).
metadata = schema.Metadata {
    name = "media"
    owner = "team-media"
    # Storage requirements; `music` and `movies` take a set of volumes each, mounted at
    # "/media/<requirement>/<volume name>".
    persistence = {
        config = schema.PersistenceSpecs { pattern = "config", size = "2Gi" }
        music = schema.PersistenceSpecs { pattern = "import", multiple = True, optional = True }
        movies = schema.PersistenceSpecs { pattern = "import", multiple = True, optional = True }
    }
    images = {
        jellyfin = {
            repository = "jellyfin/jellyfin"
            tag = "10.10.7"
        }
    }
}

# The application model, separate from rendering so tests can inspect it (see tests/examples_test.k).
application = lambda config: MediaConfig -> schema.Application {
    _app = schema.Application {
        metadata = metadata
        components = {
            media = schema.ComponentService {
                units = {
                    media = schema.ServiceUnit {
                        image = metadata.images.jellyfin
                        ports = { http = { port = 8096 } }
                        sizing = { memory = "xlarge", speed = "fast" }
                        health = { readiness = { http = { path = "/health", port = "http" } } }
                        storage = {
                            config = { mountPath = "/config" }
                            cache = { mountPath = "/cache" }
                            music = { mountPath = "/media/music", readOnly = True }
                            movies = { mountPath = "/media/movies", readOnly = True }
                        }
                    }
                }
            }
        }
        data = {
            cache = schema.Persistence { volume = schema.VolumeEmpty { maxSize = "5Gi" } }
        }
    }
    _app
}

# Entry point used by instances: render all manifests as a YAML stream.
pkg = lambda config: MediaConfig, settings: schema.PlatformSettings -> any {
    engine.render( application( config ), settings, config )
}
