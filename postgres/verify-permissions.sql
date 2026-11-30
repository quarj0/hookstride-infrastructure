-- Connect as the PostgreSQL administrator to the recovered hookstride DB.
-- No changes; reject unexpected privileges instead of printing customer data.
BEGIN READ ONLY;
DO $audit$
DECLARE
  tables int;
  seqs int;
BEGIN
  IF current_database() <> 'hookstride' THEN RAISE EXCEPTION 'Wrong database'; END IF;
  IF (SELECT count(*) FROM pg_roles WHERE rolname IN ('hookstride','hookstride_backup')
      AND rolcanlogin AND NOT rolsuper AND NOT rolcreatedb AND NOT rolcreaterole
      AND NOT rolreplication AND rolbypassrls = (rolname='hookstride_backup')) <> 2
  THEN RAISE EXCEPTION 'Unexpected login privileges'; END IF;
  IF EXISTS (SELECT 1 FROM pg_auth_members m JOIN pg_roles r ON r.oid=m.member
             WHERE r.rolname='hookstride_backup')
     OR has_database_privilege('hookstride_backup', current_database(), 'CREATE')
     OR has_database_privilege('hookstride_backup', current_database(), 'TEMP')
     OR has_schema_privilege('hookstride_backup', 'public', 'CREATE')
  THEN RAISE EXCEPTION 'Backup role has extra privileges'; END IF;
  SELECT count(*) INTO tables FROM pg_class WHERE relnamespace='public'::regnamespace AND relkind IN ('r','p');
  SELECT count(*) INTO seqs FROM pg_class WHERE relnamespace='public'::regnamespace AND relkind='S';
  IF tables = 0 OR EXISTS (
    SELECT 1 FROM pg_class WHERE relnamespace='public'::regnamespace AND relkind IN ('r','p')
      AND (NOT has_table_privilege('hookstride_backup', oid, 'SELECT')
      OR has_table_privilege('hookstride_backup', oid, 'INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER,REFERENCES')
      OR relowner=(SELECT oid FROM pg_roles WHERE rolname='hookstride_backup'))
  ) OR EXISTS (
    SELECT 1 FROM pg_class WHERE relnamespace='public'::regnamespace AND relkind='S'
      AND (NOT has_sequence_privilege('hookstride_backup', oid, 'SELECT')
      OR has_sequence_privilege('hookstride_backup', oid, 'USAGE,UPDATE'))
  ) OR EXISTS (
    SELECT 1 FROM pg_proc WHERE pronamespace='public'::regnamespace AND prosecdef
      AND has_function_privilege('hookstride_backup', oid, 'EXECUTE')
  ) THEN RAISE EXCEPTION 'Backup access verification failed'; END IF;
  RAISE NOTICE 'Backup role verified: % tables, % sequences; no effective write access', tables, seqs;
END
$audit$;
ROLLBACK;
