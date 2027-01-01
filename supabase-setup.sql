-- MilkRecorder: รันครั้งเดียวใน Supabase > SQL Editor (โปรเจกต์เดียวกับ PUIJOD)
create table if not exists public.milk_feedings (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null default auth.uid() references auth.users(id) on delete cascade,
  fed_at      timestamptz not null default now(),
  amount_oz   numeric(4,1) not null check (amount_oz > 0 and amount_oz <= 20),
  note        text,
  created_at  timestamptz not null default now()
);
create index if not exists milk_feedings_user_fed_at on public.milk_feedings (user_id, fed_at desc);

alter table public.milk_feedings enable row level security;

-- ทุกบัญชีที่ล็อกอินแล้วเห็นและแก้ข้อมูลชุดเดียวกัน (ใช้ร่วมกันทั้งครอบครัว)
drop policy if exists "own rows - select" on public.milk_feedings;
drop policy if exists "own rows - insert" on public.milk_feedings;
drop policy if exists "own rows - update" on public.milk_feedings;
drop policy if exists "own rows - delete" on public.milk_feedings;
drop policy if exists "shared - select" on public.milk_feedings;
drop policy if exists "shared - insert" on public.milk_feedings;
drop policy if exists "shared - update" on public.milk_feedings;
drop policy if exists "shared - delete" on public.milk_feedings;
create policy "shared - select" on public.milk_feedings for select to authenticated using (true);
create policy "shared - insert" on public.milk_feedings for insert to authenticated with check (auth.uid() = user_id);
create policy "shared - update" on public.milk_feedings for update to authenticated using (true) with check (true);
create policy "shared - delete" on public.milk_feedings for delete to authenticated using (true);
