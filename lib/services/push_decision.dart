/// Qué hacer en la nube con una fila local, según su `sync_status`.
enum PushAction { upsert, delete, skip }

PushAction pushActionFor(String syncStatus) => switch (syncStatus) {
      'pending_insert' || 'pending_update' => PushAction.upsert,
      'pending_delete' => PushAction.delete,
      _ => PushAction.skip,
    };

const _localOnly = {'sync_status', 'updated_at', 'created_at'};

/// Quita las columnas propias del dispositivo. Un `deleted_at` vacío tampoco
/// viaja: una edición hecha sin conexión no debe revivir lo que otro borró.
Map<String, dynamic> remotePayload(Map<String, dynamic> json) => {
      for (final entry in json.entries)
        if (!_localOnly.contains(entry.key) && !(entry.key == 'deleted_at' && entry.value == null))
          entry.key: entry.value,
    };
