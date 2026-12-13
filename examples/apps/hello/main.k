# Instance of the `hello` package (layer 1): pick the package, the platform and the settings.
import packages.hello as pkg
import platform.prod

pkg.pkg( pkg.HelloConfig {
    greeting = "Grüezi"
}, prod.settings )
