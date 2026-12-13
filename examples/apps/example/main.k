import packages.example as pkg
import platform.prod
import schema

_config = pkg.ConfigReitti {
    volumeGid = 1000
    persistence = {
        tracks = schema.VolumeRequest {}
        tiles = schema.VolumeRequest {}
    }
}

pkg.pkg( _config, prod.settings )
