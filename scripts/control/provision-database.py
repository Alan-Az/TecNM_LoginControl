#!/usr/bin/env python3
"""Prepara una base nueva de LoginControl sin modificar bases existentes."""
import getpass
import json
import os
from pathlib import Path
import re
import secrets
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
DB = 'tecnm_logincontrol'
ROLE = 'tecnm_login_app'


def main():
    if not shutil.which('psql'):
        print('Falta el cliente psql.')
        return 1
    path = ROOT / 'backend/.env'
    if not path.is_file():
        print('Falta backend/.env; créalo primero con el asistente del panel.')
        return 1
    host = input('Servidor PostgreSQL [localhost]: ').strip() or 'localhost'
    port = input('Puerto PostgreSQL [5432]: ').strip() or '5432'
    if not port.isascii() or not port.isdecimal() or not 1 <= int(port) <= 65535:
        print('Puerto no válido.')
        return 1
    admin = input('Usuario administrador de PostgreSQL: ').strip()
    if not admin:
        print('Se requiere un usuario administrador.')
        return 1
    password = getpass.getpass('Contraseña del administrador: ')
    env = dict(os.environ, PGHOST=host, PGPORT=port, PGUSER=admin,
               PGPASSWORD=password, PGCONNECT_TIMEOUT='5')

    def psql(database, sql=None, file=None, env_override=None):
        args = ['psql', '-X', '-w', '-v', 'ON_ERROR_STOP=1', '-d', database]
        if file:
            args += ['--single-transaction', '-f', str(file)]
        else:
            args += ['-At']
        return subprocess.run(args, input=sql, text=True, capture_output=True,
                              env=env_override or env, check=True).stdout.strip()

    try:
        existing = psql('postgres', f"SELECT (EXISTS (SELECT FROM pg_database WHERE datname = '{DB}'))::int || ',' || (EXISTS (SELECT FROM pg_roles WHERE rolname = '{ROLE}'))::int;")
        if existing not in ('0,0', '0,1'):
            print(f'La base {DB} ya existe o PostgreSQL devolvió un estado inesperado. No se modificó ningún recurso.')
            return 1
        reuse_role = existing == '0,1'
        if reuse_role:
            connection = next((line.split('=', 1)[1].strip() for line in path.read_text().splitlines()
                               if line.strip().startswith('ConnectionStrings__DefaultConnection=')), '')
            try:
                connection = json.loads(connection).replace('$$', '$') if connection.startswith('"') else connection.strip("'")
            except ValueError:
                print('No se pudo leer la conexión de backend/.env. No se modificó ningún recurso.')
                return 1
            parts = {m.group(1).strip().lower(): (m.group(2).replace('""', '"') if m.group(2) is not None else m.group(3).strip())
                     for m in re.finditer(r'(?:^|;)\s*([^=;]+)=\s*(?:"((?:[^"]|"")*)"|([^;]*))\s*(?=;|$)', connection)}
            if parts.get('username', parts.get('user id')) != ROLE or not parts.get('password'):
                print(f'backend/.env no contiene la contraseña de {ROLE}. No se modificó ningún recurso.')
                return 1
            app_password = parts['password']
            app_env = dict(env, PGUSER=ROLE, PGPASSWORD=app_password)
            psql('postgres', 'SELECT 1;', env_override=app_env)
            print(f'Se reutilizará el usuario existente {ROLE}, sin cambiar su contraseña.')
        else:
            app_password = secrets.token_urlsafe(32)
        print(f'Se creará la base {DB} en {host}:{port}.')
        if input('¿Continuar? [s/N]: ').strip().lower() != 's':
            print('Operación cancelada.')
            return 2
        if not reuse_role:
            psql('postgres', f"CREATE ROLE {ROLE} LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION PASSWORD '{app_password}';")
        psql('postgres', f'CREATE DATABASE {DB} OWNER {ROLE};')
        psql('postgres', f'REVOKE CONNECT ON DATABASE {DB} FROM PUBLIC;')
        app_env = dict(env, PGUSER=ROLE, PGPASSWORD=app_password)
        psql(DB, file=ROOT / 'database.sql', env_override=app_env)
        docker_host = 'host.docker.internal' if host.lower() in ('localhost', '127.0.0.1', '::1') else host
        quote = lambda value: '"' + value.replace('"', '""') + '"'
        connection = ';'.join(f'{key}={quote(value)}' for key, value in
                              [('Host', docker_host), ('Port', port), ('Database', DB),
                               ('Username', ROLE), ('Password', app_password)])
        lines = path.read_text().splitlines(keepends=True)
        lines = [line for line in lines if not line.strip().startswith('ConnectionStrings__DefaultConnection=')]
        if lines and not lines[-1].endswith('\n'):
            lines[-1] += '\n'
        lines.append('ConnectionStrings__DefaultConnection=' + json.dumps(connection.replace('$', '$$')) + '\n')
        with tempfile.NamedTemporaryFile('w', dir=path.parent, delete=False) as output:
            temp = Path(output.name)
            try:
                os.fchmod(output.fileno(), 0o600)
                output.writelines(lines)
            except BaseException:
                temp.unlink(missing_ok=True)
                raise
        try:
            os.replace(temp, path)
        finally:
            temp.unlink(missing_ok=True)
        print(f'Base {DB} inicializada y backend/.env actualizado para {ROLE}.')
        return 0
    except (OSError, subprocess.SubprocessError) as exc:
        print(f'No se completó la preparación: {exc}. Pueden quedar el rol o la base parcialmente creados; backend/.env no se actualizó.')
        return 1


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (EOFError, KeyboardInterrupt):
        print('\nOperación interrumpida. Revisa si quedaron recursos parcialmente creados.')
        raise SystemExit(2)
