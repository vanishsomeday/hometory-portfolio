-- Korean summaries of reviewed public guidance. No private documents or user text.
-- Coordinates: window condensation, humidity, cold storage, shelf, eggs, raw foods, utensils, moisture damage.
with d as (
 insert into public.knowledge_documents(title,category,publisher,source_url,content_hash,verified_at)
 values('창문 결로와 겨울철 습도 관리','home','한국소비자원','https://www.kca.go.kr/webzine/board/view?div=kca_2512&linkId=948&menuId=MENU00306',encode(sha256(convert_to('창문에 맺힌 물방울은 따뜻한 공기가 찬 유리와 만날 때 생길 수 있어요. 유리창에 단열재를 붙여 차가운 표면과 실내 공기가 직접 만나는 면적을 줄여 보세요.
겨울에는 하루 두 번 이상, 한 번에 약 10분씩 창문을 열어 습기를 빼세요. 온습도계로 실내 온도 18~20°C, 습도 40~60% 범위인지 확인해 보세요.','UTF8')),'hex'),now())
 returning id)
insert into public.knowledge_chunks(document_id,chunk_index,content,metadata,embedding)
select d.id,v.i,v.body,v.meta,v.vec from d cross join (values
 (0,'창문에 맺힌 물방울은 따뜻한 공기가 찬 유리와 만날 때 생길 수 있어요. 유리창에 단열재를 붙여 차가운 표면과 실내 공기가 직접 만나는 면적을 줄여 보세요.','{"tags":["결로","창문","유리창","단열","물방울"],"space":"home_ko_v1"}'::jsonb,'[1,0.28,0,0,0,0,0,0]'::extensions.vector),
 (1,'겨울에는 하루 두 번 이상, 한 번에 약 10분씩 창문을 열어 습기를 빼세요. 온습도계로 실내 온도 18~20°C, 습도 40~60% 범위인지 확인해 보세요.','{"tags":["결로","환기","습도","가습기","온습도계"],"space":"home_ko_v1"}'::jsonb,'[0.5,1,0,0,0,0,0,0]'::extensions.vector)
) as v(i,body,meta,vec);

with d as (
 insert into public.knowledge_documents(title,category,publisher,source_url,content_hash,verified_at)
 values('냉장고에 식품을 보관하는 방법','food','식품안전나라','https://www.foodsafetykorea.go.kr/portal/board/boardDetail.do?bbs_no=bbs001&menu_no=3120&ntctxt_no=21709',encode(sha256(convert_to('제품에 표시된 보관 조건을 먼저 보세요. 냉장·냉동 제품은 장을 보고 돌아오면 바로 해당 칸에 넣고, 다른 식품에 이물질이 옮지 않게 포장하거나 밀폐 용기에 담으세요.
문 쪽은 안쪽보다 온도 변화가 커요. 장기 냉동할 식품은 냉동실 안쪽에 두고, 냉기가 통할 공간을 남겨 두세요.','UTF8')),'hex'),now())
 returning id)
insert into public.knowledge_chunks(document_id,chunk_index,content,metadata,embedding)
select d.id,v.i,v.body,v.meta,v.vec from d cross join (values
 (0,'제품에 표시된 보관 조건을 먼저 보세요. 냉장·냉동 제품은 장을 보고 돌아오면 바로 해당 칸에 넣고, 다른 식품에 이물질이 옮지 않게 포장하거나 밀폐 용기에 담으세요.','{"tags":["냉장고","냉장","냉동","보관","밀폐","장보기"],"space":"home_ko_v1"}'::jsonb,'[0,0,1,0.2,0,0,0,0]'::extensions.vector),
 (1,'문 쪽은 안쪽보다 온도 변화가 커요. 장기 냉동할 식품은 냉동실 안쪽에 두고, 냉기가 통할 공간을 남겨 두세요.','{"tags":["냉동실","냉기","문쪽","안쪽","온도변화"],"space":"home_ko_v1"}'::jsonb,'[0,0,0.3,1,0,0,0,0]'::extensions.vector)
) as v(i,body,meta,vec);

with d as (
 insert into public.knowledge_documents(title,category,publisher,source_url,content_hash,verified_at)
 values('달걀 보관과 조리 전후 위생','food','식품안전나라','https://www.foodsafetykorea.go.kr/portal/board/boardDetail.do?bbs_no=bbs001&menu_grp=MENU_NEW01&menu_no=3120&ntctxt_no=21775',encode(sha256(convert_to('달걀은 뾰족한 쪽이 아래로 가게 두세요. 달걀을 만지기 전과 후에는 손을 씻고, 깨진 달걀이 묻은 조리 도구도 깨끗하게 세척하세요.','UTF8')),'hex'),now())
 returning id)
insert into public.knowledge_chunks(document_id,chunk_index,content,metadata,embedding)
select d.id,v.i,v.body,v.meta,v.vec from d cross join (values
 (0,'달걀은 뾰족한 쪽이 아래로 가게 두세요. 달걀을 만지기 전과 후에는 손을 씻고, 깨진 달걀이 묻은 조리 도구도 깨끗하게 세척하세요.','{"tags":["달걀","계란","껍질","뾰족"],"space":"home_ko_v1"}'::jsonb,'[0,0,0,0,1,0,0.22,0]'::extensions.vector)
) as v(i,body,meta,vec);

with d as (
 insert into public.knowledge_documents(title,category,publisher,source_url,content_hash,verified_at)
 values('식재료 분리와 교차오염 예방','food','FoodSafety.gov','https://www.foodsafety.gov/keep-food-safe/4-steps-to-food-safety',encode(sha256(convert_to('달걀은 구입한 포장에 그대로 담아 냉장실 안쪽 선반에 두세요. 냉장고 문에 달린 수납칸은 피하세요.
생고기와 생선은 육즙이 새지 않는 용기나 봉투에 담아 다른 식품과 분리해 보관하세요.
생고기와 채소는 도마를 구분하고, 익힌 음식에 날것을 담았던 접시나 조리 도구를 그대로 쓰지 마세요. 사용한 도구는 세제와 따뜻한 물로 씻으세요.','UTF8')),'hex'),now())
 returning id)
insert into public.knowledge_chunks(document_id,chunk_index,content,metadata,embedding)
select d.id,v.i,v.body,v.meta,v.vec from d cross join (values
 (0,'달걀은 구입한 포장에 그대로 담아 냉장실 안쪽 선반에 두세요. 냉장고 문에 달린 수납칸은 피하세요.','{"tags":["계란","달걀","계란판","냉장실"],"space":"home_ko_v1"}'::jsonb,'[0,0,0.15,0.2,1,0,0,0]'::extensions.vector),
 (1,'생고기와 생선은 육즙이 새지 않는 용기나 봉투에 담아 다른 식품과 분리해 보관하세요.','{"tags":["생고기","생선","육즙","분리","해산물"],"space":"home_ko_v1"}'::jsonb,'[0,0,0.2,0,0,1,0,0]'::extensions.vector),
 (2,'생고기와 채소는 도마를 구분하고, 익힌 음식에 날것을 담았던 접시나 조리 도구를 그대로 쓰지 마세요. 사용한 도구는 세제와 따뜻한 물로 씻으세요.','{"tags":["도마","교차오염","조리도구","세척","칼"],"space":"home_ko_v1"}'::jsonb,'[0,0,0,0,0,0.22,1,0]'::extensions.vector)
) as v(i,body,meta,vec);

with d as (
 insert into public.knowledge_documents(title,category,publisher,source_url,content_hash,verified_at)
 values('누수 후 곰팡이 예방','home','미국 환경보호청(EPA)','https://www.epa.gov/mold/brief-guide-mold-moisture-and-your-home',encode(sha256(convert_to('물에 젖은 물건과 자리는 곰팡이가 자라지 않도록 24~48시간 안에 말리는 것이 중요해요. 물이 계속 들어오는 원인도 함께 해결하세요.','UTF8')),'hex'),now())
 returning id)
insert into public.knowledge_chunks(document_id,chunk_index,content,metadata,embedding)
select d.id,v.i,v.body,v.meta,v.vec from d cross join (values
 (0,'물에 젖은 물건과 자리는 곰팡이가 자라지 않도록 24~48시간 안에 말리는 것이 중요해요. 물이 계속 들어오는 원인도 함께 해결하세요.','{"tags":["누수","곰팡이","침수","건조"],"space":"home_ko_v1"}'::jsonb,'[0,0,0,0,0,0,0,1]'::extensions.vector)
) as v(i,body,meta,vec);

create function public.search_guides(terms text[], features real[], compare_both boolean default false)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare q extensions.vector(8); answer jsonb; matches uuid[]; use_vector boolean;
begin
 perform team5_private.owner_id();
 if cardinality(terms)>16 or cardinality(features) is distinct from 8 or array_ndims(features)<>1
 or exists(select from unnest(features) f where f is null or f not between 0 and 1)
 then raise exception 'invalid_features'; end if;
 q:=features::extensions.vector;
 select array_agg(c.id) into matches from public.knowledge_chunks c
 join public.knowledge_documents d on d.id=c.document_id
 where c.metadata->>'space'='home_ko_v1' and d.verified_at is not null
 and (c.metadata->'tags') ?| terms;
 use_vector:=(coalesce(compare_both,false) or coalesce(cardinality(matches),0)<>1)
 and exists(select from unnest(features) f where f>0);
 with candidates as (
 select c.id as chunk_id,d.title,d.publisher,d.source_url as url,c.content as excerpt,
 (select count(distinct t) from unnest(terms) t where (c.metadata->'tags') ? t) hits,
 case when use_vector then 1-(c.embedding operator(extensions.<=>) q) else 0 end sim
 from public.knowledge_chunks c join public.knowledge_documents d on d.id=c.document_id
 where d.verified_at is not null and c.metadata->>'space'='home_ko_v1'
 and (use_vector or c.id=any(matches))
 ), ranked as (
 select chunk_id,title,publisher,url,excerpt from candidates
 where (hits>0 and (not use_vector or sim>=0.30)) or sim>=0.66
 order by (hits*0.22+sim) desc, title, chunk_id limit 2)
 select jsonb_build_object('method',case when use_vector then 'hybrid' else 'keyword' end,
 'sources',coalesce(jsonb_agg(ranked),'[]'::jsonb)) into answer from ranked;
 return answer;
end $$;
revoke all on function public.search_guides(text[],real[],boolean) from public,anon;
grant execute on function public.search_guides(text[],real[],boolean) to authenticated;
