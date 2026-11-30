#!/usr/bin/env bash
# Only a newly created private Coolify PostgreSQL database. Never a live DB.
set +x
set -euo pipefail
[[ $(id -u) == 0 && $# == 2 && $2 == --empty-replacement-database ]]
container=$1
[[ $container =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]*$ ]]
docker inspect "$container" --format '{{.State.Running}}' | grep -Fxq true
ports=$(docker port "$container") || { echo "Cannot inspect database port mappings." >&2; exit 1; }
if [[ -n $ports ]]; then
  echo 'Database has a published port; refusing initialization.' >&2; exit 1
fi
read -rp "Type INITIALIZE $container/hookstride: " confirmation </dev/tty
[[ $confirmation == "INITIALIZE $container/hookstride" ]]
docker exec -i -u postgres "$container" psql -X -w -v ON_ERROR_STOP=1 -U postgres -d hookstride <<'SQL'
BEGIN;
DO $guard$
BEGIN
  IF current_database() <> 'hookstride' OR current_setting('server_version_num')::int / 10000 <> 18
     OR EXISTS (SELECT 1 FROM pg_class WHERE relnamespace='public'::regnamespace AND relkind IN ('r','p','S','v','m','f'))
     OR EXISTS (SELECT 1 FROM pg_roles WHERE rolname IN ('hookstride','hookstride_backup'))
     OR EXISTS (SELECT 1 FROM pg_proc WHERE pronamespace='public'::regnamespace)
     OR EXISTS (SELECT 1 FROM pg_type WHERE typnamespace='public'::regnamespace)
  THEN RAISE EXCEPTION 'Expected fresh PostgreSQL 18 database and absent roles'; END IF;
END
$guard$;
CREATE ROLE hookstride NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
CREATE ROLE hookstride_backup NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION BYPASSRLS;
ALTER DATABASE hookstride OWNER TO hookstride;
REVOKE CREATE, CONNECT, TEMPORARY ON DATABASE hookstride FROM PUBLIC;
GRANT CONNECT ON DATABASE hookstride TO hookstride_backup;
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO hookstride_backup;
ALTER DEFAULT PRIVILEGES FOR ROLE hookstride IN SCHEMA public GRANT SELECT ON TABLES TO hookstride_backup;
ALTER DEFAULT PRIVILEGES FOR ROLE hookstride IN SCHEMA public GRANT SELECT ON SEQUENCES TO hookstride_backup;
COMMIT;
SQL
# psql's password command avoids literal plaintext passwords in command history.
echo 'Set new application password privately:'
docker exec -it -u postgres "$container" psql -X -w -v ON_ERROR_STOP=1 -U postgres -d hookstride -c '\password hookstride'
echo 'Set new backup password privately:'
docker exec -it -u postgres "$container" psql -X -w -v ON_ERROR_STOP=1 -U postgres -d hookstride -c '\password hookstride_backup'
docker exec -i -u postgres "$container" psql -X -w -v ON_ERROR_STOP=1 -U postgres -d hookstride <<'SQL'
BEGIN;
DO $guard$
BEGIN
  IF (SELECT count(*) FROM pg_authid WHERE rolname IN ('hookstride','hookstride_backup')
      AND rolpassword LIKE 'SCRAM-SHA-256$%') <> 2 THEN
    RAISE EXCEPTION 'Both roles require SCRAM passwords';
  END IF;
END
$guard$;
ALTER ROLE hookstride LOGIN;
ALTER ROLE hookstride_backup LOGIN;
COMMIT;
SQL
echo 'Roles initialized. Restore as hookstride, apply roles.sql and run verify-permissions.sql before enabling writers.'
