create extension if not exists vector with schema extensions;
create table public.profiles (
 user_id uuid primary key references auth.users(id) on delete cascade,
 nickname text, cooking_level text, food_preferences jsonb default '{}', dietary_restrictions jsonb default '[]',
 updated_at timestamptz not null default now()
);
create table public.homes (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 created_at timestamptz not null default now(), unique(user_id,id),
 home_type text, region text, move_in_date date, move_out_date date, appliances jsonb default '[]', is_current boolean not null default true, check(move_out_date >= move_in_date)
);
create unique index one_current_home on public.homes(user_id) where is_current;
create table public.home_tasks (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 created_at timestamptz not null default now(), unique(user_id,id),
 home_id uuid not null, title text not null, category text, due_date date, completed_at timestamptz,
 foreign key(user_id,home_id) references public.homes(user_id,id)
);
create index on public.home_tasks (user_id,home_id);
create table public.home_issues (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 created_at timestamptz not null default now(), unique(user_id,id),
 home_id uuid not null, location text, symptom text not null, status text not null default 'open',
 foreign key(user_id,home_id) references public.homes(user_id,id)
);
create index on public.home_issues (user_id,home_id);
create table public.issue_steps (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 created_at timestamptz not null default now(), unique(user_id,id),
 issue_id uuid not null, action text not null, result text, attempted_at timestamptz,
 foreign key(user_id,issue_id) references public.home_issues(user_id,id)
);
create index on public.issue_steps (user_id,issue_id);
create table public.jobs (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 created_at timestamptz not null default now(), unique(user_id,id),
 kind text not null, status text not null check(status in ('pending','running','completed','failed')),
 request_key uuid not null, request_hash text not null, result jsonb, error_code text, retry_count integer default 0,
 completed_at timestamptz, expires_at timestamptz, unique(user_id,request_key)
);
create table public.drafts (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 created_at timestamptz not null default now(), unique(user_id,id),
 job_id uuid, kind text not null, payload jsonb not null, revision int not null default 1 check(revision>0),
 status text not null default 'pending' check(status in ('pending','confirmed','cancelled')), expires_at timestamptz, unique(job_id),
 foreign key(user_id,job_id) references public.jobs(user_id,id)
);
create index on public.drafts (user_id,job_id);
create table public.transactions (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 created_at timestamptz not null default now(), unique(user_id,id),
 draft_id uuid unique, kind text not null check(kind in ('income','expense')), merchant text,
 total_krw bigint not null check(total_krw>=0), transaction_date date not null, memo text,
 idempotency_key uuid not null, request_hash text not null, unique(user_id,idempotency_key),
 foreign key(user_id,draft_id) references public.drafts(user_id,id)
);
create index on public.transactions (user_id,draft_id);
create table public.transaction_items (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 created_at timestamptz not null default now(), unique(user_id,id),
 transaction_id uuid not null, original_name text, normalized_name text not null, category text not null,
 quantity numeric(14,3) check(quantity>0), unit text, amount_krw bigint not null check(amount_krw>=0),
 discount_krw bigint not null default 0 check(discount_krw>=0), is_inventory boolean not null default false,
 foreign key(user_id,transaction_id) references public.transactions(user_id,id)
);
create index on public.transaction_items (user_id,transaction_id);
create table public.budgets (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 created_at timestamptz not null default now(), unique(user_id,id),
 category text not null, limit_krw bigint not null check(limit_krw>=0), start_date date not null, end_date date not null check(end_date>=start_date), unique(user_id,category,start_date,end_date)
);
create table public.inventory_lots (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 created_at timestamptz not null default now(), unique(user_id,id),
 transaction_item_id uuid, ingredient_name text not null, unit text not null, storage_location text,
 purchased_at date, opened_at date, expiry_date date, expiry_type text,
 foreign key(user_id,transaction_item_id) references public.transaction_items(user_id,id)
);
create index on public.inventory_lots (user_id,transaction_item_id);
create table public.inventory_movements (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 created_at timestamptz not null default now(), unique(user_id,id),
 lot_id uuid not null, kind text not null check(kind in ('in','use','discard','adjust')),
 quantity_delta numeric(14,3) not null check(quantity_delta<>0 and quantity_delta <> 'NaN'::numeric),
 reason text, idempotency_key uuid not null, unique(user_id,idempotency_key),
 check(kind='adjust' or (kind='in' and quantity_delta>0) or (kind in ('use','discard') and quantity_delta<0)),
 foreign key(user_id,lot_id) references public.inventory_lots(user_id,id)
);
create index on public.inventory_movements (user_id,lot_id);
create table public.conversations (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 created_at timestamptz not null default now(), unique(user_id,id),
 title text, summary text, updated_at timestamptz not null default now()
);
create table public.messages (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 created_at timestamptz not null default now(), unique(user_id,id),
 conversation_id uuid not null, role text not null check(role in ('user','assistant')),
 content text, intent text, response_type text, metadata jsonb default '{}',
 foreign key(user_id,conversation_id) references public.conversations(user_id,id)
);
create index on public.messages (user_id,conversation_id);
create table public.memories (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 created_at timestamptz not null default now(), unique(user_id,id),
 source_message_id uuid, memory_type text not null, category text not null, memory_key text, value jsonb,
 description text, source_type text not null, verification_status text not null default 'inferred',
 embedding extensions.vector, expires_at timestamptz, updated_at timestamptz default now(),
 foreign key(user_id,source_message_id) references public.messages(user_id,id) on delete set null (source_message_id)
);
create index on public.memories (user_id,source_message_id);
create table public.knowledge_documents (
 id uuid primary key default gen_random_uuid(), title text not null, category text,
 publisher text, source_url text not null, content_hash text not null, published_at date,
 verified_at timestamptz, unique(source_url,content_hash)
);
create table public.knowledge_chunks (
 id uuid primary key default gen_random_uuid(), document_id uuid not null references public.knowledge_documents,
 chunk_index integer not null, content text not null, embedding extensions.vector, metadata jsonb,
 search_vector tsvector generated always as (to_tsvector('simple',content)) stored,
 unique(document_id,chunk_index)
);
create index on public.knowledge_chunks using gin(search_vector);
create table public.api_cache (
 id uuid primary key default gen_random_uuid(), provider text not null, cache_key text not null,
 response jsonb not null, source_url text, reference_date date, fetched_at timestamptz default now(),
 expires_at timestamptz not null, unique(provider,cache_key)
);
create table public.citations (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 created_at timestamptz not null default now(), unique(user_id,id),
 message_id uuid not null, chunk_id uuid not null references public.knowledge_chunks, relevance_score real, unique(message_id,chunk_id),
 foreign key(user_id,message_id) references public.messages(user_id,id)
);
create index on public.citations (user_id,message_id);
create table public.ai_usage_logs (
 id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users(id) on delete cascade,
 created_at timestamptz not null default now(), unique(user_id,id),
 job_id uuid, provider text not null, model text not null, input_tokens int, output_tokens int,
 estimated_cost numeric(14,8), latency_ms int, status text not null,
 foreign key(user_id,job_id) references public.jobs(user_id,id)
);
create index on public.ai_usage_logs (user_id,job_id);
create index on public.citations(chunk_id);
create index on public.transactions(user_id,transaction_date);
create index on public.messages(user_id,conversation_id,created_at);
create index on public.jobs(user_id,created_at);
create index on public.ai_usage_logs(user_id,created_at);
create index on public.api_cache(expires_at);
-- All mutations are reserved for server workflows. User JWTs can read only their own rows.
do $$
declare target text;
begin
 foreach target in array array['profiles','homes','home_tasks','home_issues','issue_steps','jobs','drafts','transactions','transaction_items','budgets','inventory_lots','inventory_movements','conversations','messages','memories','knowledge_documents','knowledge_chunks','api_cache','citations','ai_usage_logs'] loop
   execute format('alter table public.%I enable row level security',target);
   execute format('revoke all on public.%I from public, anon, authenticated',target);
   if target not in ('knowledge_documents','knowledge_chunks','api_cache') then
     execute format('grant select on public.%I to authenticated',target);
     execute format('create policy read_own on public.%I for select to authenticated using (user_id = (select auth.uid()))',target);
   end if;
 end loop;
end $$;
