import schema

_svcMemcached_Unit = lambda _instance: InstanceData, memcached: schema.Memcached -> schema.ServiceUnit {
    _m = schema.ServiceUnit {
        image = {
            repository = _instance.platform.memcached.repository
            tag = _instance.platform.memcached.tag
        }
        env = {
            MEMCACHED_MAX_MEMORY = {
                value = str( memcached.memory )
            }
            MEMCACHED_MAX_CONNECTIONS = {
                value = str( memcached.connections )
            }
        }
        ports = {
            memcached = {
                port = 11211
                protocol = "tcp"
                expose = "no"
            }
        }
        sizing = {
            memory = "small" if memcached.memory <= 96 else "medium" if memcached.memory <= 480 else "large"
            speed = "normal"
        }
        health = {
            startup = {
                socket = "memcached"
            }
            readiness = {
                socket = "memcached"
            }
            liveness = {
                socket = "memcached"
            }
        }
    }
    _m
}
