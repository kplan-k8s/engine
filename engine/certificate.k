import schema

# Name of the cert-manager Certificate of data item `dataName` and of the Secret holding it.
_certificateName = lambda _instance: InstanceData, dataName: str -> str {
    "${_instance.name}-${_volumeName( dataName )}"
}

# A cert-manager Certificate per Certificate data item, issued by the platform's issuer for the
# host name of the instance (or of its direct ports with the item's dnsSuffix).
_certificates = lambda _instance: InstanceData, app: schema.Application -> [any] {
    _items = {
        (dataName) = d
        for dataName, d in app.data
        if d and typeof( d ) == "Certificate"
    } if app.data else {}
    _issuer = _instance.platform.certificates
    assert not _items or _issuer, \
        "data item ${', '.join( [n for n, _ in _items] )} is a Certificate, but the platform issues no certificates " + \
        "(PlatformSettings.certificates is not set)"
    [
        {
            apiVersion = "cert-manager.io/v1"
            kind = "Certificate"
            metadata = {
                name = _certificateName( _instance, dataName )
                namespace = _instance.namespace
                labels = _instance.labels_common | _instance.labels_selectors
                annotations = _instance.annotations_common
            }
            spec = {
                secretName = _certificateName( _instance, dataName )
                dnsNames = [_dnsName( _instance, d.dnsSuffix or "" )]
                issuerRef = {
                    name = _issuer.name
                    kind = _issuer.kind
                    group = "cert-manager.io"
                }
            }
        }
        for dataName, d in _items
    ]
}
