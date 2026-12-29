#!/usr/bin/env node
/** Storage API removal and signed-URL residual check. Prints no secrets. */
import { createClient } from "@supabase/supabase-js"
import { execFileSync } from "node:child_process"
import { readFileSync } from "node:fs"
import { randomUUID } from "node:crypto"

const APP = "/Users/gautham/Desktop/Freelance-CRM/freelance-crm"
const API = "http://127.0.0.1:54321"
const PASSWORD = `P16AFinal-${randomUUID()}`

function envValue(path, key) {
  for (const line of readFileSync(path, "utf8").split("\n")) {
    if (line.startsWith(`${key}=`)) return line.slice(key.length + 1).trim()
  }
  throw new Error(`missing ${key}`)
}

function psql(sql) {
  return execFileSync(
    "docker",
    ["exec", "-i", "supabase_db_freelance-crm-local", "psql", "-U", "postgres", "-d", "postgres", "-qAt", "-c", sql],
    { encoding: "utf8" },
  ).trim()
}

const ANON = envValue(`${APP}/.env.local`, "VITE_SUPABASE_ANON_KEY")
const adminId = psql("select id from public.profiles where role = 'admin' and status = 'active' order by created_at limit 1;")
const developerId = psql("select id from public.profiles where role = 'developer' and status = 'active' order by created_at limit 1;")
const marker = `phase16a-final-${randomUUID().slice(0, 8)}`
const adminEmail = `${marker}-admin@example.invalid`
const developerEmail = `${marker}-developer@example.invalid`

function createUser(id, email, role) {
  psql(`
    insert into auth.users (
      instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
      raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
      confirmation_token, email_change, email_change_token_new, recovery_token
    ) values (
      '00000000-0000-0000-0000-000000000000',
      '${id}',
      'authenticated',
      'authenticated',
      '${email}',
      crypt('${PASSWORD}', gen_salt('bf')),
      timezone('utc', now()),
      '{"provider":"email","providers":["email"],"crm_provisioned":"admin_fixture"}'::jsonb,
      '{}'::jsonb,
      timezone('utc', now()),
      timezone('utc', now()),
      '', '', '', ''
    );
    update public.profiles set role = '${role}', status = 'active', full_name = 'Phase 16A final storage' where id = '${id}';
    insert into public.invite_password_ready(user_id) values ('${id}') on conflict do nothing;
  `)
  if (role === "developer") {
    psql(`insert into public.employees(user_id, employee_code) values ('${id}', 'P16AF-${id.slice(0, 8).toUpperCase()}') on conflict (user_id) do nothing;`)
  }
}

async function signIn(email) {
  const client = createClient(API, ANON, { auth: { persistSession: false, autoRefreshToken: false } })
  const { data, error } = await client.auth.signInWithPassword({ email, password: PASSWORD })
  if (error || !data.session) throw new Error("fixture sign-in failed")
  return createClient(API, ANON, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { Authorization: `Bearer ${data.session.access_token}` } },
  })
}

const fixtureAdmin = randomUUID()
const fixtureDeveloper = randomUUID()
const path = `2/${fixtureAdmin}/${Date.now()}-phase16a-final.pdf`
let signedUrl = ""

try {
  createUser(fixtureAdmin, adminEmail, "admin")
  createUser(fixtureDeveloper, developerEmail, "developer")
  const admin = await signIn(adminEmail)
  const developer = await signIn(developerEmail)
  const body = Buffer.from("%PDF-1.1\n1 0 obj<<>>endobj\ntrailer<<>>\n%%EOF\n")
  const uploaded = await admin.storage.from("project-files").upload(path, body, { contentType: "application/pdf", upsert: false })
  if (uploaded.error) throw new Error("admin upload failed")

  const signed = await admin.storage.from("project-files").createSignedUrl(path, 60)
  if (signed.error || !signed.data?.signedUrl) throw new Error("signed url failed")
  signedUrl = signed.data.signedUrl

  const denied = await developer.storage.from("project-files").remove([path])
  const stillThere = psql(`select count(*) from storage.objects where bucket_id = 'project-files' and name = '${path}';`)
  if (stillThere !== "1") throw new Error("unauthorized removal changed storage")

  const removed = await admin.storage.from("project-files").remove([path])
  if (removed.error) throw new Error("admin removal failed")
  const gone = psql(`select count(*) from storage.objects where bucket_id = 'project-files' and name = '${path}';`)
  if (gone !== "0") throw new Error("storage object remained after removal")

  const duplicate = await admin.storage.from("project-files").remove([path])
  const residual = await fetch(signedUrl)
  console.log(JSON.stringify({
    unauthorizedRemoveDenied: stillThere === "1",
    removed: gone === "0",
    duplicateRemoveError: Boolean(duplicate.error) || (duplicate.data || []).length === 0,
    signedUrlResidualStatus: residual.status,
    signedUrlResidualAccessible: residual.ok,
  }))
  if (residual.ok) {
    console.log("SIGNED_URL_RESIDUAL_ACCESS_REMAINS_UNTIL_EXPIRY")
  }
  console.log("PHASE16A FINAL STORAGE CHECKS PASSED")
} finally {
  try {
    const admin = await signIn(adminEmail)
    await admin.storage.from("project-files").remove([path])
  } catch {
    // Fixture sign-in may fail if user creation did not complete.
  }
  psql(`delete from public.account_lifecycle_audit where target_user_id in ('${fixtureAdmin}', '${fixtureDeveloper}');`)
  psql(`delete from public.invite_password_ready where user_id in ('${fixtureAdmin}', '${fixtureDeveloper}');`)
  psql(`delete from public.employees where user_id in ('${fixtureAdmin}', '${fixtureDeveloper}');`)
  psql(`delete from auth.users where id in ('${fixtureAdmin}', '${fixtureDeveloper}');`)
}
