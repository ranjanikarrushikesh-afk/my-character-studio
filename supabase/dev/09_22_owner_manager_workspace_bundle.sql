-- RETIRED: do not run against the current Parlour-Saathi-Dev database.
-- Migrations 09 and 22 were already applied through 09_22_owner_manager_workspace.sql.
-- For the already-applied database, use only 24_manager_private_notes_redaction.sql
-- to apply the reviewed Manager privacy correction.
select 'Retired bundle. Do not rerun migrations 09 or 22.' as instruction;
