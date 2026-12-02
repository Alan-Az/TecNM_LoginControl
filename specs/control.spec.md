# Panel de control local

El panel `control.sh` administra contenedores independientes de frontend y backend; PostgreSQL corre en el anfitrión. El backend usa `backend/.env` para su conexión y Docker resuelve `host.docker.internal` hacia el anfitrión. El servidor PostgreSQL debe aceptar conexiones desde Docker y autorizar al usuario configurado.

El asistente propone la base `tecnm_logincontrol`, independiente de la base `postgre_recidencias` de Residencias. Cada esquema se crea únicamente en su propia base.

Dentro del submenú `6) Administrar base de datos`, la opción `1) Preparar base nueva y usuario exclusivo` prepara una base nueva `tecnm_logincontrol` y el rol exclusivo `tecnm_login_app`, sin privilegios de superusuario ni creación de bases o roles. Solicita credenciales administrativas para esta operación, genera una contraseña para el rol, inicializa el esquema y actualiza solo la conexión de `backend/.env` al terminar. Si la base o el rol ya existen, se detiene sin modificarlos; no recrea ni migra datos. Si falla un paso posterior a la creación, informa que pueden quedar recursos parciales y conserva la configuración anterior.

Crear o recrear pregunta siempre qué puerto se publicará en el anfitrión, ofreciendo el valor guardado como predeterminado (5173 frontend, 7001 backend). Enter acepta ese valor; una selección ocupada o inválida se vuelve a solicitar. El puerto se publica en todas las interfaces disponibles del anfitrión y se comprueba con direcciones comodín IPv4 e IPv6 antes de crear. El puerto seleccionado se guarda en el `.env` raíz y no modifica el puerto interno del contenedor. Los certificados locales de desarrollo se generan en `.docker/certs`. El estado comprueba HTTP del frontend y health del backend, la conexión PostgreSQL con las credenciales de `backend/.env` y el endpoint de conectividad del backend.

La carga de `database.sql` solicita conexión y contraseña de PostgreSQL sin guardarlas y aplica el archivo en la base indicada. La recreación elimina la base indicada y todos sus datos solo tras advertencia y confirmación explícita; después crea la base y aplica el SQL. El panel no incluye opción de migraciones; el esquema completo vive en `database.sql`. Los contenedores pueden reconstruirse por separado.

## Navegación del panel

- Menú principal: `1) Iniciar / levantar servicios`, `2) Ver estatus detallado`, `3) Detener servicios`, `4) Reiniciar servicios`, `5) Recrear servicios`, `6) Administrar base de datos`, `7) Ver registros` y `0) Salir`.
- `Iniciar / levantar servicios`, `Detener servicios`, `Reiniciar servicios` y `Recrear servicios` abren un submenú con `1) Backend`, `2) Frontend`, `3) Ambos` y `0) Volver`. `Ambos` procesa primero `backend` y después `frontend`; si falla un paso se detiene la operación y se muestra el fallo. Al iniciar un servicio cuyo contenedor aún no existe, el panel lo crea automáticamente.
- `Administrar base de datos` abre un submenú con `1) Preparar base nueva y usuario exclusivo`, `2) Cargar database.sql (puede reemplazar datos)`, `3) Recrear base de datos (elimina datos)`, `4) Limpiar contenedores y base (elimina datos)` y `0) Volver`.
- La navegación del menú principal y de los submenús usa entrada confirmada con Enter; `0` permite volver o salir. Los campos de texto y las confirmaciones de borrado también requieren Enter. Solo las confirmaciones rápidas `[s/N]` (como recrear o elegir asistente) y la pausa final leen una tecla en terminal (y por línea con entrada redirigida).
- El panel distingue encabezado, estados y grupos de acciones. Usa colores solo en una terminal compatible y respeta `NO_COLOR`; los estados incluyen texto legible sin color.
- Tras una operación se conserva la salida y se permite regresar con una tecla. Los errores permanecen visibles; al regresar al menú principal se vuelven a ejecutar las comprobaciones de estado.

## Verificación de navegación

`python3 scripts/check-control.py` prueba la selección y retorno, el orden de ambos servicios y los fallos con una pseudoterminal. Usa un proyecto temporal y acciones simuladas; no administra contenedores ni bases reales.

## Persistencia de puertos

El `.env` de la raíz guarda `TECNM_FRONTEND_PORT` y `TECNM_BACKEND_PORT`. El panel lo crea si falta y reutiliza los valores al iniciar, recrear y consultar estados. `.env.example` documenta los valores predeterminados. Los ajustes ajenos se conservan al guardar puertos; el archivo nunca se ejecuta como código. Si todavía no existe `.env`, se recuperan los puertos de `.docker/control.env` cuando esté presente. Las credenciales de la aplicación permanecen en `backend/.env`.

## Asistente de configuración del backend

Al crear servicios, si falta `backend/.env`, el panel ofrece crear el archivo con un asistente o configurarlo por cuenta propia y volver. La elección usa una tecla; los campos del asistente requieren Enter. El asistente explica que PostgreSQL está instalado en el anfitrión y que `host.docker.internal` permite acceder desde Docker a ese servidor local. Ofrece `localhost` y `5432` como valores predeterminados de servidor y puerto, aceptados con Enter; guarda `host.docker.internal` para que Docker acceda al anfitrión. Solicita dirección, puerto, base, usuario y contraseña de PostgreSQL de la aplicación, y origen HTTPS del frontend. La contraseña se oculta y no aparece en el resumen. Se conserva la entrada de contraseña sin imponer longitud mínima; PostgreSQL determina si autentica. Genera una clave de firma aleatoria y deja los proveedores pendientes con aviso explícito de que el login no estará disponible hasta configurarlos.

El archivo se crea únicamente al terminar y confirmar el guardado, con permisos `0600`, y no reemplaza archivos existentes sin la selección y confirmación del usuario. Cancelar o interrumpir antes de confirmar no crea un archivo parcial ni inicia o retira contenedores. Una vez guardado, continúa la acción elegida. El asistente no prueba conexiones ni crea usuarios o bases; guarda la configuración para Docker. Las credenciales administrativas para cargar SQL siguen siendo independientes.

Antes de crear, iniciar o recrear backend (también con “Ambos”), se usa `backend/.env`; el asistente se ofrece durante la creación y la recreación y después se intenta `SELECT 1=1` con sus credenciales. Una conexión fallida o un cliente `psql` ausente impide iniciar o retirar contenedores. Se informa que deben revisarse credenciales, servicio PostgreSQL y existencia de la base. No se crea ni se modifica la base de forma automática. La comprobación se realiza desde el anfitrión y no sustituye la comprobación backend → base del panel.

Al crear servicios, si `backend/.env` existe, se anuncia y se permite usarlo, iniciar el asistente para crear uno nuevo o cancelar. El reemplazo se confirma al guardar y es atómico; cancelar conserva el archivo anterior. Esta selección se realiza una sola vez por acción del panel, incluso al elegir ambos servicios.

## Limpieza de contenedores y base

La opción «Limpiar contenedores y base de datos» elimina los contenedores de frontend y backend administrados por el Compose del proyecto y la base elegida en PostgreSQL; no recrea recursos ni elimina imágenes, archivos de configuración o bases ajenas. Solicita conexión y consulta la existencia de la base antes de modificar recursos. Muestra los nombres de los contenedores y el destino, advierte de la pérdida de datos y requiere escribir `ACEPTO` y después el nombre exacto de la base, cada uno con Enter. Cualquier otra respuesta o fin de entrada cancela sin modificar recursos. Rechaza las bases de sistema. Si la base no existe, informa y permite limpiar los contenedores tras las mismas confirmaciones. Primero retira los contenedores y luego elimina la base; si falla un paso, informa que la limpieza puede haber quedado incompleta. No termina conexiones externas a PostgreSQL.

## Carga y destino de SQL

“Cargar base de datos” y “Recrear base de datos” solicitan un nombre `snake_case` de hasta 63 caracteres y consultan su existencia en el PostgreSQL local con las credenciales administrativas introducidas para esa ejecución. Un fallo de conexión o consulta detiene la operación; no se interpreta como base inexistente. Se rechazan `postgres`, `template0` y `template1`.

- Si no existe, se informa y se pregunta si se desea crearla; sin confirmación no se crea ni se carga SQL.
- Si existe, se informa “Ya existe. ¿Deseas continuar? Cualquier dato contenido se perderá”. Se requiere confirmar y escribir el nombre exacto antes de eliminar y crear nuevamente esa base.
- Tras crear la base se aplica `database.sql` en una transacción. Si falla eliminar o crear, no se intenta cargar SQL. Si falla la carga, la nueva base queda vacía; el borrado anterior no puede revertirse.
- El archivo SQL y el cliente `psql` se verifican antes de operaciones sobre la base. No se detienen conexiones activas ni se modifican usuarios o permisos de aplicación automáticamente.

## Estados con contexto

El resumen distingue una comprobación fallida de una que no puede ejecutarse. PostgreSQL muestra `SIN CONFIGURAR · Falta backend/.env` cuando falta el archivo, `SIN CONFIGURAR · Revisa la cadena de conexión` cuando faltan valores necesarios, y `SIN COMPROBAR` si falta `psql` o no se puede leer el archivo. Solo muestra fallo de conexión después de intentarlo con configuración válida. No infiere que una base no existe a partir de un fallo ni muestra credenciales.

API / PostgreSQL muestra `SIN COMPROBAR` si falta configuración o si el backend no responde; solo solicita su endpoint de base cuando el backend responde y hay configuración. Las comprobaciones HTTP indican si falta `curl`. La creación previa de una base no prueba la conexión con el usuario de aplicación del backend.

## Nombres de contenedores

Al crear o repetir la creación desde Recrear se solicita el nombre de cada servicio seleccionado con el valor guardado como predeterminado. Se guardan `TECNM_FRONTEND_CONTAINER_NAME` y `TECNM_BACKEND_CONTAINER_NAME` en el `.env` raíz, junto a los puertos; las credenciales siguen en `backend/.env`. Los nombres predeterminados son `TecNM_LoginControl_Frontend` y `TecNM_LoginControl_Backend`.

Los nombres deben ser válidos para Docker, distintos entre ambos servicios y no estar ocupados por un contenedor ajeno al servicio. Ante un conflicto se solicita otro. Iniciar y consultar estados consumen los nombres registrados en el `.env` raíz y no solicitan nombres. Iniciar arranca el contenedor existente; si aún no existe, ejecuta automáticamente el flujo de creación. Recrear vuelve al flujo completo de creación: prepara configuración y nombres, elimina los contenedores seleccionados y construye contenedores nuevos. Los nombres registrados se ofrecen como predeterminados. Se comprueba que el contenedor anterior se haya eliminado antes de continuar; un fallo de eliminación impide la creación. Cancelar la preparación conserva los contenedores. El estado inspecciona el contenedor por su nombre y distingue sin crear, detenido y en ejecución antes de verificar HTTP. Compose usa los nombres guardados; el proxy conserva el nombre interno del servicio `backend`.

## Confirmación de recreación

La selección de puertos se completa antes de eliminar contenedores; terminar la entrada durante esa selección conserva los contenedores y restaura los nombres y puertos registrados. El puerto ocupado por el propio contenedor que se va a recrear puede seleccionarse y se vuelve a comprobar después de retirarlo, antes de crear el reemplazo. Las conexiones en cierre (TIME_WAIT) del contenedor retirado no cuentan como puerto ocupado; solo un proceso que escuche en el puerto impide crearlo.

Antes de abrir los asistentes o modificar configuración para recrear, el panel muestra los nombres registrados de los contenedores seleccionados y pregunta `¿Estás de acuerdo? [s/N]`. Con ambos servicios muestra los dos nombres. Solo `s` o `S` confirma; cualquier otra respuesta o fin de entrada cancela sin ejecutar asistentes, borrar, crear ni guardar configuración. La selección respeta la lectura de una tecla del panel.

Un contenedor en ejecución con un health que devuelve HTTP 500 se muestra como `ERROR HTTP` con su código; “no responde” se reserva para fallos de conexión o timeout. API / PostgreSQL indica el error de health que impide comprobarla.

## Casos de uso y resultados esperados

Esta tabla resume el comportamiento acordado. Las comprobaciones se realizan sin exponer secretos; los casos de creación y eliminación de datos se ensayan con recursos aislados.

| Caso | Acción | Resultado esperado |
| --- | --- | --- |
| Se abre el panel | Ejecutar `bash control.sh` | Se muestran los estados y las acciones disponibles; las opciones se seleccionan confirmando con Enter. |
| Falta el `.env` raíz | Abrir el panel | Se crea con valores predeterminados o se recuperan los puertos anteriores disponibles. |
| Se consulta el estatus detallado | Elegir `2` | Se muestra el estado detallado y los contenedores del proyecto. |
| Se elige una opción inválida | Ingresar una opción no reconocida | Se informa el error y se puede volver a elegir. |
| Se selecciona un submenú | Elegir iniciar, detener, reiniciar o recrear | Se puede elegir backend, frontend, ambos o volver; con ambos se procesa primero backend. |
| Se inicia un servicio sin `backend/.env` | Elegir iniciar o recrear backend o ambos | Se ofrece el asistente o configurar el archivo por cuenta propia y volver. |
| Ya existe `backend/.env` | Iniciar o recrear por primera vez un servicio | Se ofrece usarlo, crear uno nuevo o cancelar; cancelar conserva el archivo existente. |
| Se completa el asistente | Capturar datos y confirmar | Se guarda `backend/.env` con permisos privados y se comprueba PostgreSQL antes de crear backend. Las credenciales de proveedores pendientes dejan el login no disponible. |
| La conexión previa de backend falla | Intentar crear, iniciar, reiniciar o recrear backend | Se informa el fallo y se detiene la operación antes de retirar o iniciar contenedores. |
| Se elige un nombre de contenedor | Crear o recrear un servicio | Se propone el nombre guardado; uno inválido, duplicado u ocupado por otro contenedor se vuelve a solicitar. |
| Se selecciona un puerto publicado | Crear o recrear un servicio | Se pregunta el puerto del anfitrión, con el guardado como predeterminado; Enter lo acepta y un puerto inválido u ocupado se vuelve a solicitar. |
| Se confirma nombre y puerto | Completar la creación | Las selecciones se guardan en el `.env` raíz y Compose las usa para crear el contenedor. |
| El servicio ya está creado | Elegir iniciar | Se utiliza el nombre guardado y se inicia el contenedor existente sin pedir un nombre nuevo. |
| Se inicia un contenedor inexistente | Elegir iniciar | Se informa que aún no existe y se crea automáticamente con el flujo de creación. |
| Se intenta iniciar un contenedor activo | Elegir iniciar | Se informa que ya está activo. |
| Se solicita recrear | Elegir backend, frontend o ambos | Se muestran los nombres que se eliminarán y se solicita confirmación antes de abrir asistentes o modificar configuración. |
| Se cancela la recreación | Responder distinto de `s`/`S` o terminar la entrada | No se ejecutan asistentes ni se eliminan o crean contenedores. |
| Se confirma la recreación | Confirmar y completar la preparación | Se eliminan los contenedores seleccionados y se crean de nuevo; si la eliminación falla, no se continúa con la creación. |
| Se detienen los servicios | Elegir detener servicios | Se detienen los servicios seleccionados administrados por Compose. |
| Se consultan registros | Elegir ver registros | Se muestran registros en tiempo real; `Ctrl+C` permite volver al panel. |
| Se solicita limpiar contenedores y base | Elegir opción `4` en `Administrar base de datos` y confirmar | Se retiran los contenedores de Compose y se elimina la base sin recrearlos; cancelar no modifica recursos. |
| Se solicita cargar o recrear la base | Elegir opción `2` o `3` en `Administrar base de datos` | Se consulta su existencia en PostgreSQL; las credenciales se usan solo durante la operación. |
| La base destino no existe | Confirmar su creación | Se crea y después se aplica `database.sql`; al cancelar no se modifica. |
| La base destino existe | Confirmar pérdida de datos y escribir su nombre exacto | Se elimina, se crea de nuevo y se carga el SQL; sin ambas confirmaciones no se modifica. |
| Falla la consulta de existencia | Intentar cargar o recrear la base | Se informa el fallo y se detiene la operación sin asumir que la base falta. |
| Falla la carga después de reemplazar la base | Aplicar `database.sql` | Se informa el error; la carga transaccional se revierte, pero el borrado anterior no se recupera. |
| Falta `backend/.env` | Consultar estados | PostgreSQL indica `SIN CONFIGURAR` y explica que falta el archivo; API / PostgreSQL queda `SIN COMPROBAR`. |
| Un contenedor no existe o está detenido | Consultar estados | Se muestra `SIN CREAR` o `DETENIDO` para el nombre registrado, respectivamente. |
| Un contenedor está ejecutándose | Consultar estados | Se verifica su respuesta HTTP; `200` muestra `ACTIVO`, un error HTTP muestra su código y una conexión fallida indica que no responde. |
| Backend aún no responde | Consultar estados | API / PostgreSQL queda `SIN COMPROBAR`; no se infiere que PostgreSQL esté caído. |
| Backend y configuración están disponibles | Consultar API / PostgreSQL | Se solicita `/api/health/database` y se informa si la conexión desde la API funciona. |
| Se sale del panel | Elegir `0` | El panel termina. |

| Un puerto está ocupado en cualquier interfaz del anfitrión | Intentar publicarlo | Se informa el conflicto y se solicita otro, aunque la ocupación no sea en localhost. |
