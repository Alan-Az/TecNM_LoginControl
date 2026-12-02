-- Migración aditiva: ejecutar explícitamente tras respaldo y antes del backend nuevo.
BEGIN;
CREATE TABLE IF NOT EXISTS revoked_sessions (
    id uuid PRIMARY KEY,
    expires_at timestamptz NOT NULL
);
ALTER TABLE auth_tokens ADD COLUMN IF NOT EXISTS central_session_id uuid;
ALTER TABLE auth_tokens ADD COLUMN IF NOT EXISTS central_session_expires_at timestamptz;
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'tecnm_login_app') THEN
        GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO tecnm_login_app;
        GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO tecnm_login_app;
    END IF;
END $$;
COMMIT;
