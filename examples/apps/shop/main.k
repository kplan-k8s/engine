# Production instance of the `shop` package with a larger upload volume.
import packages.shop as pkg
import platform.prod
import schema

pkg.pkg( pkg.ShopConfig {
    logLevel = "warn"
    persistence = {
        uploads = schema.VolumeRequest { size = "50Gi" }
    }
    metadata = { owner = "Shop Team", contact = "info@shop.example.com" }
}, prod.settings )
