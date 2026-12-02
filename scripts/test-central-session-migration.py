#!/usr/bin/env python3
"""Verifica la migración aditiva sin iniciar servicios ni tocar bases reales."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parent.parent
schema = (root / 'database.sql').read_text()
migration = (root / 'docs/database/migrations/20261204_central_session_revocation.sql').read_text()
index_migration = (root / 'docs/database/migrations/20261205_session_validation_index.sql').read_text()
index_definition = '''CREATE INDEX auth_tokens_active_session_idx
    ON auth_tokens (module_id, user_id, central_session_id, central_session_expires_at)
    WHERE browser_confirmed AND used_at IS NOT NULL;
'''
legacy = schema.replace('CREATE TABLE revoked_sessions (\n    id uuid PRIMARY KEY,\n    expires_at timestamptz NOT NULL\n);\n', '')
legacy = legacy.replace('    central_session_id uuid,\n    central_session_expires_at timestamptz,\n', '')
legacy = legacy.replace(index_definition, '')
checks = '''
DO $$ BEGIN
 IF NOT EXISTS (SELECT FROM information_schema.columns WHERE table_name = 'auth_tokens' AND column_name = 'central_session_id')
 OR NOT EXISTS (SELECT FROM information_schema.columns WHERE table_name = 'auth_tokens' AND column_name = 'central_session_expires_at')
 OR NOT EXISTS (SELECT FROM information_schema.tables WHERE table_name = 'revoked_sessions')
 OR NOT EXISTS (SELECT FROM pg_indexes WHERE schemaname = 'public' AND indexname = 'auth_tokens_active_session_idx') THEN RAISE EXCEPTION 'Migración incompleta'; END IF;
END $$;
SET enable_seqscan = off;
EXPLAIN SELECT 1 FROM auth_tokens WHERE module_id = '00000000-0000-0000-0000-000000000001' AND user_id = '00000000-0000-0000-0000-000000000002' AND central_session_id = '00000000-0000-0000-0000-000000000003' AND central_session_expires_at = '2030-01-01Z' AND browser_confirmed AND used_at IS NOT NULL;
'''
with tempfile.TemporaryDirectory(prefix='login-session-pg-') as directory:
    data = str(Path(directory) / 'data')
    subprocess.run(['initdb', '-D', data, '-A', 'trust', '--no-instructions'], check=True, capture_output=True, text=True)
    sql = '\n'.join(line for line in (legacy + migration + migration + index_migration + index_migration + checks).splitlines() if line.strip()) + '\n\n'
    result = subprocess.run(['postgres', '--single', '-D', data, '-j', 'postgres'], input=sql, capture_output=True, text=True)
    output = result.stdout + result.stderr
    if result.returncode or 'ERROR:' in output or 'FATAL:' in output:
        raise SystemExit(output)
    if 'auth_tokens_active_session_idx' not in output:
        raise SystemExit('El plan no utiliza el índice de validación de sesión.\n' + output)
    fresh_data = str(Path(directory) / 'fresh')
    subprocess.run(['initdb', '-D', fresh_data, '-A', 'trust', '--no-instructions'], check=True, capture_output=True, text=True)
    fresh_sql = '\n'.join(line for line in (schema + index_migration + checks).splitlines() if line.strip()) + '\n\n'
    fresh = subprocess.run(['postgres', '--single', '-D', fresh_data, '-j', 'postgres'], input=fresh_sql, capture_output=True, text=True)
    fresh_output = fresh.stdout + fresh.stderr
    if fresh.returncode or 'ERROR:' in fresh_output or 'FATAL:' in fresh_output or 'auth_tokens_active_session_idx' not in fresh_output:
        raise SystemExit('El esquema nuevo no incluye el índice esperado.\n' + fresh_output)
print('OK: migraciones idempotentes y plan de consulta de sesión en PostgreSQL aislado.')
