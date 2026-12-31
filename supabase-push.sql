-- MilkRecorder: ระบบเด้งเตือนแม้ปิดแอป (Web Push)
-- รันครั้งเดียวใน Supabase > SQL Editor หลังจากรัน supabase-setup.sql แล้ว
-- แทน __VAPID_PRIVATE_KEY__ ด้วยคีย์จริง (อย่า commit คีย์จริงลง repo)

create extension if not exists pg_net with schema extensions;
create extension if not exists pg_cron with schema pg_catalog;
grant usage on schema cron to postgres;

-- ค่าลับของระบบ: ไม่มี policy ใด ๆ จึงอ่านผ่าน API ไม่ได้
create table if not exists public.push_config (
  id            int primary key default 1 check (id = 1),
  cron_secret   text not null,
  vapid_private text not null
);
alter table public.push_config enable row level security;
insert into public.push_config (id, cron_secret, vapid_private)
values (1, replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', ''), '__VAPID_PRIVATE_KEY__')
on conflict (id) do update set vapid_private = excluded.vapid_private;

-- เครื่องที่เปิดการเตือน (หนึ่งแถวต่อมือถือหนึ่งเครื่อง) เข้าถึงผ่านฟังก์ชันด้านล่างเท่านั้น
create table if not exists public.push_subs (
  endpoint     text primary key,
  p256dh       text not null,
  auth         text not null,
  user_id      uuid references auth.users(id) on delete cascade,
  every_min    int  not null default 120 check (every_min between 30 and 720),
  lead_min     int  not null default 10  check (lead_min between 0 and 120),
  enabled      boolean not null default true,
  test_pending boolean not null default false,
  pre_sent_for timestamptz,
  due_sent_for timestamptz,
  updated_at   timestamptz not null default now()
);
alter table public.push_subs enable row level security;
-- แจ้งเตือนค้างบนจอล็อก (มื้อล่าสุด / มื้อถัดไป)
alter table public.push_subs add column if not exists status_on boolean not null default true;
alter table public.push_subs add column if not exists status_for text;

drop function if exists public.push_save(text, text, text, int, int, boolean, boolean);
create or replace function public.push_save(p_endpoint text, p_p256dh text, p_auth text,
  p_every_min int, p_lead_min int, p_enabled boolean, p_test boolean default false, p_status boolean default true)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  insert into push_subs (endpoint, p256dh, auth, user_id, every_min, lead_min, enabled, test_pending, status_on, status_for, updated_at)
  values (p_endpoint, p_p256dh, p_auth, auth.uid(), p_every_min, p_lead_min, p_enabled, p_test, p_status, null, now())
  on conflict (endpoint) do update set
    p256dh = excluded.p256dh, auth = excluded.auth, user_id = excluded.user_id,
    every_min = excluded.every_min, lead_min = excluded.lead_min, enabled = excluded.enabled,
    test_pending = push_subs.test_pending or excluded.test_pending,
    status_on = excluded.status_on, status_for = null, updated_at = now();
end $$;

create or replace function public.push_delete(p_endpoint text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  delete from push_subs where endpoint = p_endpoint;
end $$;

-- เรียกโดย /api/push บน Vercel ทุกนาที: คืนรายการที่ต้องเด้งเตือนตอนนี้ (นับจากมื้อล่าสุดของทุกคน)
create or replace function public.push_due(p_secret text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  cfg public.push_config;
  last_at timestamptz; last_amt numeric; last_note text;
  s public.push_subs;
  due_at timestamptz; k text;
  items jsonb := '[]'::jsonb;
begin
  select * into cfg from push_config where id = 1;
  if not found or p_secret is distinct from cfg.cron_secret then return null; end if;
  select fed_at, amount_oz, note into last_at, last_amt, last_note from milk_feedings where fed_at <= now() order by fed_at desc limit 1;

  for s in select * from push_subs where enabled or test_pending for update loop
    if s.test_pending then
      -- ทดสอบ: ส่งหน้าตาเหมือนแจ้งเตือนจริง โดยใช้มื้อล่าสุดจริง
      items := items || jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth, 'kind', 'test',
        'last', last_at, 'due', last_at + make_interval(mins => s.every_min), 'amount', last_amt, 'note', last_note, 'lead', s.lead_min, 'every', s.every_min);
      update push_subs set test_pending = false where endpoint = s.endpoint;
    end if;
    continue when not s.enabled or last_at is null;
    due_at := last_at + make_interval(mins => s.every_min);
    -- แจ้งเตือนค้าง: ส่งซ้ำเงียบ ๆ จนกว่าจะบันทึกมื้อใหม่ ถ้าเผลอปัดทิ้งจะกลับมาเอง
    -- Android: ทุก 10 นาที + ตอนมีมื้อใหม่ + ตอนถูกปัดทิ้ง (push_dismissed) · หยุด 6 ชม. หลังถึงเวลา
    -- iPhone: ส่งเฉพาะตอนมีมื้อใหม่ (iOS ลบ/แทนที่กล่องเก่าไม่ได้ จะซ้อน) ไม่มีเตือนล่วงหน้า/ถึงเวลา ไม่ส่งซ้ำ
    -- ทุกครั้งที่ส่ง มือถือแสดงกล่องเสมอ (ไม่ส่งแบบที่ไม่แสดง เพื่อไม่ให้ Android/iPhone ลดความสำคัญหรือยกเลิกการแจ้งเตือน)
    -- และกล่องจะขึ้นไปอยู่บน ๆ พร้อมนับถอยหลัง
    if s.status_on and s.status_for is distinct from (last_at::text || '|' || last_amt::text || '|' || coalesce(last_note, '') || '|' || s.every_min || '|' || case when s.endpoint like 'https://web.push.apple.com/%' then 'ios' when now() >= due_at + interval '6 hours' then 'stale' else floor(extract(epoch from now()) / 600)::text end) then
      items := items || jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth, 'kind', 'status',
        'due', due_at, 'last', last_at, 'amount', last_amt, 'note', last_note, 'lead', s.lead_min, 'every', s.every_min);
      update push_subs set status_for = last_at::text || '|' || last_amt::text || '|' || coalesce(last_note, '') || '|' || s.every_min || '|' || case when s.endpoint like 'https://web.push.apple.com/%' then 'ios' when now() >= due_at + interval '6 hours' then 'stale' else floor(extract(epoch from now()) / 600)::text end where endpoint = s.endpoint;
    end if;
    k := null;
    -- iPhone: ไม่เตือนล่วงหน้า/ถึงเวลา (ผู้ใช้เลือกให้เด้งเฉพาะตอนบันทึกมื้อ)
    continue when s.endpoint like 'https://web.push.apple.com/%';
    if now() >= due_at and now() < due_at + interval '60 minutes' and s.due_sent_for is distinct from due_at then
      k := 'due';
      update push_subs set due_sent_for = due_at, pre_sent_for = due_at where endpoint = s.endpoint;
    elsif s.lead_min > 0 and now() >= due_at - make_interval(mins => s.lead_min) and now() < due_at
          and s.pre_sent_for is distinct from due_at then
      k := 'pre';
      update push_subs set pre_sent_for = due_at where endpoint = s.endpoint;
    end if;
    if k is not null then
      items := items || jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth, 'kind', k,
        'due', due_at, 'last', last_at, 'amount', last_amt, 'note', last_note, 'lead', s.lead_min, 'every', s.every_min,
        'status', s.status_on);
    end if;
  end loop;
  return jsonb_build_object('vapid_private', cfg.vapid_private, 'items', items);
end $$;

-- มือถือแจ้งว่าผู้ใช้ปัดกล่องทิ้ง: ให้รอบถัดไป (ภายใน 1 นาที) ส่งกล่องกลับมา
create or replace function public.push_dismissed(p_endpoint text)
returns void language sql security definer set search_path = public as $$
  update push_subs set status_for = null where endpoint = p_endpoint and status_on and enabled
    and endpoint not like 'https://web.push.apple.com/%';   -- iPhone: ไม่ส่งกลับหลังปัดทิ้ง
$$;
grant execute on function public.push_dismissed(text) to anon, authenticated;

-- ลบเครื่องที่ยกเลิกการแจ้งเตือนไปแล้ว
create or replace function public.push_gone(p_secret text, p_endpoints text[])
returns void language plpgsql security definer set search_path = public as $$
begin
  if p_secret is distinct from (select cron_secret from push_config where id = 1) then return; end if;
  delete from push_subs where endpoint = any(p_endpoints);
end $$;

revoke all on function public.push_save(text, text, text, int, int, boolean, boolean, boolean) from public, anon;
revoke all on function public.push_delete(text) from public, anon;
grant execute on function public.push_save(text, text, text, int, int, boolean, boolean, boolean) to authenticated;
grant execute on function public.push_delete(text) to authenticated;
grant execute on function public.push_due(text) to anon, authenticated;
grant execute on function public.push_gone(text, text[]) to anon, authenticated;

-- ตั้งเวลา: ทุก 1 นาที ให้ Supabase เรียก Vercel ไปส่งแจ้งเตือน
select cron.unschedule('milk-push') where exists (select 1 from cron.job where jobname = 'milk-push');
select cron.schedule('milk-push', '* * * * *', $job$
  select net.http_post(
    url := 'https://milkrecorder.vercel.app/api/push',
    body := '{}'::jsonb,
    headers := jsonb_build_object('Content-Type', 'application/json',
      'x-cron-secret', (select cron_secret from public.push_config where id = 1))
  );
$job$);
