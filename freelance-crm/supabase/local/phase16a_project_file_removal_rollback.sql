-- Rollback for Phase 16A project file removal.
-- Drops only the delete policy. Existing files and the private bucket stay.
-- Demonstrate rollback only on freelance_crm_concurrency_test.

begin;

drop policy if exists project_files_delete on storage.objects;

commit;
