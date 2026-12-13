# Minimal package: one web container exposed through the platform's ingress gateway.
import schema
import engine

# Settings a service owner may change per instance (layer 1).
schema HelloConfig(schema.InstanceConfig):
    greeting?: str

# Identity and requirements of the package, also for instance owners (kplan describe).
metadata = schema.Metadata {
    name = "hello"
    owner = "team-a"
    images = {
        hello = {
            repository = "nginxdemos/hello"
            tag = "0.4"
        }
    }
}

# The application model, separate from rendering so tests can inspect it (see tests/examples_test.k).
application = lambda config: HelloConfig -> schema.Application {
    _app = schema.Application {
        metadata = metadata
        components = {
            hello = schema.ComponentService {
                units = {
                    hello = schema.ServiceUnit {
                        image = metadata.images.hello
                        ports = {
                            http = { port = 80 }
                        }
                        env = {
                            GREETING = { value = config.greeting or "Hello" }
                        }
                        health = {
                            readiness = { http = "/" }
                        }
                    }
                }
            }
        }
    }
    _app
}

# Entry point used by instances: render all manifests as a YAML stream.
pkg = lambda config: HelloConfig, settings: schema.PlatformSettings -> any {
    engine.render( application( config ), settings, config )
}
