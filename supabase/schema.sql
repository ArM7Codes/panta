-- =====================================================================
-- Panta database (Supabase / Postgres). Run once in Supabase > SQL Editor.
-- Safe to run again: it drops and recreates only Panta's own objects.
-- =====================================================================

-- ---------- Tables ----------
create table if not exists public.profiles (
  id uuid primary key references auth.users on delete cascade,
  role text not null check (role in ('farmer','buyer')),
  name text not null default '',
  village text not null default '',
  district text not null default '',
  business text not null default '',
  created_at timestamptz not null default now()
);

-- Phone and UPI are private: only you, and the other side of an accepted deal, can read them
create table if not exists public.contacts (
  id uuid primary key references public.profiles on delete cascade,
  phone text not null default '',
  upi text not null default ''
);

-- The farmer app's own settings and records (one row per farmer)
create table if not exists public.farmer_state (
  id uuid primary key references public.profiles on delete cascade,
  data jsonb not null default '{}',
  updated_at timestamptz not null default now()
);

-- Sensor boxes (ESP32). The token is the device's password.
create table if not exists public.devices (
  id uuid primary key default gen_random_uuid(),
  owner uuid not null references public.profiles on delete cascade,
  name text not null default 'Field 1',
  token text not null unique default replace(gen_random_uuid()::text,'-',''),
  last_seen timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists public.readings (
  id bigint generated always as identity primary key,
  owner uuid not null references public.profiles on delete cascade,
  device uuid references public.devices on delete set null,
  at timestamptz not null default now(),
  m real, t real, h real, n real, p real, k real, ph real, ec real,
  source text not null default 'device' check (source in ('device','demo','manual'))
);
create index if not exists readings_owner_at on public.readings (owner, at desc);

-- Valve commands from the app; the device picks them up
create table if not exists public.valve_cmds (
  id bigint generated always as identity primary key,
  owner uuid not null references public.profiles on delete cascade,
  open boolean not null,
  minutes int not null default 20 check (minutes between 0 and 180),
  why text not null default 'manual',
  created_at timestamptz not null default now(),
  done_at timestamptz
);
create index if not exists valve_owner_at on public.valve_cmds (owner, created_at desc);

-- Farm diary used for the crop passport
create table if not exists public.farm_events (
  id bigint generated always as identity primary key,
  owner uuid not null references public.profiles on delete cascade,
  kind text not null check (kind in ('sow','fertilizer','spray','irrigation','harvest','note')),
  crop text not null default '',
  on_date date not null default current_date,
  item text not null default '',
  qty real,
  unit text not null default '',
  phi_days int not null default 0,       -- for sprays: waiting days before harvest, from the label
  photo text not null default '',
  note text not null default '',
  created_at timestamptz not null default now()
);
create index if not exists events_owner on public.farm_events (owner, on_date desc);

-- Crop lots for sale
create table if not exists public.lots (
  id uuid primary key default gen_random_uuid(),
  farmer uuid not null references public.profiles on delete cascade,
  crop text not null,
  variety text not null default '',
  qty_q real not null check (qty_q > 0),          -- quintals
  grade text not null default 'A' check (grade in ('A','B','C')),
  harvest_date date not null default current_date,
  ask_price real check (ask_price is null or ask_price > 0),   -- Rs per kg
  photos text[] not null default '{}',
  village text not null default '',
  district text not null default '',
  note text not null default '',
  ai_grade text not null default '',
  status text not null default 'open' check (status in ('open','sold','closed')),
  created_at timestamptz not null default now()
);
create index if not exists lots_status on public.lots (status, created_at desc);

create table if not exists public.bids (
  id uuid primary key default gen_random_uuid(),
  lot uuid not null references public.lots on delete cascade,
  buyer uuid not null references public.profiles on delete cascade,
  price real not null check (price > 0),          -- Rs per kg
  qty_q real,
  note text not null default '',
  status text not null default 'pending' check (status in ('pending','accepted','rejected','withdrawn')),
  delivered_at timestamptz,
  paid_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists bids_lot on public.bids (lot);
create index if not exists bids_buyer on public.bids (buyer);

create table if not exists public.ratings (
  id bigint generated always as identity primary key,
  lot uuid not null references public.lots on delete cascade,
  from_id uuid not null references public.profiles on delete cascade,
  to_id uuid not null references public.profiles on delete cascade,
  stars int not null check (stars between 1 and 5),
  comment text not null default '',
  created_at timestamptz not null default now(),
  unique (lot, from_id)
);

-- ---------- Helpers used by the security rules (avoid rules that loop into each other) ----------
create or replace function public.owns_lot(p_lot uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from lots where id = p_lot and farmer = auth.uid());
$$;
create or replace function public.bid_on(p_lot uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from bids where lot = p_lot and buyer = auth.uid());
$$;
create or replace function public.can_bid(p_lot uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from lots where id = p_lot and status = 'open' and farmer <> auth.uid())
     and exists (select 1 from profiles where id = auth.uid() and role = 'buyer');
$$;

-- ---------- Helper: is there an accepted deal between me and this person? ----------
create or replace function public.has_deal(other uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from bids b join lots l on l.id = b.lot
    where b.status = 'accepted'
      and ((l.farmer = auth.uid() and b.buyer = other) or (b.buyer = auth.uid() and l.farmer = other))
  );
$$;

-- ---------- Row level security ----------
alter table public.profiles enable row level security;
alter table public.contacts enable row level security;
alter table public.farmer_state enable row level security;
alter table public.devices enable row level security;
alter table public.readings enable row level security;
alter table public.valve_cmds enable row level security;
alter table public.farm_events enable row level security;
alter table public.lots enable row level security;
alter table public.bids enable row level security;
alter table public.ratings enable row level security;

drop policy if exists p_read on public.profiles;
drop policy if exists p_ins on public.profiles;
drop policy if exists p_upd on public.profiles;
create policy p_read on public.profiles for select to authenticated using (true);
create policy p_ins on public.profiles for insert to authenticated with check (id = auth.uid());
create policy p_upd on public.profiles for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

drop policy if exists c_read on public.contacts;
drop policy if exists c_write on public.contacts;
create policy c_read on public.contacts for select to authenticated using (id = auth.uid() or public.has_deal(id));
create policy c_write on public.contacts for all to authenticated using (id = auth.uid()) with check (id = auth.uid());

drop policy if exists fs_own on public.farmer_state;
create policy fs_own on public.farmer_state for all to authenticated using (id = auth.uid()) with check (id = auth.uid());

drop policy if exists d_own on public.devices;
create policy d_own on public.devices for all to authenticated using (owner = auth.uid()) with check (owner = auth.uid());

drop policy if exists r_read on public.readings;
drop policy if exists r_ins on public.readings;
create policy r_read on public.readings for select to authenticated using (owner = auth.uid());
create policy r_ins on public.readings for insert to authenticated with check (owner = auth.uid() and source in ('demo','manual'));

drop policy if exists v_own on public.valve_cmds;
create policy v_own on public.valve_cmds for all to authenticated using (owner = auth.uid()) with check (owner = auth.uid());

drop policy if exists e_own on public.farm_events;
create policy e_own on public.farm_events for all to authenticated using (owner = auth.uid()) with check (owner = auth.uid());

drop policy if exists l_read on public.lots;
drop policy if exists l_ins on public.lots;
drop policy if exists l_upd on public.lots;
create policy l_read on public.lots for select to authenticated using (status = 'open' or farmer = auth.uid() or public.bid_on(id));
create policy l_ins on public.lots for insert to authenticated with check (farmer = auth.uid() and status = 'open');
create policy l_upd on public.lots for update to authenticated using (farmer = auth.uid()) with check (farmer = auth.uid());

drop policy if exists b_read on public.bids;
drop policy if exists b_ins on public.bids;
create policy b_read on public.bids for select to authenticated using (buyer = auth.uid() or public.owns_lot(lot));
create policy b_ins on public.bids for insert to authenticated with check (
  buyer = auth.uid() and status = 'pending' and delivered_at is null and paid_at is null and public.can_bid(lot));
-- bids change state only through the functions below

drop policy if exists rt_read on public.ratings;
drop policy if exists rt_ins on public.ratings;
create policy rt_read on public.ratings for select to authenticated using (true);
create policy rt_ins on public.ratings for insert to authenticated with check (
  from_id = auth.uid() and to_id <> auth.uid() and exists (
    select 1 from bids b join lots l on l.id = b.lot
    where l.id = ratings.lot and b.status = 'accepted'
      and ((l.farmer = auth.uid() and b.buyer = ratings.to_id) or (b.buyer = auth.uid() and l.farmer = ratings.to_id))));

-- ---------- Deal steps ----------
create or replace function public.accept_bid(p_bid uuid) returns void
language plpgsql security definer set search_path = public as $$
declare v_lot uuid;
begin
  select b.lot into v_lot from bids b join lots l on l.id = b.lot
   where b.id = p_bid and b.status = 'pending' and l.farmer = auth.uid() and l.status = 'open';
  if v_lot is null then raise exception 'This offer cannot be accepted'; end if;
  update bids set status = 'accepted' where id = p_bid;
  update bids set status = 'rejected' where lot = v_lot and id <> p_bid and status = 'pending';
  update lots set status = 'sold' where id = v_lot;
end $$;

create or replace function public.bid_step(p_bid uuid, p_step text) returns void
language plpgsql security definer set search_path = public as $$
declare b bids; f uuid;
begin
  select * into b from bids where id = p_bid;
  if b.id is null then raise exception 'Offer not found'; end if;
  select farmer into f from lots where id = b.lot;
  if p_step = 'reject' and f = auth.uid() and b.status = 'pending' then
    update bids set status = 'rejected' where id = p_bid;
  elsif p_step = 'withdraw' and b.buyer = auth.uid() and b.status = 'pending' then
    update bids set status = 'withdrawn' where id = p_bid;
  elsif p_step = 'delivered' and f = auth.uid() and b.status = 'accepted' then
    update bids set delivered_at = coalesce(delivered_at, now()) where id = p_bid;
  elsif p_step = 'paid' and b.buyer = auth.uid() and b.status = 'accepted' then
    update bids set paid_at = coalesce(paid_at, now()) where id = p_bid;
  else
    raise exception 'Not allowed';
  end if;
end $$;

-- ---------- Sensor box: send a reading, get any valve command ----------
-- Called by the ESP32 with the public (anon) key and its own device token.
create or replace function public.device_sync(p_token text, r jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = public as $$
declare d devices; c valve_cmds;
begin
  select * into d from devices where token = p_token;
  if d.id is null then raise exception 'Unknown device'; end if;
  update devices set last_seen = now() where id = d.id;
  if r ? 'm' or r ? 'n' or r ? 't' then
    insert into readings(owner, device, m, t, h, n, p, k, ph, ec, source)
    values (d.owner, d.id, (r->>'m')::real, (r->>'t')::real, (r->>'h')::real, (r->>'n')::real,
            (r->>'p')::real, (r->>'k')::real, (r->>'ph')::real, (r->>'ec')::real, 'device');
  end if;
  select * into c from valve_cmds where owner = d.owner and done_at is null order by created_at desc limit 1;
  if c.id is null then return jsonb_build_object('cmd', false); end if;
  update valve_cmds set done_at = now() where owner = d.owner and done_at is null;
  return jsonb_build_object('cmd', true, 'open', c.open, 'minutes', c.minutes);
end $$;

-- ---------- Crop passport, built from the database (not typed by the farmer at sale time) ----------
create or replace function public.get_passport(p_lot uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare l lots; pr profiles; v_sow date; v_from date; res jsonb;
begin
  select * into l from lots where id = p_lot;
  if l.id is null then return null; end if;
  if not (l.status = 'open' or l.farmer = auth.uid() or exists (select 1 from bids where lot = l.id and buyer = auth.uid())) then
    return null;
  end if;
  select * into pr from profiles where id = l.farmer;
  select max(on_date) into v_sow from farm_events where owner = l.farmer and kind = 'sow' and on_date <= l.harvest_date;
  v_from := coalesce(v_sow, l.harvest_date - 150);
  select jsonb_build_object(
    'lot', l.id, 'crop', l.crop, 'harvest_date', l.harvest_date, 'sow_date', v_sow,
    'farmer', jsonb_build_object('name', pr.name, 'village', pr.village, 'district', pr.district,
       'member_since', pr.created_at,
       'rating', (select round(avg(stars)::numeric, 1) from ratings where to_id = l.farmer),
       'ratings', (select count(*) from ratings where to_id = l.farmer),
       'deals', (select count(*) from bids b join lots x on x.id = b.lot where x.farmer = l.farmer and b.status = 'accepted')),
    'sprays', coalesce((select jsonb_agg(jsonb_build_object('date', on_date, 'item', item, 'qty', qty, 'unit', unit,
         'phi_days', phi_days, 'days_before_harvest', l.harvest_date - on_date,
         'safe', (l.harvest_date - on_date) >= phi_days, 'photo', photo != '') order by on_date)
       from farm_events where owner = l.farmer and kind = 'spray' and on_date between v_from and l.harvest_date), '[]'),
    'fertilizer', coalesce((select jsonb_agg(jsonb_build_object('date', on_date, 'item', item, 'qty', qty, 'unit', unit) order by on_date)
       from farm_events where owner = l.farmer and kind = 'fertilizer' and on_date between v_from and l.harvest_date), '[]'),
    'irrigation', jsonb_build_object(
       'times', (select count(*) from valve_cmds where owner = l.farmer and open and created_at::date between v_from and l.harvest_date),
       'auto', (select count(*) from valve_cmds where owner = l.farmer and open and why = 'auto' and created_at::date between v_from and l.harvest_date)),
    'sensor', (select jsonb_build_object('readings', count(*), 'days', count(distinct at::date),
         'device_readings', count(*) filter (where source = 'device'),
         'avg_moisture', round(avg(m)::numeric, 0), 'min_moisture', round(min(m)::numeric, 0),
         'avg_n', round(avg(n)::numeric, 0), 'avg_p', round(avg(p)::numeric, 0), 'avg_k', round(avg(k)::numeric, 0),
         'avg_ph', round(avg(ph)::numeric, 1), 'first', min(at), 'last', max(at))
       from readings where owner = l.farmer and at::date between v_from and l.harvest_date),
    'all_sprays_safe', not exists (select 1 from farm_events where owner = l.farmer and kind = 'spray'
         and on_date between v_from and l.harvest_date and (l.harvest_date - on_date) < phi_days)
  ) into res;
  return res;
end $$;

-- Public view of farmer ratings for listings
create or replace function public.farmer_score(p_farmer uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('rating', round(avg(stars)::numeric, 1), 'count', count(*)) from ratings where to_id = p_farmer;
$$;

revoke all on function public.device_sync(text, jsonb) from public;
grant execute on function public.device_sync(text, jsonb) to anon, authenticated;
grant execute on function public.owns_lot(uuid), public.bid_on(uuid), public.can_bid(uuid), public.accept_bid(uuid), public.bid_step(uuid, text), public.get_passport(uuid), public.farmer_score(uuid), public.has_deal(uuid) to authenticated;


-- ---------- API access (row level security above still decides what each person can see) ----------
grant usage on schema public to anon, authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant usage, select on all sequences in schema public to authenticated;
revoke all on all tables in schema public from anon;

-- ---------- Live updates ----------
do $$ begin
  begin alter publication supabase_realtime add table public.lots; exception when others then null; end;
  begin alter publication supabase_realtime add table public.bids; exception when others then null; end;
  begin alter publication supabase_realtime add table public.readings; exception when others then null; end;
  begin alter publication supabase_realtime add table public.valve_cmds; exception when others then null; end;
end $$;

-- ---------- Photo storage ----------
insert into storage.buckets (id, name, public) values ('photos', 'photos', true) on conflict (id) do nothing;
drop policy if exists photos_read on storage.objects;
drop policy if exists photos_write on storage.objects;
drop policy if exists photos_delete on storage.objects;
create policy photos_read on storage.objects for select using (bucket_id = 'photos');
create policy photos_write on storage.objects for insert to authenticated
  with check (bucket_id = 'photos' and (storage.foldername(name))[1] = auth.uid()::text);
create policy photos_delete on storage.objects for delete to authenticated
  using (bucket_id = 'photos' and (storage.foldername(name))[1] = auth.uid()::text);
