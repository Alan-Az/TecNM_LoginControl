# Módulo backend de sesión

Estado: implementado; la prueba con proveedores reales está pendiente de configuración institucional. El contrato compartido es [inicio de sesión institucional](../../../../specs/session-control.spec.md).

## Identidad y sesión

- Usar OpenID Connect con código de autorización, PKCE, `state` y `nonce`. Validar firma, emisor, audiencia, expiración, correlación y organización antes de consultar y autorizar al usuario. Rechazar callbacks repetidos o no correlacionados.
- Google: exigir `email_verified`, `hd` del Workspace autorizado y correo de dominio exacto. Si el correo no existe, crear el usuario con tipo `default`, el `sub` validado y los nombres de los claims; si existe sin `sub`, vincularlo atómicamente; si ya existe con otro `sub`, rechazar.
- Microsoft: solicitar los alcances `openid`, `email` y `profile` para obtener la identidad; validar tenant permitido, `tid`, `oid` y correo de dominio exacto. Si el correo no existe, crear el usuario con tipo `default` y ambos identificadores; si existe sin identificadores, vincularlos atómicamente; si ya existen y no coinciden, rechazar. No se exige ni se usa el claim `acct` para autorizar.
- El backend firma el JWT propio (incluyendo `jti` único por sesión) con clave exclusiva del backend y valida firma, algoritmo permitido, emisor, audiencia y vencimiento. Configurar y proteger clave, credenciales y valores por entorno; no registrar tokens, códigos de autorización ni secretos en logs; el proxy tampoco registra consultas de `/api/`. No exponer errores internos.
- Emitir cookie de sesión solo tras todas las comprobaciones. Proteger el cierre de sesión y cualquier operación mutativa contra CSRF; `state` y `nonce` protegen la correlación del flujo OIDC. Configurar CORS con orígenes explícitos cuando se usen credenciales entre orígenes.
- La consulta de sesión valida el JWT (incluido `jti`), comprueba que la sesión no esté registrada en `revoked_sessions` y busca el usuario y tipo actual en la base. Si no existe o fue revocada, responde `401`; no confunde fallos de base con una identidad inexistente. El cierre de sesión (`POST /api/session/logout`) registra el `jti` y su vencimiento en `revoked_sessions` antes de borrar la cookie con los atributos necesarios para eliminarla; no termina la sesión del proveedor externo. Las consultas y validaciones de módulos también rechazan sesiones revocadas.

## Persistencia

`database.sql` contiene el esquema unificado (incluidas `user_types`, `users`, `revoked_sessions`, módulos y tokens) y se aplica mediante carga explícita en una base preparada; editarlo no altera bases existentes y no se aplican cambios automáticos a bases reales como prueba.

- `revoked_sessions`: `id` UUID primario (correspondiente al `jti` del JWT revocado) y `expires_at` `timestamptz` obligatorio.

- `user_types`: `id` UUID, clave primaria; `code` único y estable; `name` no vacío para mostrar. Inicializar los códigos `superadmin`, `admin`, `docente`, `default`, con nombres visibles `Superadministrador`, `Administrador`, `Docente`, `Predeterminado`. Un código no cambia al modificar la etiqueta.
- `users`: `id` UUID primario; `user_type_id` UUID obligatorio con clave foránea a `user_types`; `first_names` varchar(150) y `paternal_last_name` varchar(100), obligatorios y no vacíos ni solo espacios; `maternal_last_name` varchar(100), nullable y admite cadena vacía; `google_email` y `microsoft_email` varchar(254), nullable; `google_subject` varchar(255), nullable; `microsoft_tenant_id` y `microsoft_object_id` UUID, nullable.
- Al menos un correo de proveedor debe estar presente. Los identificadores pueden faltar hasta el primer acceso; un identificador Google exige correo, y los identificadores Microsoft deben estar ambos presentes o ausentes y requieren correo. Los identificadores y correos presentes no son vacíos ni solo espacios.
- Cada correo es único por proveedor según la regla compartida, con múltiples nulos permitidos. `google_subject` es único con comparación exacta; el par Microsoft `(microsoft_tenant_id, microsoft_object_id)` es único. Verificar restricciones también al insertar datos fuera de la aplicación.
- Los correos almacenados deben estar normalizados según la regla compartida y pertenecer al dominio exacto del proveedor. El alta automática ocurre después de validar correo y organización, usa tipo `default` y solo aplica cuando el correo no existe. La corrección de registros y la asignación de otros tipos son responsabilidad de quien administra los datos fuera del login. El primer acceso válido vincula la identidad si el correo ya existía sin identificadores.
- El alta automática toma `given_name` y `family_name`; si faltan, deriva de `name` y, como último recurso, del correo. Normalizar los espacios, recortar a la longitud de las columnas y garantizar que los nombres no queden vacíos.
- Mantener entidades y mapeos EF Core alineados con SQL; consultas asíncronas sin SQL embebido. Los DTO de sesión no exponen entidades ni identificadores externos.

## Verificación

Construir el backend y comprobar el contrato compartido con base aislada e identidades simuladas. Cubrir ambos proveedores, altas automáticas de correos nuevos, conservación de tipos y nombres existentes, rechazo de identidades ya vinculadas, correos e identificadores incorrectos, correo ausente, invitados y `acct` ausente, dominio y organización incorrectos, firma y claims inválidos, correlación, repetición de callback, vencimiento, CSRF y cierre de sesión. Comprobar restricciones, datos semilla y unicidad en una base nueva aislada, así como cambio de tipo y eliminación del usuario. Documentar por separado la prueba con proveedores reales cuando se disponga de configuración y cuentas de prueba.

## Proveedores pendientes

Credenciales OIDC ausentes, vacías o con espacios no registran un proveedor utilizable. El intento de login de ese proveedor responde 503 sin impedir el health público ni el resto de rutas ajenas al login.
