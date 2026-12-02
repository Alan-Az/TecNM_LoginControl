#!/usr/bin/env bash
set -u
ROOT=$(cd "$(dirname "$0")" && pwd)
cd "$ROOT"
source scripts/control/common.sh
source scripts/control/ui.sh

manage_services() {
  local mode=$1 service
  if [[ $mode == start ]]; then
    for service in "${services[@]}"; do
      bash scripts/control/start.sh "$service" || return
    done
    return 0
  fi
  local -a previous_names=() previous_settings=("$TECNM_FRONTEND_PORT" "$TECNM_BACKEND_PORT" "$TECNM_FRONTEND_CONTAINER_NAME" "$TECNM_BACKEND_CONTAINER_NAME")
  for service in "${services[@]}"; do
    case $service in
      frontend) previous_names+=("$TECNM_FRONTEND_CONTAINER_NAME");;
      backend) previous_names+=("$TECNM_BACKEND_CONTAINER_NAME");;
    esac
  done
  if [[ $mode == recreate ]]; then
    local confirm name
    printf '\n'
    for name in "${previous_names[@]}"; do
      printf '  %sSe eliminará el contenedor "%s" para crearlo de nuevo.%s\n' "$warning" "$name" "$reset"
    done
    read_key '¿Estás de acuerdo? [s/N]:' confirm || return 2
    [[ $confirm == s || $confirm == S ]] || return 2
  fi
  bash scripts/control/prepare-services.sh "${services[@]}" || return
  bash scripts/control/configure-containers.sh "${services[@]}" || return
  load_settings || return
  if [[ $mode == recreate ]]; then
    local index=0
    for service in "${services[@]}"; do
      if bash scripts/control/configure-port.sh "$service" --recreate "${previous_names[index]}"; then
        :
      else
        local result=$?
        TECNM_FRONTEND_PORT=${previous_settings[0]} TECNM_BACKEND_PORT=${previous_settings[1]}
        TECNM_FRONTEND_CONTAINER_NAME=${previous_settings[2]} TECNM_BACKEND_CONTAINER_NAME=${previous_settings[3]}
        save_settings || return 1
        return "$result"
      fi
      ((index+=1))
    done
    load_settings || return
    printf '\n  Eliminando contenedores para volver a crearlos: %s\n' "${services[*]}"
    "${COMPOSE[@]}" rm -sf "${services[@]}" || return
    # El nombre registrado también puede existir sin etiquetas de este Compose.
    for service in "${services[@]}"; do
      case $service in
        frontend) previous_names+=("$TECNM_FRONTEND_CONTAINER_NAME");;
        backend) previous_names+=("$TECNM_BACKEND_CONTAINER_NAME");;
      esac
    done
    for name in "${previous_names[@]}"; do
      if docker inspect -f '{{.Id}}' "$name" >/dev/null 2>&1; then
        docker rm -f "$name" || return
        if docker inspect -f '{{.Id}}' "$name" >/dev/null 2>&1; then
          printf 'No se eliminó el contenedor "%s"; se detuvo la recreación.\n' "$name" >&2
          return 1
        fi
      fi
    done
  fi
  for service in "${services[@]}"; do
    if [[ $mode == recreate ]]; then
      bash scripts/control/create.sh "$service" --ports-prepared || return
    else
      bash scripts/control/create.sh "$service" --prepared || return
    fi
    load_settings || return 1
  done
}

run_action() {
  local result
  "$@"
  result=$?
  if (( result == 0 )); then
    printf '\n  %sAcción finalizada.%s\n' "$success" "$reset"
  elif (( result == 2 )); then
    printf '\n  Operación cancelada. Puedes volver a intentarlo más tarde.\n'
  else
    printf '\n  %sLa acción no se completó (código %s). Revisa el mensaje anterior.%s\n' "$danger" "$result" "$reset"
  fi
  pause_panel
}

select_scope() {
  local option
  printf '\n  ¿Qué servicios deseas %s?\n' "$1"
  printf '  1) Backend\n  2) Frontend\n  3) Ambos\n  0) Volver\n'
  read -r -p '  👉 Opción: ' option || return 1
  case "$option" in
    1) services=(backend);;
    2) services=(frontend);;
    3) services=(backend frontend);;
    0) return 1;;
    *) printf '  Opción no válida.\n'; return 1;;
  esac
}

service_action() {
  local action=$1 service name
  select_scope "$action" || return 2
  case "$action" in
    iniciar)
      docker info >/dev/null 2>&1 || { echo 'Docker no está disponible.' >&2; return 1; }
      local -a selected=("${services[@]}")
      for service in "${selected[@]}"; do
        case "$service" in
          backend) name=$TECNM_BACKEND_CONTAINER_NAME;;
          frontend) name=$TECNM_FRONTEND_CONTAINER_NAME;;
        esac
        if ! docker inspect -f '{{.Id}}' "$name" >/dev/null 2>&1; then
          printf '\n  Se creará el servicio %s porque aún no existe.\n' "$service"
          services=("$service")
          manage_services create || return $?
        else
          services=("$service")
          manage_services start || return $?
        fi
      done
      services=("${selected[@]}");;
    detener) "${COMPOSE[@]}" stop "${services[@]}";;
    reiniciar)
      for service in "${services[@]}"; do
        if [[ $service == backend ]]; then
          bash scripts/control/prepare-services.sh --existing backend || return $?
        fi
      done
      "${COMPOSE[@]}" restart "${services[@]}";;
    recrear) manage_services recreate;;
  esac
}

database_menu() {
  printf '\n  🗄️  Administración de PostgreSQL\n'
  printf '  1) Preparar base nueva y usuario exclusivo\n'
  printf '  2) Cargar database.sql (puede reemplazar datos)\n'
  printf '  3) Recrear base de datos (elimina datos)\n'
  printf '  4) Limpiar contenedores y base (elimina datos)\n'
  printf '  5) Aplicar migraciones pendientes (sin borrar datos)\n'
  printf '  0) Volver\n'
  read -r -p '  👉 Opción: ' db_option || return 2
  case "$db_option" in
    1)
      printf '\n  Necesitas un administrador PostgreSQL ya existente con permisos para crear bases y roles.\n'
      printf '  tecnm_login_app es el usuario de aplicación nuevo, no el administrador.\n'
      python3 scripts/control/provision-database.py;;
    2) bash scripts/control/database.sh load;;
    3) bash scripts/control/database.sh recreate;;
    4) bash scripts/control/cleanup.sh;;
    5) bash scripts/control/database.sh migrate;;
    *) return 2;;
  esac
}

show_status() {
  printf '\n  📊 Estado detallado de LoginControl\n\n'
  bash scripts/control/status.sh
  if docker info >/dev/null 2>&1; then
    printf '\n  🐳 Contenedores del proyecto\n'
    "${COMPOSE[@]}" ps || return $?
  fi
}

if [[ ${1:-} == status ]]; then
  show_status
  exit $?
fi

while true; do
  heading '🏛️  TecNM Campus Monclova — Panel de Control (LoginControl)'
  printf '  %sEstado de los servicios%s\n' "$bold" "$reset"
  bash scripts/control/status.sh
  separator
  printf '\n  %sSelecciona una acción:%s\n' "$bold" "$reset"
  printf '  1) 🚀 Iniciar / levantar servicios\n'
  printf '  2) 📊 Ver estatus detallado\n'
  printf '  3) 🛑 Detener servicios\n'
  printf '  4) 🔄 Reiniciar servicios\n'
  printf '  5) 🔨 Recrear servicios\n'
  printf '  6) 🗄️  Administrar base de datos\n'
  printf '  7) 📋 Ver registros\n'
  printf '  0) 👋 Salir\n\n'
  read -r -p '  👉 Opción: ' option || exit 0
  case "$option" in
    1) run_action service_action iniciar;;
    2) run_action show_status;;
    3) run_action service_action detener;;
    4) run_action service_action reiniciar;;
    5) run_action service_action recrear;;
    6) run_action database_menu;;
    7)
      printf '\n  Registros en vivo · Ctrl+C para volver al panel.\n\n'
      trap ':' INT
      "${COMPOSE[@]}" logs --tail=100 -f
      trap - INT
      pause_panel;;
    0) printf '\n  Hasta luego.\n'; exit 0;;
    *) printf '\n  %sOpción no válida.%s\n' "$warning" "$reset"; pause_panel;;
  esac
  load_settings || exit 1
done
