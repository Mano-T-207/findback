-- FindBack schema. Run once in Supabase > SQL Editor.
create table profiles(id uuid primary key references auth.users on delete cascade,
 role text not null default 'student' check(role in('student','admin')),
 name text, student_id text, department text, year text, email text, phone text,
 must_change boolean default false, created_at timestamptz default now());
create function is_admin() returns boolean language sql security definer stable set search_path=public as
$$ select exists(select 1 from profiles where id=auth.uid() and role='admin') $$;
create function handle_new_user() returns trigger language plpgsql security definer set search_path=public as
$$ begin insert into profiles(id,name,student_id,department,year,email,phone) values(new.id,
 new.raw_user_meta_data->>'name',new.raw_user_meta_data->>'student_id',new.raw_user_meta_data->>'department',
 new.raw_user_meta_data->>'year',new.email,new.raw_user_meta_data->>'phone'); return new; end $$;
create trigger on_auth_user after insert on auth.users for each row execute function handle_new_user();
create function clear_must_change() returns void language sql security definer set search_path=public as
$$ update profiles set must_change=false where id=auth.uid() $$;

create table items(id uuid primary key default gen_random_uuid(), kind text check(kind in('lost','found')),
 name text not null, category text, description text, event_date date, location text, image_url text,
 status text not null default 'Pending Verification', reporter_id uuid references profiles default auth.uid(),
 created_at timestamptz default now());
create table item_private(item_id uuid primary key references items on delete cascade, info text);
create table claims(id uuid primary key default gen_random_uuid(), item_id uuid references items on delete cascade,
 claimant_id uuid references profiles default auth.uid(), proof text not null,
 status text not null default 'Claim Submitted', created_at timestamptz default now());
create table slots(id uuid primary key default gen_random_uuid(), day date not null, label text not null,
 capacity int not null default 1, enabled boolean default true, unique(day,label));
create table bookings(id uuid primary key default gen_random_uuid(), code text unique, claim_id uuid references claims,
 slot_id uuid references slots, student_id uuid references profiles default auth.uid(),
 status text default 'Pending', created_at timestamptz default now());
create table notifications(id uuid primary key default gen_random_uuid(), user_id uuid references profiles,
 msg text, read boolean default false, created_at timestamptz default now());
create table activity(id uuid primary key default gen_random_uuid(), actor uuid default auth.uid(), msg text,
 created_at timestamptz default now());

alter table profiles enable row level security; alter table items enable row level security;
alter table item_private enable row level security; alter table claims enable row level security;
alter table slots enable row level security; alter table bookings enable row level security;
alter table notifications enable row level security; alter table activity enable row level security;

create policy p_sel on profiles for select using(id=auth.uid() or is_admin());
create policy p_upd on profiles for update using(id=auth.uid());
revoke update on profiles from authenticated, anon;
grant update(name,department,year,phone) on profiles to authenticated;

create policy i_sel on items for select using(status in('Verified','Possible Match','Claim Submitted','Approved','Return Scheduled')
 or reporter_id=auth.uid() or is_admin());
create policy i_ins on items for insert with check(reporter_id=auth.uid() and status='Pending Verification');
create policy i_upd on items for update using(is_admin());
create policy ip_sel on item_private for select using(is_admin() or exists(select 1 from items where id=item_id and reporter_id=auth.uid()));
create policy ip_ins on item_private for insert with check(exists(select 1 from items where id=item_id and reporter_id=auth.uid()));

create policy c_sel on claims for select using(claimant_id=auth.uid() or is_admin());
create policy c_ins on claims for insert with check(claimant_id=auth.uid() and status='Claim Submitted');
create policy c_upd on claims for update using(is_admin());
create function on_claim() returns trigger language plpgsql security definer set search_path=public as
$$ begin update items set status='Claim Submitted' where id=new.item_id and status in('Verified','Possible Match'); return new; end $$;
create trigger t_claim after insert on claims for each row execute function on_claim();

create policy s_sel on slots for select to authenticated using(true);
create policy s_all on slots for all using(is_admin()) with check(is_admin());
create policy b_sel on bookings for select using(student_id=auth.uid() or is_admin());
create policy b_upd on bookings for update using(is_admin());
create policy n_sel on notifications for select using(user_id=auth.uid());
create policy n_upd on notifications for update using(user_id=auth.uid());
create policy n_ins on notifications for insert with check(is_admin());
create policy a_sel on activity for select using(is_admin());
create policy a_ins on activity for insert with check(is_admin());

create function slot_availability() returns table(id uuid, day date, label text, capacity int, enabled boolean, booked int)
language sql security definer set search_path=public as
$$ select s.id,s.day,s.label,s.capacity,s.enabled,(select count(*)::int from bookings b where b.slot_id=s.id and b.status in('Pending','Confirmed'))
   from slots s where s.day>=current_date order by s.day,s.label $$;

create function book_slot(p_claim uuid, p_slot uuid) returns text language plpgsql security definer set search_path=public as $$
declare s slots; c claims; v_code text;
begin
 select * into c from claims where id=p_claim and claimant_id=auth.uid() and status='Approved';
 if not found then raise exception 'Claim is not approved'; end if;
 if exists(select 1 from bookings where claim_id=p_claim and status in('Pending','Confirmed')) then raise exception 'Already booked'; end if;
 select * into s from slots where id=p_slot and enabled and day>=current_date for update;
 if not found then raise exception 'Slot unavailable'; end if;
 if (select count(*) from bookings where slot_id=p_slot and status in('Pending','Confirmed'))>=s.capacity then raise exception 'Slot is full'; end if;
 v_code:='FB-'||upper(substr(md5(random()::text||clock_timestamp()::text),1,6));
 insert into bookings(code,claim_id,slot_id,student_id) values(v_code,p_claim,p_slot,auth.uid());
 update items set status='Return Scheduled' where id=c.item_id;
 return v_code;
end $$;

create function cancel_booking(p_id uuid) returns void language plpgsql security definer set search_path=public as $$
declare b bookings; sl slots;
begin
 select * into b from bookings where id=p_id and student_id=auth.uid() and status in('Pending','Confirmed');
 if not found then raise exception 'Cannot cancel'; end if;
 select * into sl from slots where id=b.slot_id;
 if sl.day<=current_date then raise exception 'Cancellation closes on the day of the slot'; end if;
 update bookings set status='Cancelled' where id=p_id;
 update items set status='Approved' where id=(select item_id from claims where id=b.claim_id);
end $$;

insert into storage.buckets(id,name,public) values('items','items',true) on conflict do nothing;
create policy img_up on storage.objects for insert to authenticated
 with check(bucket_id='items' and (storage.foldername(name))[1]=auth.uid()::text);

-- ADMIN SETUP: 1) Supabase > Authentication > Users > Add user (email admin@findback.edu, password admin@123,
-- tick Auto-confirm). 2) Run:
-- update profiles set role='admin', must_change=true, name='Administrator' where email='admin@findback.edu';
