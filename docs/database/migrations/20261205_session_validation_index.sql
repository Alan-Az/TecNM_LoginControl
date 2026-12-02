-- Ejecutar explícitamente después de la migración de sesión central y un respaldo.
-- CREATE INDEX puede bloquear escrituras mientras se construye; programar mantenimiento.
BEGIN;
CREATE INDEX IF NOT EXISTS auth_tokens_active_session_idx
    ON auth_tokens (module_id, user_id, central_session_id, central_session_expires_at)
    WHERE browser_confirmed AND used_at IS NOT NULL;
COMMIT;
