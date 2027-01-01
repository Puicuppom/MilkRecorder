-- MilkRecorder: ให้เฉพาะคนที่มีชื่อในตารางกลาง app_access (app = 'MilkRecorder') ดู/แก้ข้อมูลนมได้
-- รันใน Supabase > SQL Editor (รันซ้ำได้) · ไม่แตะแถวหรือกฎของ app_access และแอปอื่น
-- ถ้าเจออะไรที่ไม่คาดไว้ จะหยุดพร้อมบอกเหตุผล และไม่มีอะไรถูกเปลี่ยน
begin;

-- 1) ตรวจก่อน: คอลัมน์หรือกฎที่ไม่รู้จัก
do $$
declare x text;
begin
  select string_agg(column_name || ' (' || data_type || ')', ', ') into x from information_schema.columns
   where table_schema = 'public' and table_name = 'app_access'
     and column_name not in ('app', 'email', 'note', 'id', 'created_at', 'updated_at', 'added_at');
  if x is not null then raise exception 'หยุดไว้ก่อน: app_access มีคอลัมน์ที่ไม่รู้จัก: %', x; end if;
  select string_agg(policyname || ' [' || cmd || '] ' || coalesce(qual, with_check, ''), ' ; ') into x from pg_policies
   where schemaname = 'public' and tablename = 'milk_feedings'
     and policyname not in ('shared - select', 'shared - insert', 'shared - update', 'shared - delete',
                            'own rows - select', 'own rows - insert', 'own rows - update', 'own rows - delete',
                            'family - select', 'family - insert', 'family - update', 'family - delete');
  if x is not null then raise exception 'หยุดไว้ก่อน: milk_feedings มีกฎอื่นอยู่แล้ว: %', x; end if;
end $$;

-- 2) ตัวเช็กสิทธิ์ (security definer: อ่าน app_access ได้โดยไม่ต้องเปิดตารางให้ผู้ใช้เห็น)
create or replace function public.milk_user_allowed(p_user uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.app_access a join auth.users u on u.id = p_user
    where lower(trim(a.app)) = 'milkrecorder'
      and (lower(trim(a.email)) = lower(u.email) or trim(a.email) = 'ทุกคน'));
$$;
create or replace function public.milk_has_access()
returns boolean language sql stable security definer set search_path = '' as $$
  select public.milk_user_allowed(auth.uid());
$$;
revoke all on function public.milk_user_allowed(uuid) from public, anon, authenticated;
revoke all on function public.milk_has_access() from public, anon;
grant execute on function public.milk_has_access() to authenticated;

-- กันล็อกตัวเองออก: ต้องมีบัญชีที่เข้าได้อย่างน้อย 1 คน
do $$ begin
  if not exists (select 1 from auth.users u where public.milk_user_allowed(u.id)) then
    raise exception 'หยุดไว้ก่อน: ไม่มีบัญชีไหนตรงกับอีเมลของ MilkRecorder ใน app_access'; end if;
end $$;

-- 3) กฎของข้อมูลนม
alter table public.milk_feedings enable row level security;
drop policy if exists "shared - select" on public.milk_feedings;
drop policy if exists "shared - insert" on public.milk_feedings;
drop policy if exists "shared - update" on public.milk_feedings;
drop policy if exists "shared - delete" on public.milk_feedings;
drop policy if exists "own rows - select" on public.milk_feedings;
drop policy if exists "own rows - insert" on public.milk_feedings;
drop policy if exists "own rows - update" on public.milk_feedings;
drop policy if exists "own rows - delete" on public.milk_feedings;
drop policy if exists "family - select" on public.milk_feedings;
drop policy if exists "family - insert" on public.milk_feedings;
drop policy if exists "family - update" on public.milk_feedings;
drop policy if exists "family - delete" on public.milk_feedings;
create policy "family - select" on public.milk_feedings for select to authenticated using ((select public.milk_has_access()));
create policy "family - insert" on public.milk_feedings for insert to authenticated with check (auth.uid() = user_id and (select public.milk_has_access()));
create policy "family - update" on public.milk_feedings for update to authenticated using ((select public.milk_has_access())) with check ((select public.milk_has_access()));
create policy "family - delete" on public.milk_feedings for delete to authenticated using ((select public.milk_has_access()));

-- 4) การแจ้งเตือนมีเวลาและปริมาณนมด้วย: เปิดได้เฉพาะคนที่มีสิทธิ์ และเอาเครื่องของคนที่ไม่มีสิทธิ์ออก
create or replace function public.milk_push_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if not public.milk_user_allowed(new.user_id) then raise exception 'บัญชีนี้ไม่มีสิทธิ์ใช้ MilkRecorder'; end if;
  return new;
end $$;
revoke all on function public.milk_push_guard() from public, anon, authenticated;
drop trigger if exists milk_push_guard on public.push_subs;
create trigger milk_push_guard before insert or update of user_id on public.push_subs
  for each row execute function public.milk_push_guard();
delete from public.push_subs where not public.milk_user_allowed(user_id);

commit;

-- ผลลัพธ์: ใครเข้า MilkRecorder ได้ และสมัครบัญชีแล้วหรือยัง
select a.email as "อีเมลที่เข้าได้",
       case when exists (select 1 from auth.users u where lower(u.email) = lower(trim(a.email))) then 'มีบัญชีแล้ว' else 'ยังไม่มีบัญชี' end as "สถานะ"
from public.app_access a where lower(trim(a.app)) = 'milkrecorder' order by 1;
