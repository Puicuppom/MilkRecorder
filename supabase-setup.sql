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

drop policy if exists "own rows - select" on public.milk_feedings;
drop policy if exists "own rows - insert" on public.milk_feedings;
drop policy if exists "own rows - update" on public.milk_feedings;
drop policy if exists "own rows - delete" on public.milk_feedings;
create policy "own rows - select" on public.milk_feedings for select using (auth.uid() = user_id);
create policy "own rows - insert" on public.milk_feedings for insert with check (auth.uid() = user_id);
create policy "own rows - update" on public.milk_feedings for update using (auth.uid() = user_id);
create policy "own rows - delete" on public.milk_feedings for delete using (auth.uid() = user_id);
