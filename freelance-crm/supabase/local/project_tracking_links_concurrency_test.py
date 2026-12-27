#!/usr/bin/env python3
"""Concurrent tracking-link lifecycle checks on the disposable database.

Does not print raw tokens, hashes, or credentials. Cleans up only the fixtures
it creates.
"""
from __future__ import annotations

import subprocess
import threading
import uuid

CONTAINER = "supabase_db_freelance-crm-local"
DB = "freelance_crm_concurrency_test"


def psql(sql: str) -> str:
    result = subprocess.run(
        [
            "docker", "exec", "-i", CONTAINER, "psql", "-U", "postgres", "-d", DB,
            "-v", "ON_ERROR_STOP=1", "-qAt",
        ],
        input=sql,
        text=True,
        capture_output=True,
        check=False,
    )
    if result.returncode != 0:
        raise RuntimeError(result.stderr.strip() or "psql failed")
    lines = [
        line for line in result.stdout.splitlines()
        if line and not line.startswith(("INSERT ", "UPDATE ", "DELETE ", "BEGIN", "COMMIT"))
    ]
    return "\n".join(lines)


def authenticate_sql(actor: str, body: str) -> str:
    return f"""
begin;
select set_config('request.jwt.claims', '{{"sub":"{actor}","role":"authenticated"}}', true);
select set_config('request.jwt.claim.sub', '{actor}', true);
select set_config('request.jwt.claim.role', 'authenticated', true);
set local role authenticated;
{body}
commit;
"""


def main() -> int:
    marker = "phase13b2c-" + uuid.uuid4().hex[:8]
    admin_a = str(uuid.uuid4())
    admin_b = str(uuid.uuid4())
    results = []

    setup = f"""
begin;
insert into auth.users (
  instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
  confirmation_token, email_change, email_change_token_new, recovery_token
) values
  ('00000000-0000-0000-0000-000000000000', '{admin_a}', 'authenticated', 'authenticated',
   '{marker}-a@example.invalid', 'synthetic-phase13b2-not-a-credential', timezone('utc', now()),
   '{{"provider":"email","providers":["email"]}}'::jsonb, '{{}}'::jsonb, timezone('utc', now()), timezone('utc', now()),
   '', '', '', ''),
  ('00000000-0000-0000-0000-000000000000', '{admin_b}', 'authenticated', 'authenticated',
   '{marker}-b@example.invalid', 'synthetic-phase13b2-not-a-credential', timezone('utc', now()),
   '{{"provider":"email","providers":["email"]}}'::jsonb, '{{}}'::jsonb, timezone('utc', now()), timezone('utc', now()),
   '', '', '', '');
insert into public.profiles (id, email, full_name, role, status) values
  ('{admin_a}', '{marker}-a@example.invalid', 'Phase 13B2 A', 'admin', 'active'),
  ('{admin_b}', '{marker}-b@example.invalid', 'Phase 13B2 B', 'admin', 'active')
on conflict (id) do nothing;
update public.profiles set role = 'admin', status = 'active'
where id in ('{admin_a}', '{admin_b}')
  and (role is distinct from 'admin' or status is distinct from 'active');
insert into public.leads (name, email, status) values ('{marker}-lead', '{marker}-lead@example.invalid', 'new');
insert into public.projects (lead_id, name, budget, status)
select id, '{marker}-project', 1000, 'pending' from public.leads where name = '{marker}-lead';
commit;
"""
    psql(setup)
    project_id = psql(f"select id from public.projects where name = '{marker}-project';")
    psql(authenticate_sql(admin_a, f"""
select public.admin_save_project_public_profile({project_id}, 'Concurrent Public', 'planning', false, false);
select public.admin_set_project_public_sharing({project_id}, true);
"""))

    outcomes = []

    def generate(actor: str) -> None:
        try:
            psql(authenticate_sql(actor, f"select link_id from public.admin_generate_project_tracking_link({project_id}, 30, null);"))
            outcomes.append("ok")
        except RuntimeError:
            outcomes.append("denied")

    threads = [threading.Thread(target=generate, args=(admin_a,)), threading.Thread(target=generate, args=(admin_b,))]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join()

    usable = psql(
        f"select count(*) from public.project_tracking_links where project_id = {project_id} and revoked_at is null;"
    )
    results.append(("concurrent_generate", outcomes.count("ok") == 1 and usable == "1"))

    rotate_outcomes = []

    def rotate(actor: str) -> None:
        try:
            current_id = psql(f"select id from public.project_tracking_links where project_id = {project_id} and revoked_at is null;")
            psql(authenticate_sql(actor, f"select link_id from public.admin_rotate_project_tracking_link({project_id}, '{current_id}', 30, null);"))
            rotate_outcomes.append("ok")
        except RuntimeError:
            rotate_outcomes.append("denied")

    threads = [threading.Thread(target=rotate, args=(admin_a,)), threading.Thread(target=rotate, args=(admin_b,))]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join()
    usable = psql(
        f"select count(*) from public.project_tracking_links where project_id = {project_id} and revoked_at is null;"
    )
    unrevoked = psql(
        f"select count(*) from public.project_tracking_links where project_id = {project_id} and revoked_at is null;"
    )
    results.append(("concurrent_rotate", rotate_outcomes.count("ok") >= 1 and unrevoked == "1" and usable == "1"))

    def revoke() -> None:
        try:
            current_id = psql(f"select id from public.project_tracking_links where project_id = {project_id} and revoked_at is null;")
            psql(authenticate_sql(admin_a, f"select public.admin_revoke_project_tracking_link({project_id}, '{current_id}');"))
            rotate_outcomes.append("revoke-ok")
        except RuntimeError:
            rotate_outcomes.append("revoke-denied")

    def rotate_once() -> None:
        try:
            current_id = psql(f"select id from public.project_tracking_links where project_id = {project_id} and revoked_at is null;")
            psql(authenticate_sql(admin_b, f"select link_id from public.admin_rotate_project_tracking_link({project_id}, '{current_id}', 15, null);"))
            rotate_outcomes.append("rotate-ok")
        except RuntimeError:
            rotate_outcomes.append("rotate-denied")

    threads = [threading.Thread(target=revoke), threading.Thread(target=rotate_once)]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join()
    unrevoked = psql(
        f"select count(*) from public.project_tracking_links where project_id = {project_id} and revoked_at is null;"
    )
    results.append(("rotate_revoke_race", unrevoked in ("0", "1")))

    hashes = psql(
        f"select count(*) = count(distinct token_hash) from public.project_tracking_links where project_id = {project_id};"
    )
    results.append(("unique_hashes", hashes == "t"))

    failed = [name for name, passed in results if not passed]
    for name, passed in results:
        print(f"{name}: {'PASS' if passed else 'FAIL'}")

    psql(f"""
begin;
delete from public.project_tracking_links where project_id = {project_id};
delete from public.project_public_profiles where project_id = {project_id};
delete from public.projects where id = {project_id};
delete from public.leads where name = '{marker}-lead';
delete from public.account_lifecycle_audit where target_user_id in ('{admin_a}', '{admin_b}');
delete from public.profiles where id in ('{admin_a}', '{admin_b}');
delete from auth.users where id in ('{admin_a}', '{admin_b}');
commit;
""")

    if failed:
        print("CONCURRENCY FAILED")
        return 1
    print("CONCURRENCY PASSED")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
