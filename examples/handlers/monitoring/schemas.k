import regex
import schema

# Schemas for packages (via the generated `crs` module): one per kind of the handler, extending
# schema.CustomResource with apiVersion and kind fixed.

schema ServiceMonitor(schema.CustomResource):
    """Scrapes a port of a unit with the Prometheus operator.

    Attributes
    ----------
    component : str, required
        Component with the port.
    unit : str, optional
        Unit with the port; default: the unit named like the component.
    port : str, required
        Name of the port to scrape.
    path : str, optional
        HTTP path of the metrics; default: "/metrics".
    interval : str, optional
        Scrape interval; default: "30s".
    """
    apiVersion = "monitoring.coreos.com/v1"
    kind = "ServiceMonitor"
    component: str
    unit?: str
    port: str
    path: str = "/metrics"
    interval: str = "30s"

    check:
        apiVersion == "monitoring.coreos.com/v1" and kind == "ServiceMonitor", \
            "ServiceMonitor: apiVersion and kind are fixed (monitoring.coreos.com/v1, ServiceMonitor)"
        regex.match( interval, r"^[0-9]+(ms|s|m|h)$" ), "interval '${interval}' is not a duration such as '30s'"
        path.startswith( "/" ), "path '${path}' must start with '/'"
