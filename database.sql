-- Inicialización de LoginControl para una base PostgreSQL nueva.
-- No se reaplica a volúmenes existentes ni sustituye una migración.
BEGIN;

CREATE TABLE user_types (
    id uuid PRIMARY KEY,
    code varchar(32) NOT NULL UNIQUE,
    name varchar(100) NOT NULL,
    CONSTRAINT user_types_code_not_blank CHECK (code ~ '[^[:space:]]'),
    CONSTRAINT user_types_name_not_blank CHECK (name ~ '[^[:space:]]')
);

INSERT INTO user_types (id, code, name) VALUES
    ('00000000-0000-4000-8000-000000000001', 'superadmin', 'Superadministrador'),
    ('00000000-0000-4000-8000-000000000002', 'admin', 'Administrador'),
    ('00000000-0000-4000-8000-000000000003', 'docente', 'Docente'),
    ('00000000-0000-4000-8000-000000000004', 'default', 'Predeterminado');

CREATE TABLE users (
    id uuid PRIMARY KEY,
    user_type_id uuid NOT NULL REFERENCES user_types (id),
    first_names varchar(150) NOT NULL,
    paternal_last_name varchar(100) NOT NULL,
    maternal_last_name varchar(100),
    google_email varchar(254),
    google_subject varchar(255) COLLATE "C",
    microsoft_email varchar(254),
    microsoft_tenant_id uuid,
    microsoft_object_id uuid,
    CONSTRAINT users_first_names_not_blank CHECK (first_names ~ '[^[:space:]]'),
    CONSTRAINT users_paternal_last_name_not_blank CHECK (paternal_last_name ~ '[^[:space:]]'),
    CONSTRAINT users_provider_required CHECK (google_email IS NOT NULL OR microsoft_email IS NOT NULL),
    CONSTRAINT users_google_account_complete CHECK (google_subject IS NULL OR google_email IS NOT NULL),
    CONSTRAINT users_microsoft_account_complete CHECK (
        (microsoft_email IS NULL AND microsoft_tenant_id IS NULL AND microsoft_object_id IS NULL)
        OR (microsoft_email IS NOT NULL AND ((microsoft_tenant_id IS NULL AND microsoft_object_id IS NULL)
            OR (microsoft_tenant_id IS NOT NULL AND microsoft_object_id IS NOT NULL)))
    ),
    CONSTRAINT users_google_email_domain CHECK (
        google_email IS NULL OR google_email ~* '^[^[:space:]@]+@itsmva[.]edu[.]mx$'
    ),
    CONSTRAINT users_microsoft_email_domain CHECK (
        microsoft_email IS NULL OR microsoft_email ~* '^[^[:space:]@]+@monclova[.]tecnm[.]mx$'
    ),
    CONSTRAINT users_google_subject_not_blank CHECK (google_subject IS NULL OR google_subject ~ '[^[:space:]]'),
    CONSTRAINT users_google_subject_unique UNIQUE (google_subject),
    CONSTRAINT users_microsoft_identity_unique UNIQUE (microsoft_tenant_id, microsoft_object_id)
);

CREATE UNIQUE INDEX users_google_email_unique ON users (lower(google_email));
CREATE UNIQUE INDEX users_microsoft_email_unique ON users (lower(microsoft_email));

CREATE TABLE modules (
    id uuid PRIMARY KEY,
    name varchar(150) NOT NULL CHECK (name ~ '[^[:space:]]'),
    entry_url text NOT NULL,
    api_key_hash bytea NOT NULL CHECK (octet_length(api_key_hash) = 32),
    is_active boolean NOT NULL
);
CREATE TABLE user_modules (
    user_id uuid NOT NULL REFERENCES users(id),
    module_id uuid NOT NULL REFERENCES modules(id),
    is_active boolean NOT NULL,
    PRIMARY KEY (user_id, module_id)
);
CREATE INDEX user_modules_module_id_idx ON user_modules (module_id);
CREATE TABLE revoked_sessions (
    id uuid PRIMARY KEY,
    expires_at timestamptz NOT NULL
);
CREATE TABLE auth_tokens (
    id uuid PRIMARY KEY,
    user_id uuid NOT NULL REFERENCES users(id),
    module_id uuid NOT NULL REFERENCES modules(id),
    token_hash bytea NOT NULL UNIQUE CHECK (octet_length(token_hash) = 32),
    created_at timestamptz NOT NULL,
    expires_at timestamptz NOT NULL,
    browser_confirmed boolean NOT NULL DEFAULT false,
    central_session_id uuid,
    central_session_expires_at timestamptz,
    used_at timestamptz,
    CHECK (expires_at > created_at)
);
CREATE INDEX auth_tokens_active_session_idx
    ON auth_tokens (module_id, user_id, central_session_id, central_session_expires_at)
    WHERE browser_confirmed AND used_at IS NOT NULL;
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'tecnm_login_app') THEN
        GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO tecnm_login_app;
        GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO tecnm_login_app;
    END IF;
END $$;
COMMIT;
