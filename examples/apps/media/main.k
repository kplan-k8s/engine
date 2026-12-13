# Instance of the `media` package with two music libraries; no movies.
import packages.media as pkg
import platform.prod
import schema

pkg.pkg( pkg.MediaConfig {
    persistence = {
        config = schema.VolumeRequest {}
        music = schema.VolumeSet {
            volumes = {
                jazz = schema.VolumeRemote { type = "nfs", server = "nas.example.com", path = "/export/music/jazz" }
                classic = schema.VolumeExisting { claim = "media-classic" }
            }
        }
    }
}, prod.settings )
