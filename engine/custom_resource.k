import schema

# Handlers of the platform by kind ("<apiVersion>/<kind>"): {kind: {name, fns, settings}}. Checks
# the handler API version, the kinds and the settings of every installed handler.
_handlersByKind = lambda settings: schema.PlatformSettings -> {str:} {
    _installed = {
        n: { name = n, fns = h.handler(), settings = h.settings or {}, kinds = h.kinds }
        for n, h in settings.customResources or {}
    }
    _badAPI = [
        "'${n}' (API ${h.fns.getAPI()})"
        for n, h in _installed if h.fns.getAPI() not in HANDLER_API_VERSIONS
    ]
    assert not _badAPI, \
        "custom resource handler ${', '.join( _badAPI )} is not supported by this engine " + \
        "(handler API versions: ${', '.join( [str( v ) for v in HANDLER_API_VERSIONS] )}); update the handler or the engine"
    _badKinds = [
        "'${n}': ${', '.join( [k for k in h.kinds if k not in h.fns.kinds()] )}"
        for n, h in _installed if h.kinds and any k in h.kinds { k not in h.fns.kinds() }
    ]
    assert not _badKinds, \
        "platform settings: customResources ${'; '.join( _badKinds )} not supported by the handler"
    _claims = [{ kind = k, name = n } for n, h in _installed for k in h.kinds or h.fns.kinds()]
    _conflicts = [
        "${k} (${', '.join( [c.name for c in _claims if c.kind == k] )})"
        for k, _ in {(c.kind): True for c in _claims if len( [d for d in _claims if d.kind == c.kind] ) > 1}
    ]
    assert not _conflicts, \
        "platform settings: several custom resource handlers for ${'; '.join( _conflicts )}; restrict `kinds` of all but one"
    _badSettings = [n for n, h in _installed if "checkSettings" in h.fns and not h.fns.checkSettings( h.settings )]
    assert not _badSettings, "platform settings: invalid settings of custom resource handler '${', '.join( _badSettings )}'"
    {c.kind: _installed[c.name] for c in _claims}
}

# Completes a resource returned by a handler (or rendered generically): the namespace of the
# instance, common labels and annotations (taking precedence) and "<instance>-<key>" as default name.
_completeResource = lambda _instance: InstanceData, key: str, r: {str:} -> {str:} {
    assert r.apiVersion and r.kind, "custom resource '${key}': the handler returned a resource without apiVersion or kind"
    r | {
        metadata = (r.metadata or {}) | {
            name = r.metadata?.name or resourceName( _instance, key )
            namespace = _instance.namespace
            labels = (r.metadata?.labels or {}) | _instance.labels_common | _instance.labels_selectors
            annotations = (r.metadata?.annotations or {}) | _instance.annotations_common
        }
    }
}

# True for the plain form (schema.CustomResourceExpert), False for schemas of handlers.
_isPlainResource = lambda cr: schema.CustomResource -> bool {
    typeof( cr, True ) == "schema.CustomResourceExpert"
}

# The value as `any`: passes a schema.CustomResource where a schema.CustomResourceExpert is
# expected (KCL rejects the downcast statically).
_untyped = lambda value: any -> any {
    value
}

# Custom resources of the application: rendered by the platform's handler for their kind, else
# generically with the metadata of the instance. Schemas of handlers require the handler.
_customResources = lambda _instance: InstanceData, app: schema.Application -> [any] {
    _handlers = _handlersByKind( _instance.platform )
    _crs = app.customResources or {}
    _names = {k: cr.name or resourceName( _instance, k ) for k, cr in _crs}
    _tooLong = [n for k, n in _names if not _crs[k].name and len( n ) > 63]
    assert not _tooLong, \
        "custom resource name '${', '.join( _tooLong )}' exceeds 63 characters; shorten the key in customResources or set `name`"
    _required = app.metadata.customResourceHandlers or {}
    _requiredText = ", ".join( ["${n} ${h.version}" + (" (${h.url})" if h.url else "") for n, h in _required] )
    _unhandled = [
        "'${k}' (${cr.apiVersion}/${cr.kind})"
        for k, cr in _crs if not _isPlainResource( cr ) and "${cr.apiVersion}/${cr.kind}" not in _handlers
    ]
    assert not _unhandled, \
        "custom resource ${', '.join( _unhandled )} needs a custom resource handler, but the platform has none for the kind; " + \
        ("the package was developed with: ${_requiredText}" if _required else "ask the platform operator to install one")
    [
        r
        for k, cr in _crs
        for r in ([
            _completeResource( _instance, k, hr )
            for hr in _handlers["${cr.apiVersion}/${cr.kind}"].fns.render( _instance, app, k, cr, _handlers["${cr.apiVersion}/${cr.kind}"].settings )
        ] if "${cr.apiVersion}/${cr.kind}" in _handlers else [genericResource( _instance, k, _untyped( cr ) )])
    ]
}

# "<kind>/<name>" of resources that occur more than once, e.g. a custom resource with the name of
# a generated one.
_duplicateResources = lambda resources: [any] -> [str] {
    _ids = ["${r.kind}/${r.metadata.name}" for r in resources]
    [i for i, _ in {(i): True for i in _ids if len( [j for j in _ids if j == i] ) > 1}]
}
