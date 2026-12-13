# Todos & Ideas

## Engine

- Recreate strategy: an existing volume (`VolumeExisting`) forces `Recreate`; needed only if its
  access mode is not ReadWriteMany.
- Reload or restart on renewed certificates (`Certificate`, `SecretReference` mounts): services
  that read their certificates only at start (e.g. dovecot) keep the old one; e.g. a Reloader
  annotation or a package-defined reload command.
- Generic variables for the instance name and namespace (e.g. `KPLAN_INSTANCE_NAME`), set by the
  cmp's generate script from `ARGOCD_APP_NAME` / `ARGOCD_APP_NAMESPACE`, so that the engine is less
  specific to Argo CD.

## Packages and platform

- Better support for platform-defined defaults, e.g. mail settings (server, port, …).
- Map namespace to stage.
