# Inicio de sesión institucional

Estado: implementado; las pruebas con proveedores reales requieren configuración y cuentas institucionales. Este contrato corresponde al proyecto derivado `TecNM_LoginControl`.

## Alcance y reglas

Cualquier persona con una cuenta válida de los dominios institucionales permitidos puede iniciar sesión con Google o Microsoft y ver una bienvenida con su nombre y tipo. Cada usuario tiene exactamente un tipo: `superadmin`, `admin`, `docente` o `default`. El tipo `superadmin` permite administrar módulos y asignaciones conforme al [contrato de módulos](module-access.spec.md). Los tipos `admin`, `docente` y `default` no conceden funciones administrativas. El login solo concede `default`; los demás tipos se asignan manualmente fuera del login.

No hay autorregistro arbitrario, edición de usuarios o correos ni renovación automática. Una cuenta desconocida se crea automáticamente solo después de validar la identidad, el correo y la organización del proveedor; recibe tipo `default`. Las cuentas ya registradas conservan su tipo y nombres. La integración con aplicaciones y la autorización administrativa se definen en el [contrato de módulos](module-access.spec.md). La corrección de registros y la asignación de tipos distintos de `default` son externas al login. La bienvenida de las altas nuevas usa los nombres validados del proveedor; si faltan, usa el correo.

- Google requiere correo verificado del dominio exacto `itsmva.edu.mx` y organización Workspace autorizada. Si el correo ya existe sin `sub`, se vincula el `sub` validado; si el correo no existe, se crea la cuenta con tipo `default` y se guarda el `sub`. Después deben coincidir correo y `sub`.
- Microsoft requiere correo del dominio exacto `monclova.tecnm.mx` y tenant autorizado. Si el correo ya existe sin identificadores, se vinculan `tid` y `oid` validados; si el correo no existe, se crea la cuenta con tipo `default` y se guardan ambos. Después deben coincidir correo y ambos identificadores. El tipo de cuenta y el claim `acct` no determinan el acceso.
- No se aceptan subdominios. El dominio no sustituye las comprobaciones de identidad y organización.
- Una identidad ya vinculada no se sustituye durante el inicio de sesión. Si el identificador estable ya pertenece a otro usuario, o el correo ya está vinculado a otro identificador, se rechaza el acceso sin crear ni duplicar cuentas. La vinculación inicial y el alta automática son atómicas y solo usan claims verificados del proveedor.
- El alta automática usa `given_name` y `family_name`; si faltan, deriva el nombre de `name` y, como último recurso, del correo. Los nombres se normalizan, se recortan a los límites de la tabla y nunca quedan vacíos.
- Para correos se eliminan espacios exteriores y se comparan sin distinguir mayúsculas, también para unicidad por proveedor. Los identificadores externos se comparan exactamente, sin normalización de correo.

## Contrato HTTP

Todas las rutas pertenecen al backend. El frontend usa la misma dirección pública mediante el proxy `/api` cuando esté disponible. Las URL de despliegue y callbacks se configuran por entorno.

| Método y ruta | Acceso | Comportamiento |
| --- | --- | --- |
| `GET /api/session/login/{provider}` | Público | Inicia OIDC para `google` o `microsoft` y redirige al proveedor. Otro valor responde `404`. |
| `GET /api/session/callback/{provider}` | Público, correlacionado | Procesa el callback del proveedor, emite la cookie solo si se autoriza y redirige a la aplicación. Los fallos vuelven a la pantalla de inicio con un resultado genérico, sin tokens ni datos personales en la URL. |
| `GET /api/session` | Cookie de sesión | `200` con los datos actuales del usuario; `401` si la sesión no es válida, fue revocada o el usuario ya no existe. |
| `POST /api/session/logout` | Cookie de sesión y protección CSRF mediante origen exacto | Registra la revocación (`jti`) en `revoked_sessions` antes de borrar la cookie y responde `204`. No cierra la sesión del proveedor. |

Respuesta de sesión `200`, JSON:

```json
{
  "user": {
    "id": "11111111-1111-4111-8111-111111111111",
    "firstNames": "Ana",
    "paternalLastName": "García",
    "maternalLastName": null,
    "userType": { "code": "docente", "name": "Docente" }
  },
  "expiresAt": "2026-10-29T19:00:00Z"
}
```

`maternalLastName` puede ser `null` o cadena vacía. `expiresAt` es la fecha UTC correspondiente al `exp` del JWT. Las respuestas de sesión y errores de autenticación no deben almacenarse en caché. Fallos no revelan si existe una cuenta ni exponen excepciones. Con credenciales de proveedor ausentes, vacías o con espacios, el login responde `503` y el health público sigue disponible. Los errores de configuración o disponibilidad del proveedor se distinguen de un rechazo de identidad en el servidor, sin mostrar detalles sensibles al usuario.

El backend emite un JWT propio con `sub` igual al UUID interno, `iss`, `aud`, `iat`, `exp`, `jti` aleatorio y `user_type` con el código estable. Dura una hora desde su emisión; firma, emisor, audiencia y vencimiento se validan en cada consulta protegida. No contiene correos, nombres, identificadores externos ni secretos. No se introduce en URLs ni es accesible a JavaScript: se transporta en cookie `HttpOnly` y `Secure`. La cookie usa `SameSite=Lax`. El cierre de sesión exige un encabezado `Origin` que coincida con el origen HTTPS del frontend; un origen ausente o diferente responde `403`. Para acceso entre orígenes se permiten credenciales únicamente desde los orígenes CORS configurados.

Si el tipo cambia durante la sesión, el JWT conserva el anterior hasta vencer; la consulta de sesión obtiene el tipo vigente de la base. La administración de módulos verifica el tipo vigente y las asignaciones en la base de datos. La eliminación de un usuario se detecta en la siguiente consulta; no hay heartbeat. Al vencer, se exige iniciar sesión de nuevo, aunque el proveedor puede reconocer una sesión propia existente.

## Criterios de aceptación

1. Cada proveedor permite el ingreso de una cuenta válida. Si el correo no existía, la cuenta se crea con tipo `default` y la bienvenida muestra el nombre obtenido del proveedor y el tipo actual.
2. Identidad inválida, vencida, no correlacionada, con correo de otro dominio o subdominio, o que no coincide con una identidad ya vinculada no produce una cookie de sesión ni crea cuentas. Se rechazan dominios distintos; una cuenta Microsoft invitada puede acceder si cumple las mismas validaciones y su correo pertenece al dominio permitido.
3. El JWT contiene solo los claims previstos y vence a la hora; uno alterado, vencido o con emisor o audiencia incorrectos se rechaza.
4. La consulta devuelve `401` para una cookie inválida o un usuario eliminado. El frontend consulta al cargar y al regresar a la pestaña, sin polling, y muestra el vencimiento al cumplirse la hora.
5. Cerrar sesión borra la cookie y regresa al inicio; no afecta al proveedor. Una copia previa del JWT se rechaza en la siguiente consulta.
6. Un cambio de tipo aparece en la siguiente consulta, aunque el JWT conserve el valor anterior. La administración de módulos exige `superadmin` vigente; los permisos no se obtienen del tipo anterior incluido en el JWT.
7. Se verifican los flujos con proveedores simulados y base aislada, incluidas el alta automática con tipo `default`, la conservación de tipos existentes y los intentos concurrentes; las pruebas reales dependen de cuentas, configuración y credenciales institucionales.

Detalles de implementación y aceptación: [backend](../backend/Modules/Session/specs/session.spec.md) y [frontend](../frontend/src/modules/session/specs/session.spec.md). Referencia de decisiones: [plan](../plans/session-control-plan.md).
