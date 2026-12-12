-- CBO Portal: who can see and change what (row level security) and sign-up linking.

-- ============ Helpers ============
create or replace function public.app_profile() returns public.profile
language sql stable security definer set search_path = '' as $$
  select p.* from public.profile p where p.user_id = auth.uid() and p.active
$$;
create or replace function public.app_role() returns text
language sql stable security definer set search_path = '' as $$
  select p.role from public.profile p where p.user_id = auth.uid() and p.active
$$;
create or replace function public.app_community() returns uuid
language sql stable security definer set search_path = '' as $$
  select p.community_id from public.profile p where p.user_id = auth.uid() and p.active
$$;
create or replace function public.app_household() returns uuid
language sql stable security definer set search_path = '' as $$
  select p.household_id from public.profile p where p.user_id = auth.uid() and p.active and p.role = 'household'
$$;
create or replace function public.app_vendor() returns uuid
language sql stable security definer set search_path = '' as $$
  select p.vendor_id from public.profile p where p.user_id = auth.uid() and p.active and p.role = 'vendor'
$$;
create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select p.role = 'admin' from public.profile p where p.user_id = auth.uid() and p.active), false)
$$;

-- ============ Sign-up: link a new login to its invite ============
-- The app passes invite_code in the sign-up metadata. Without a matching open invite the sign-up is refused.
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
declare inv public.member_invite;
begin
  select * into inv from public.member_invite i
   where lower(i.email) = lower(new.email)
     and i.used_at is null
     and i.code = upper(trim(coalesce(new.raw_user_meta_data->>'invite_code','')))
   limit 1;
  if inv.id is null then
    raise exception 'No open invite for this email and code';
  end if;
  insert into public.profile (user_id, community_id, role, full_name, email, household_id, vendor_id)
  values (new.id, inv.community_id, inv.role, new.raw_user_meta_data->>'full_name', new.email, inv.household_id, inv.vendor_id);
  update public.member_invite set used_at = now() where id = inv.id;
  if inv.household_id is not null then
    update public.household set status = 'active' where id = inv.household_id and status = 'invited';
  end if;
  if inv.vendor_id is not null then
    update public.vendor set status = 'active' where id = inv.vendor_id and status = 'invited';
  end if;
  return new;
end $$;

create trigger on_auth_user_created after insert on auth.users
for each row execute function public.handle_new_user();

-- ============ Row level security ============
alter table public.community        enable row level security;
alter table public.household        enable row level security;
alter table public.deposit          enable row level security;
alter table public.vendor           enable row level security;
alter table public.category         enable row level security;
alter table public.vendor_category  enable row level security;
alter table public.member_invite    enable row level security;
alter table public.profile          enable row level security;
alter table public.product          enable row level security;
alter table public.slab_price       enable row level security;
alter table public.cycle            enable row level security;
alter table public.household_order  enable row level security;
alter table public.order_line       enable row level security;
alter table public.purchase_order   enable row level security;
alter table public.po_line          enable row level security;
alter table public.shortfall_notice enable row level security;
alter table public.household_bill   enable row level security;
alter table public.vendor_payout    enable row level security;
alter table public.distribution     enable row level security;
alter table public.notice           enable row level security;

-- community: members read; admin edits settings
-- settings include the operator share, so only the manager reads the table; others use my_community()
create policy community_admin_read on public.community for select to authenticated
  using ((select public.is_admin()) and id = (select public.app_community()));
create or replace function public.my_community() returns table (id uuid, name text, cycle_type text, deposit_amount numeric)
language sql stable security definer set search_path = '' as $$
  select c.id, c.name, c.cycle_type, c.deposit_amount from public.community c where c.id = public.app_community()
$$;
create policy community_admin_update on public.community for update to authenticated
  using ((select public.is_admin()) and id = (select public.app_community()))
  with check (id = (select public.app_community()));

-- household
create policy household_admin on public.household for all to authenticated
  using ((select public.is_admin()) and community_id = (select public.app_community()))
  with check ((select public.is_admin()) and community_id = (select public.app_community()));
create policy household_self on public.household for select to authenticated using (id = (select public.app_household()));

-- deposit
create policy deposit_admin on public.deposit for all to authenticated
  using ((select public.is_admin()) and exists (select 1 from public.household h where h.id = household_id and h.community_id = (select public.app_community())))
  with check ((select public.is_admin()) and exists (select 1 from public.household h where h.id = household_id and h.community_id = (select public.app_community())));
create policy deposit_self on public.deposit for select to authenticated using (household_id = (select public.app_household()));

-- vendor
create policy vendor_admin on public.vendor for all to authenticated
  using ((select public.is_admin()) and community_id = (select public.app_community()))
  with check ((select public.is_admin()) and community_id = (select public.app_community()));
create policy vendor_self on public.vendor for select to authenticated using (id = (select public.app_vendor()));

-- category / vendor_category
create policy category_read on public.category for select to authenticated using (community_id = (select public.app_community()));
create policy category_admin on public.category for all to authenticated
  using ((select public.is_admin()) and community_id = (select public.app_community()))
  with check ((select public.is_admin()) and community_id = (select public.app_community()));
create policy vc_read on public.vendor_category for select to authenticated
  using (exists (select 1 from public.category c where c.id = category_id and c.community_id = (select public.app_community())));
create policy vc_admin on public.vendor_category for all to authenticated
  using ((select public.is_admin()) and exists (select 1 from public.category c where c.id = category_id and c.community_id = (select public.app_community())))
  with check ((select public.is_admin()) and exists (select 1 from public.category c where c.id = category_id and c.community_id = (select public.app_community())));

-- invites: admin only
create policy invite_admin on public.member_invite for all to authenticated
  using ((select public.is_admin()) and community_id = (select public.app_community()))
  with check ((select public.is_admin()) and community_id = (select public.app_community()));

-- profile
create policy profile_self on public.profile for select to authenticated using (user_id = (select auth.uid()));
create policy profile_admin_read on public.profile for select to authenticated
  using ((select public.is_admin()) and community_id = (select public.app_community()));
create policy profile_admin_update on public.profile for update to authenticated
  using ((select public.is_admin()) and community_id = (select public.app_community()) and user_id <> (select auth.uid()))
  with check (community_id = (select public.app_community()));

-- product: admin all in community; vendor own; household reads active products (prices via functions only)
create policy product_admin on public.product for all to authenticated
  using ((select public.is_admin()) and exists (select 1 from public.vendor v where v.id = vendor_id and v.community_id = (select public.app_community())))
  with check ((select public.is_admin()) and exists (select 1 from public.vendor v where v.id = vendor_id and v.community_id = (select public.app_community())));
create policy product_vendor on public.product for all to authenticated
  using (vendor_id = (select public.app_vendor()))
  with check (vendor_id = (select public.app_vendor())
    and exists (select 1 from public.category c where c.id = category_id and c.community_id = (select public.app_community())));
create or replace function public.vendor_active_in_my_community(p_vendor uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.vendor v where v.id = p_vendor and v.community_id = public.app_community() and v.status = 'active')
$$;
create policy product_household_read on public.product for select to authenticated
  using ((select public.app_household()) is not null and active and public.vendor_active_in_my_community(vendor_id));

-- slab prices: admin and owning vendor only
create policy slab_admin on public.slab_price for all to authenticated
  using ((select public.is_admin()) and exists (select 1 from public.product p join public.vendor v on v.id = p.vendor_id where p.id = product_id and v.community_id = (select public.app_community())))
  with check ((select public.is_admin()) and exists (select 1 from public.product p join public.vendor v on v.id = p.vendor_id where p.id = product_id and v.community_id = (select public.app_community())));
create policy slab_vendor on public.slab_price for all to authenticated
  using (exists (select 1 from public.product p where p.id = product_id and p.vendor_id = (select public.app_vendor())))
  with check (exists (select 1 from public.product p where p.id = product_id and p.vendor_id = (select public.app_vendor())));

-- cycle: members read; changes through functions
create policy cycle_read on public.cycle for select to authenticated using (community_id = (select public.app_community()));

-- orders: household reads own; admin reads community; changes through functions
create policy order_self on public.household_order for select to authenticated using (household_id = (select public.app_household()));
create policy order_admin on public.household_order for select to authenticated
  using ((select public.is_admin()) and exists (select 1 from public.cycle c where c.id = cycle_id and c.community_id = (select public.app_community())));
create policy line_self on public.order_line for select to authenticated
  using (exists (select 1 from public.household_order o where o.id = order_id and o.household_id = (select public.app_household())));
create policy line_admin on public.order_line for select to authenticated
  using ((select public.is_admin()) and exists (select 1 from public.household_order o join public.cycle c on c.id = o.cycle_id where o.id = order_id and c.community_id = (select public.app_community())));

-- purchase orders
create policy po_admin on public.purchase_order for select to authenticated
  using ((select public.is_admin()) and exists (select 1 from public.cycle c where c.id = cycle_id and c.community_id = (select public.app_community())));
create policy po_vendor on public.purchase_order for select to authenticated
  using (vendor_id = (select public.app_vendor()) and status <> 'draft');
create policy pol_admin on public.po_line for select to authenticated
  using ((select public.is_admin()) and exists (select 1 from public.purchase_order po join public.cycle c on c.id = po.cycle_id where po.id = po_id and c.community_id = (select public.app_community())));
create policy pol_vendor on public.po_line for select to authenticated
  using (exists (select 1 from public.purchase_order po where po.id = po_id and po.vendor_id = (select public.app_vendor()) and po.status <> 'draft'));

-- shortfall notices
create policy sf_admin on public.shortfall_notice for all to authenticated
  using ((select public.is_admin()) and exists (select 1 from public.cycle c where c.id = cycle_id and c.community_id = (select public.app_community())))
  with check ((select public.is_admin()) and exists (select 1 from public.cycle c where c.id = cycle_id and c.community_id = (select public.app_community())));
create policy sf_vendor_read on public.shortfall_notice for select to authenticated using (vendor_id = (select public.app_vendor()));

-- bills
create policy bill_self on public.household_bill for select to authenticated using (household_id = (select public.app_household()));
create policy bill_admin on public.household_bill for select to authenticated
  using ((select public.is_admin()) and exists (select 1 from public.cycle c where c.id = cycle_id and c.community_id = (select public.app_community())));

-- vendor payouts
create policy payout_admin on public.vendor_payout for select to authenticated
  using ((select public.is_admin()) and exists (select 1 from public.purchase_order po join public.cycle c on c.id = po.cycle_id where po.id = po_id and c.community_id = (select public.app_community())));
create policy payout_vendor on public.vendor_payout for select to authenticated
  using (exists (select 1 from public.purchase_order po where po.id = po_id and po.vendor_id = (select public.app_vendor())));

-- distribution
create policy dist_admin on public.distribution for select to authenticated
  using ((select public.is_admin()) and exists (select 1 from public.household_order o join public.cycle c on c.id = o.cycle_id where o.id = order_id and c.community_id = (select public.app_community())));
create policy dist_self on public.distribution for select to authenticated
  using (exists (select 1 from public.household_order o where o.id = order_id and o.household_id = (select public.app_household())));

-- notices: admin
create policy notice_admin on public.notice for all to authenticated
  using ((select public.is_admin()) and community_id = (select public.app_community()))
  with check ((select public.is_admin()) and community_id = (select public.app_community()));

-- anonymous users get nothing
revoke all on all tables in schema public from anon;
