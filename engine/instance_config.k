import schema

# Settings the instance owner sets for an instance (schema.InstanceConfig or a package schema
# extending it), stored in metadata.config by `render`.
_config = lambda app: schema.Application -> any {
    app.metadata.config or {}
}

# Storage keys of units must name a data item, a volume of one or a storage requirement. The
# schema defers this check while metadata.persistence is unset, i.e. until `render` has set it.
_checkStorageReferences = lambda app: schema.Application -> bool {
    _known = [n for n, _ in app.data or {}] + [n for n, _ in app.metadata.persistence or {}] + [
        d.volume for _, d in app.data or {}
        if typeof( d ) in ["Configuration", "Secret", "SecretValue", "SecretReference"] and d.volume
    ]
    _bad = [
        "storage '${sn}' of unit '${un}' (component '${cn}')" + (" uses subpath volume '${st.subpath.volume}'" if st.subpath else "")
        for cn, c in app.components
        for un, u in c.units
        for sn, st in u.storage or {}
        if (st.subpath.volume if st.subpath else sn) not in _known
    ]
    assert not _bad, \
        "${'; '.join( _bad )} does not reference an item in `data`, a `volume` of one or a storage requirement " + \
        "(`persistence` of `render` or `metadata.persistence`). Add a data item or storage requirement with this name, " + \
        "fix the key in `storage` or mount a `subpath`."
    True
}

# Persistence items for the volumes the instance binds to the package's storage requirements
# (metadata.persistence). Requirements that are not optional must be bound.
_boundPersistence = lambda app: schema.Application -> {str: schema.Persistence} {
    _specs = app.metadata.persistence or {}
    _bound = _config( app ).persistence or {}
    _unknown = [n for n, _ in _bound if n not in _specs]
    assert not _unknown, \
        "InstanceConfig.persistence binds '${', '.join( _unknown )}', which the package does not declare in metadata.persistence " + \
        "(declared: ${', '.join( [n for n, _ in _specs] ) or 'none'})"
    _missing = [n for n, s in _specs if not s.optional and n not in _bound]
    assert not _missing, \
        "storage requirement '${', '.join( _missing )}' of the package is not bound: add a volume to InstanceConfig.persistence, " + \
        "e.g. persistence = { ${_missing[0] if _missing else ''} = schema.VolumeRequest {} }"
    _setExpected = [n for n, v in _bound if _specs[n].multiple and typeof( v ) != "VolumeSet"]
    assert not _setExpected, \
        "storage requirement '${', '.join( _setExpected )}' takes several volumes: bind a schema.VolumeSet { volumes = {...} } in InstanceConfig.persistence"
    _setUnexpected = [n for n, v in _bound if not _specs[n].multiple and typeof( v ) == "VolumeSet"]
    assert not _setUnexpected, \
        "storage requirement '${', '.join( _setUnexpected )}' takes one volume, not a VolumeSet (the package does not declare it `multiple`)"
    _emptySets = [n for n, v in _bound if typeof( v ) == "VolumeSet" and not _specs[n].optional and not v.volumes]
    assert not _emptySets, "storage requirement '${', '.join( _emptySets )}' is not optional: its VolumeSet needs at least one volume"
    _setItems = _volumeSetItems( app )
    _clashes = [n for n, _ in _setItems if n in (app.data or {}) or n in _specs]
    assert not _clashes, \
        "volume '${', '.join( _clashes )}' of a VolumeSet has the same name as a data item or storage requirement; rename the volume in the set"
    _tooLong = [n for n, _ in _setItems if len( n ) > 63]
    assert not _tooLong, "volume '${', '.join( _tooLong )}' of a VolumeSet: '<requirement>-<volume name>' must not exceed 63 characters"
    _inData = [n for n, _ in app.data or {} if n in _specs]
    assert not _inData, \
        "data item '${', '.join( _inData )}' has the name of a storage requirement in metadata.persistence; " + \
        "remove it from `data`, the instance binds the volume in InstanceConfig.persistence"
    _tooSmall = [
        "'${n}' (${v.size or _specs[n].size} < ${_specs[n].minSize})"
        for n, v in _bound
        if typeof( v ) == "VolumeRequest" and _specs[n].minSize and (v.size or _specs[n].size) \
           and schema.quantityBytes( v.size or _specs[n].size ) < schema.quantityBytes( _specs[n].minSize )
    ]
    assert not _tooSmall, "volume ${', '.join( _tooSmall )} is smaller than the minSize the package requires"
    {
        **{n: schema.Persistence { volume = v } for n, v in _bound if typeof( v ) != "VolumeSet"}
        **_setItems
    }
}

# Persistence items for the volumes of VolumeSets, named "<requirement>-<volume name>".
_volumeSetItems = lambda app: schema.Application -> {str: schema.Persistence} {
    {
        "${n}-${vn}" = schema.Persistence { volume = v }
        for n, s in _config( app ).persistence or {} if typeof( s ) == "VolumeSet" \
        for vn, v in s.volumes
    }
}

# Storage of a unit with entries for VolumeSets replaced by one entry per volume of the set,
# mounted at "<mountPath>/<volume name>". Entries for unbound sets stay; they are not mounted.
_storageWithVolumeSets = lambda app: schema.Application, storage: {str: any} -> {str: any} {
    _sets = {n: s for n, s in _config( app ).persistence or {} if typeof( s ) == "VolumeSet"}
    {
        **{sn: st for sn, st in storage if sn not in _sets}
        **{
            "${sn}-${vn}" = { mountPath = st.mountPath.rstrip( "/" ) + "/" + vn, readOnly = st.readOnly }
            for sn, st in storage if sn in _sets \
            for vn, _ in _sets[sn].volumes
        }
    }
}

# Components whose units mount the volumes of VolumeSets.
_componentsWithVolumeSets = lambda app: schema.Application -> {str: schema.ComponentTypes} {
    _sets = [n for n, s in _config( app ).persistence or {} if typeof( s ) == "VolumeSet"]
    _withSubpath = [
        "storage '${sn}' of unit '${un}' (component '${cn}')"
        for cn, c in app.components
        for un, u in c.units
        for sn, st in u.storage or {}
        if sn in _sets and st.subpath
    ]
    assert not _withSubpath, "${'; '.join( _withSubpath )} mounts a VolumeSet and must not set `subpath`"
    _components: {str: any} = app.components
    {
        (cn) = c | { units = _unitsWithVolumeSets( app, c.units ) }
        for cn, c in _components
    }
}

_unitsWithVolumeSets = lambda app: schema.Application, units: {str: any} -> {str: any} {
    {(un) = u | ({ storage = _storageWithVolumeSets( app, u.storage ) } if u.storage else {}) for un, u in units}
}

# Whether a unit's storage is mounted: not if it refers to an optional storage requirement the
# instance left unbound.
_mounted = lambda app: schema.Application, storageName: str, storage: schema.Storage -> bool {
    _target = storage.subpath.volume if storage.subpath else storageName
    _target in (app.data or {}) or _target not in (app.metadata.persistence or {})
}

# Sizing `override` applied on top of `base`; set attributes of `override` win.
_mergeSizing = lambda base: any, override: schema.Sizing -> schema.Sizing {
    _s = schema.Sizing {
        memory = override.memory or override.size or base?.memory or base?.size
        speed = override.speed or base?.speed
        advancedDict = override.advancedDict or base?.advancedDict
    }
    _s
}

# Units with sizing overrides (by unit name) applied.
_sizedUnits = lambda units: {str: any}, overrides: {str: schema.Sizing} -> {str: any} {
    {
        (un) = u | ({ sizing = _mergeSizing( u.sizing or u.resources, overrides[un] ) } if un in overrides else {})
        for un, u in units
    }
}

# Components with the instance's criticality and sizing overrides applied.
_componentsWithOverrides = lambda app: schema.Application -> {str: schema.ComponentTypes} {
    _crit = _config( app ).criticality or {}
    _sizing = _config( app ).sizing or {}
    _badCrit = [n for n, _ in _crit if n not in app.components or typeof( app.components[n] ) not in ["ComponentService", "ComponentWorker"]]
    assert not _badCrit, \
        "InstanceConfig.criticality sets '${', '.join( _badCrit )}', which is not a service or worker component " + \
        "(available: ${', '.join( [n for n, c in app.components if typeof( c ) in ['ComponentService', 'ComponentWorker']] )})"
    _sizable = [cn + "." + un for cn, c in app.components for un, u in c.units if typeof( u ) != "InitUnit"]
    _badSizing = [
        "${cn}.${un}"
        for cn, us in _sizing
        for un, _ in us
        if cn not in app.components or un not in app.components[cn].units or typeof( app.components[cn].units[un] ) == "InitUnit"
    ]
    assert not _badSizing, \
        "InstanceConfig.sizing sets '${', '.join( _badSizing )}', which is not a unit with sizing " + \
        "(available: ${', '.join( _sizable )})"
    _components: {str: any} = app.components
    {
        (cn) = c | ({ criticality = _crit[cn] } if cn in _crit else {}) | ({ units = _sizedUnits( c.units, _sizing[cn] ) } if cn in _sizing else {})
        for cn, c in _components
    }
}
