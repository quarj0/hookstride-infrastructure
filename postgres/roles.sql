-- Fresh isolated database only. Run as database administrator after creating
-- hookstride and hookstride_backup login roles with independently supplied passwords.
-- Run while connected to hookstride, after restoring objects as the app owner.
-- Do not run blindly against an existing production database.
BEGIN;
ALTER ROLE hookstride NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
ALTER ROLE hookstride_backup NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION BYPASSRLS;
REVOKE CREATE, TEMPORARY ON DATABASE hookstride FROM PUBLIC, hookstride_backup;
REVOKE CREATE ON SCHEMA public FROM PUBLIC, hookstride_backup;
GRANT CONNECT ON DATABASE hookstride TO hookstride, hookstride_backup;
GRANT USAGE, CREATE ON SCHEMA public TO hookstride;
GRANT USAGE ON SCHEMA public TO hookstride_backup;
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM hookstride_backup;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM hookstride_backup;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO hookstride_backup;
GRANT SELECT ON ALL SEQUENCES IN SCHEMA public TO hookstride_backup;
ALTER DEFAULT PRIVILEGES FOR ROLE hookstride IN SCHEMA public GRANT SELECT ON TABLES TO hookstride_backup;
ALTER DEFAULT PRIVILEGES FOR ROLE hookstride IN SCHEMA public GRANT SELECT ON SEQUENCES TO hookstride_backup;
COMMIT;
