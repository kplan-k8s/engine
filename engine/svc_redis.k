import schema

_svcRedis_Unit = lambda _instance: InstanceData, redis: schema.Redis -> schema.ServiceUnit {
    _r = schema.ServiceUnit {
        image = {
            repository = _instance.platform.redis.repository
            tag = _instance.platform.redis.tag
        }
        ports = {
            redis = {
                port = 6379
                protocol = "tcp"
                expose = "no"
            }
        }
        resources = {}
        health = {
            startup = {
                socket = "redis"
            }
            readiness = {
                socket = "redis"
            }
            liveness = {
                socket = "redis"
            }
        }
    }
    _r
}
