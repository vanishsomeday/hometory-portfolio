// Run from the repository root. This database lives only in this process.
import { PGlite } from "@electric-sql/pglite";
import { vector } from "@electric-sql/pglite-pgvector";
import { readFileSync, readdirSync } from "node:fs";
const db = new PGlite({ extensions: { vector } });
try {
  await db.exec(`
    create schema auth;
    create schema extensions;
    create role anon;
    create role authenticated;
    create role service_role;
    create table auth.users(id uuid primary key);
    create function auth.uid() returns uuid language sql as $$select current_setting('test.uid')::uuid$$;
    create function auth.jwt() returns jsonb language sql as $$select '{"app_metadata":{"team5":true}}'::jsonb$$;
  `);
  for (const name of readdirSync("supabase/migrations").filter(s=>s.endsWith(".sql")).sort()) {
    await db.exec(readFileSync("supabase/migrations/" + name, "utf8"));
  }
  await db.exec("select set_config('test.uid',gen_random_uuid()::text,false); insert into auth.users values(auth.uid())");
  const result = {};
  for (const [key, args] of Object.entries(JSON.parse(readFileSync(0,"utf8")))) {
    const response = await db.query("select public.search_guides($1::text[], $2::real[]) as result", args);
    result[key] = response.rows[0].result.sources;
  }
  const mapping = await db.query("select id,embedding::text v from public.knowledge_chunks where metadata->>'space'='home_ko_v1'");
  console.log(JSON.stringify({ result, mapping: mapping.rows }));
} finally {
  await db.close();
}
