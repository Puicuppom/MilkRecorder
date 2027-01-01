-- MilkRecorder: รันใน Supabase > SQL Editor (โปรเจกต์เดียวกับ PUIJOD) · รันซ้ำได้
begin;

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

-- สิทธิ์เข้าถึง: เฉพาะคนที่มีชื่อในตารางกลาง app_access (app = 'MilkRecorder') เห็นและแก้ข้อมูลชุดเดียวกัน
-- เพิ่ม/ลบคนที่ตาราง app_access ที่เดียว ไม่ต้องแก้ไฟล์นี้
-- milk_is_member() และ app_access มาจากระบบสิทธิ์กลางที่ใช้ร่วมกับแอปอื่น ไม่ได้สร้างในไฟล์นี้
-- ถ้ายังไม่มี จะหยุดตรงนี้และไม่มีอะไรถูกเปลี่ยน
do $$ begin
  if to_regprocedure('public.milk_is_member()') is null then
    raise exception 'ยังไม่มี milk_is_member(): ต้องติดตั้งระบบสิทธิ์กลาง (app_access) ก่อน';
  end if;
end $$;
drop policy if exists "own rows - select" on public.milk_feedings;
drop policy if exists "own rows - insert" on public.milk_feedings;
drop policy if exists "own rows - update" on public.milk_feedings;
drop policy if exists "own rows - delete" on public.milk_feedings;
drop policy if exists "shared - select" on public.milk_feedings;
drop policy if exists "shared - insert" on public.milk_feedings;
drop policy if exists "shared - update" on public.milk_feedings;
drop policy if exists "shared - delete" on public.milk_feedings;
drop policy if exists "members - select" on public.milk_feedings;
drop policy if exists "members - insert" on public.milk_feedings;
drop policy if exists "members - update" on public.milk_feedings;
drop policy if exists "members - delete" on public.milk_feedings;
create policy "members - select" on public.milk_feedings for select to authenticated using ((select public.milk_is_member()));
create policy "members - insert" on public.milk_feedings for insert to authenticated with check ((select public.milk_is_member()) and auth.uid() = user_id);
create policy "members - update" on public.milk_feedings for update to authenticated using ((select public.milk_is_member())) with check ((select public.milk_is_member()));
create policy "members - delete" on public.milk_feedings for delete to authenticated using ((select public.milk_is_member()));

commit;
