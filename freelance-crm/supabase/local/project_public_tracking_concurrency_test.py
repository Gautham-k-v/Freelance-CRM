#!/usr/bin/env python3
"""Additional Phase 13B concurrency checks on the disposable database.

Does not print raw tokens, hashes, or credentials.
"""
from __future__ import annotations

import subprocess
import threading
import uuid

CONTAINER = "supabase_db_freelance-crm-local"
DB = "freelance_crm_concurrency_test"


def psql(sql: str) -> str:
    result = subprocess.run(
        ["docker", "exec", "-i", CONTAINER, "psql", "-U", "postgres", "-d", DB, "-v", "ON_ERROR_STOP=1", "-qAt"],
        input=sql, text=True, capture_output=True, check=False,
    )
    if result.returncode != 0:
        raise RuntimeError(result.stderr.strip() or "psql failed")
    return "\n".join(
        line for line in result.stdout.splitlines()
        if line and not line.startswith(("INSERT ", "UPDATE ", "DELETE ", "BEGIN", "COMMIT"))
    )


def auth(actor: str, body: str) -> str:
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
    marker = "phase13b5c-" + uuid.uuid4().hex[:8]
    admin = str(uuid.uuid4())
    results = []
    psql(f"""
begin;
insert into auth.users (
  instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
  confirmation_token, email_change, email_change_token_new, recovery_token
) values (
  '00000000-0000-0000-0000-000000000000', '{admin}', 'authenticated', 'authenticated',
  '{marker}@example.invalid', 'synthetic-phase13b5-not-a-credential', timezone('utc', now()),
  '{{"provider":"email","providers":["email"]}}'::jsonb, '{{}}'::jsonb, timezone('utc', now()), timezone('utc', now()),
  '', '', '', ''
);
insert into public.profiles (id, email, full_name, role, status)
values ('{admin}', '{marker}@example.invalid', 'Phase 13B5', 'admin', 'active')
on conflict (id) do nothing;
update public.profiles set role='admin', status='active' where id='{admin}' and (role is distinct from 'admin' or status is distinct from 'active');
insert into public.leads (name, email, status) values ('{marker}-lead', '{marker}-lead@example.invalid', 'new');
insert into public.projects (lead_id, name, budget, status)
select id, '{marker}-project', 1000, 'pending' from public.leads where name='{marker}-lead';
commit;
""")
    project_id = psql(f"select id from public.projects where name='{marker}-project';")
    psql(auth(admin, f"""
select public.admin_save_project_public_profile({project_id}, 'Race Public', 'planning', false, false);
select public.admin_set_project_public_sharing({project_id}, true);
select link_id from public.admin_generate_project_tracking_link({project_id}, 30, null);
"""))
    token_hash = psql(f"select encode(token_hash, 'hex') from public.project_tracking_links where project_id={project_id} and revoked_at is null;")

    outcomes = []

    def disable():
        try:
            psql(auth(admin, f"select public.admin_set_project_public_sharing({project_id}, false);"))
            outcomes.append("disable-ok")
        except RuntimeError:
            outcomes.append("disable-fail")

    def rotate():
        try:
            current_id = psql(f"select id from public.project_tracking_links where project_id={project_id} and revoked_at is null;")
            psql(auth(admin, f"select link_id from public.admin_rotate_project_tracking_link({project_id}, '{current_id}', 30, null);"))
            outcomes.append("rotate-ok")
        except RuntimeError:
            outcomes.append("rotate-fail")

    threads = [threading.Thread(target=disable), threading.Thread(target=rotate)]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join()
    sharing = psql(f"select sharing_enabled from public.project_public_profiles where project_id={project_id};")
    usable = psql(f"select count(*) from public.project_tracking_links where project_id={project_id} and revoked_at is null;")
    results.append(("rotate_disable_race", sharing == "f" and usable == "0"))

    psql(auth(admin, f"""
select public.admin_set_project_public_sharing({project_id}, true);
select link_id from public.admin_generate_project_tracking_link({project_id}, 30, null);
"""))
    token_hash = psql(f"select encode(token_hash, 'hex') from public.project_tracking_links where project_id={project_id} and revoked_at is null;")
    read_results = []

    def read_public():
        value = psql(f"select public.read_public_project_tracking(decode('{token_hash}', 'hex')) is not null;")
        read_results.append(value)

    def revoke():
        current_id = psql(f"select id from public.project_tracking_links where project_id={project_id} and revoked_at is null;")
        psql(auth(admin, f"select public.admin_revoke_project_tracking_link({project_id}, '{current_id}');"))

    threads = [threading.Thread(target=read_public), threading.Thread(target=revoke)]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join()
    after = psql(f"select public.read_public_project_tracking(decode('{token_hash}', 'hex')) is null;")
    results.append(("read_revoke_race_subsequent_denied", after == "t"))

    psql(auth(admin, f"""
select public.admin_set_project_public_sharing({project_id}, true);
"""))
    psql(f"delete from public.project_tracking_links where project_id={project_id};")
    generate_disable = []

    def generate_during_disable():
        try:
            psql(auth(admin, f"select link_id from public.admin_generate_project_tracking_link({project_id}, 30, null);"))
            generate_disable.append("generate-ok")
        except RuntimeError:
            generate_disable.append("generate-denied")

    def disable_during_generate():
        try:
            psql(auth(admin, f"select public.admin_set_project_public_sharing({project_id}, false);"))
            generate_disable.append("disable-ok")
        except RuntimeError:
            generate_disable.append("disable-denied")

    threads = [threading.Thread(target=generate_during_disable), threading.Thread(target=disable_during_generate)]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join()
    sharing = psql(f"select sharing_enabled from public.project_public_profiles where project_id={project_id};")
    usable = psql(f"select count(*) from public.project_tracking_links where project_id={project_id} and revoked_at is null;")
    results.append(("generate_disable_race", sharing == "f" and usable == "0" and "disable-ok" in generate_disable))

    psql(auth(admin, f"""
select public.admin_set_project_public_sharing({project_id}, true);
select link_id from public.admin_generate_project_tracking_link({project_id}, 30, null);
"""))
    token_hash = psql(f"select encode(token_hash, 'hex') from public.project_tracking_links where project_id={project_id} and revoked_at is null;")
    delete_reads = []

    def read_before_delete():
        value = psql(f"select public.read_public_project_tracking(decode('{token_hash}', 'hex')) is not null;")
        delete_reads.append(value)

    def delete_project():
        psql(f"delete from public.projects where id={project_id};")

    threads = [threading.Thread(target=read_before_delete), threading.Thread(target=delete_project)]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join()
    remaining_project = psql(f"select count(*) from public.projects where id={project_id};")
    remaining_links = psql(f"select count(*) from public.project_tracking_links where project_id={project_id};")
    after_delete = psql(f"select public.read_public_project_tracking(decode('{token_hash}', 'hex')) is null;")
    results.append((
        "read_delete_race_subsequent_denied",
        remaining_project == "0" and remaining_links == "0" and after_delete == "t",
    ))

    psql("delete from public.project_tracking_rate_limits where bucket='track_read' and actor_key='global-read';")
    limit_hits = []

    def consume():
        value = psql("""
begin;
select set_config('request.jwt.claims', '{"role":"service_role"}', true);
select set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
select public.consume_project_tracking_limit('track_read', 'global-read', 5, 60);
commit;
""")
        limit_hits.append(value.splitlines()[-1] if value else "")

    threads = [threading.Thread(target=consume) for _ in range(8)]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join()
    results.append(("concurrent_limiter", limit_hits.count("t") == 5 and limit_hits.count("f") == 3))

    psql(f"""
begin;
delete from public.project_tracking_links where project_id={project_id};
delete from public.project_public_profiles where project_id={project_id};
delete from public.projects where id={project_id};
delete from public.leads where name='{marker}-lead';
delete from public.account_lifecycle_audit where target_user_id='{admin}';
delete from public.profiles where id='{admin}';
delete from auth.users where id='{admin}';
delete from public.project_tracking_rate_limits where actor_key='global-read';
commit;
""")

    failed = [name for name, passed in results if not passed]
    for name, passed in results:
        print(f"{name}: {'PASS' if passed else 'FAIL'}")
    print("READ_DURING_RACE", ",".join(read_results))
    print("READ_DURING_DELETE", ",".join(delete_reads))
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
