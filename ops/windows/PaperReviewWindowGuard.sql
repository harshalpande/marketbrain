BEGIN;
SET LOCAL search_path=pg_catalog;
DO $guard$
BEGIN
 IF current_database()<>'marketbrain' OR (SELECT oid FROM pg_database WHERE datname=current_database())<>16389
 OR (SELECT system_identifier FROM pg_control_system())<>7679149914381758260
 OR host(inet_client_addr()) IS DISTINCT FROM '127.0.0.1'
 OR upper(encode(sha256(pg_read_binary_file(current_setting('hba_file'),0,1048577)),'hex'))<>'0549C3EB132F089B85D95984B7883335814386EC4F7D5F9D0B896FC336401815'
 OR EXISTS(SELECT FROM pg_hba_file_rules WHERE error IS NOT NULL)
 THEN RAISE EXCEPTION 'Target drift'; END IF;
 IF NOT pg_try_advisory_xact_lock(1987654321,14) OR NOT pg_try_advisory_xact_lock(1987654321,15)
 THEN RAISE EXCEPTION 'Concurrent credential operation'; END IF;
 IF (SELECT count(*) FROM pg_authid WHERE rolname IN ('marketbrain-paper-publisher','marketbrain_paper_review_writer','marketbrain-paper-publisher-helper','marketbrain_paper_review_helper')
 AND NOT (rolcanlogin OR rolsuper OR rolcreatedb OR rolcreaterole OR rolinherit OR rolreplication OR rolbypassrls)
 AND CASE WHEN rolname IN ('marketbrain-paper-publisher','marketbrain_paper_review_writer') THEN
 coalesce(rolpassword LIKE 'SCRAM-SHA-256$%',false) AND (rolvaliduntil IS NULL OR rolvaliduntil='infinity'::timestamptz)
 ELSE rolpassword IS NULL END)<>4
 OR EXISTS(SELECT FROM pg_stat_activity WHERE usename IN ('marketbrain-paper-publisher','marketbrain_paper_review_writer'))
 THEN RAISE EXCEPTION 'Credential baseline drift'; END IF;
END $guard$;
