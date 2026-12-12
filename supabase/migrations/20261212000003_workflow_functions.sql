-- CBO Portal: pricing, onboarding and cycle workflow functions.
-- Every function checks the caller's role itself (security definer).

-- ============ Pricing ============
-- Slab unit price for a community total quantity. Below the first slab, the first slab applies; no slabs = MRP.
create or replace function public.slab_unit_price(p_product uuid, p_total int) returns numeric
language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select s.unit_price from public.slab_price s where s.product_id = p_product and s.min_qty <= greatest(p_total,1)
      order by s.min_qty desc limit 1),
    (select s.unit_price from public.slab_price s where s.product_id = p_product order by s.min_qty limit 1),
    (select p.mrp from public.product p where p.id = p_product))
$$;

-- What a household pays per unit: slab price + operator share of the saving against MRP.
create or replace function public.household_unit_price(p_mrp numeric, p_slab numeric, p_share_pct numeric) returns numeric
language sql immutable set search_path = '' as $$
  select round(p_slab + (p_share_pct / 100.0) * greatest(p_mrp - p_slab, 0), 2)
$$;

create or replace function public.require_admin() returns uuid
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Only the community manager can do this'; end if;
  return public.app_community();
end $$;

create or replace function public.open_cycle_id(p_community uuid) returns uuid
language sql stable security definer set search_path = '' as $$
  select c.id from public.cycle c where c.community_id = p_community and c.status = 'open' order by c.number desc limit 1
$$;

-- ============ Household catalogue (hides slab prices and operator share) ============
create or replace function public.household_catalogue()
returns table (product_id uuid, category text, name text, pack text, mrp numeric, image_url text, moq int,
               stock_left int, community_qty int, my_qty int, price_now numeric,
               next_slab_qty int, price_at_next_slab numeric, best_price numeric)
language plpgsql stable security definer set search_path = '' as $$
declare v_hh uuid := public.app_household(); v_comm uuid := public.app_community(); v_cycle uuid; v_share numeric;
begin
  if v_hh is null then raise exception 'Household login required'; end if;
  v_cycle := public.open_cycle_id(v_comm);
  select c.operator_share_pct into v_share from public.community c where c.id = v_comm;
  return query
  with totals as (
    select l.product_id, sum(l.qty)::int as qty from public.order_line l
      join public.household_order o on o.id = l.order_id
     where o.cycle_id = v_cycle and o.status <> 'cancelled' group by l.product_id),
  mine as (
    select l.product_id, l.qty from public.order_line l join public.household_order o on o.id = l.order_id
     where o.cycle_id = v_cycle and o.household_id = v_hh)
  select p.id, c.name, p.name, p.pack, p.mrp, p.image_url, p.moq,
         case when p.stock is null then null else greatest(p.stock - coalesce(t.qty,0),0) end,
         coalesce(t.qty,0), coalesce(m.qty,0),
         public.household_unit_price(p.mrp, public.slab_unit_price(p.id, coalesce(t.qty,0)), v_share),
         ns.min_qty,
         case when ns.min_qty is null then null else public.household_unit_price(p.mrp, ns.unit_price, v_share) end,
         public.household_unit_price(p.mrp, coalesce((select min(s.unit_price) from public.slab_price s where s.product_id = p.id), p.mrp), v_share)
    from public.product p
    join public.vendor v on v.id = p.vendor_id and v.community_id = v_comm and v.status = 'active'
    join public.category c on c.id = p.category_id
    left join totals t on t.product_id = p.id
    left join mine m on m.product_id = p.id
    left join lateral (select s.min_qty, s.unit_price from public.slab_price s
                        where s.product_id = p.id and s.min_qty > greatest(coalesce(t.qty,0),1)
                        order by s.min_qty limit 1) ns on true
   where p.active
   order by c.name, p.name;
end $$;

-- Set a cart quantity (0 removes). Only while the cycle is open and before cut-off.
create or replace function public.set_cart_qty(p_product uuid, p_qty int) returns void
language plpgsql security definer set search_path = '' as $$
declare v_hh uuid := public.app_household(); v_comm uuid := public.app_community(); v_cycle public.cycle; v_order uuid; v_moq int;
begin
  if v_hh is null then raise exception 'Household login required'; end if;
  if (select status from public.household where id = v_hh) <> 'active' then raise exception 'Household is not active'; end if;
  select * into v_cycle from public.cycle where id = public.open_cycle_id(v_comm);
  if v_cycle.id is null or now() >= v_cycle.cutoff_at then raise exception 'Ordering is closed for this cycle'; end if;
  select p.moq into v_moq from public.product p join public.vendor v on v.id = p.vendor_id
   where p.id = p_product and p.active and v.community_id = v_comm and v.status = 'active';
  if v_moq is null then raise exception 'Product not available'; end if;
  if p_qty < 0 or p_qty > 999 then raise exception 'Invalid quantity'; end if;
  insert into public.household_order (cycle_id, household_id) values (v_cycle.id, v_hh)
    on conflict (cycle_id, household_id) do update set updated_at = now()
    returning id into v_order;
  if (select status from public.household_order where id = v_order) = 'cancelled' then
    update public.household_order set status = 'draft', submitted_at = null where id = v_order;
  end if;
  if p_qty = 0 then
    delete from public.order_line where order_id = v_order and product_id = p_product;
  else
    insert into public.order_line (order_id, product_id, qty) values (v_order, p_product, p_qty)
      on conflict (order_id, product_id) do update set qty = excluded.qty;
  end if;
end $$;

-- Place (submit) the cart. Only submitted orders are included at cut-off.
create or replace function public.submit_order() returns void
language plpgsql security definer set search_path = '' as $$
declare v_hh uuid := public.app_household(); v_cycle public.cycle; v_n int;
begin
  if v_hh is null then raise exception 'Household login required'; end if;
  select * into v_cycle from public.cycle where id = public.open_cycle_id(public.app_community());
  if v_cycle.id is null or now() >= v_cycle.cutoff_at then raise exception 'Ordering is closed for this cycle'; end if;
  select count(*) into v_n from public.order_line l join public.household_order o on o.id = l.order_id
   where o.cycle_id = v_cycle.id and o.household_id = v_hh;
  if v_n = 0 then raise exception 'Your cart is empty'; end if;
  update public.household_order set status = 'submitted', submitted_at = now()
   where cycle_id = v_cycle.id and household_id = v_hh;
end $$;

create or replace function public.withdraw_order() returns void
language plpgsql security definer set search_path = '' as $$
declare v_hh uuid := public.app_household(); v_cycle public.cycle;
begin
  select * into v_cycle from public.cycle where id = public.open_cycle_id(public.app_community());
  if v_hh is null or v_cycle.id is null or now() >= v_cycle.cutoff_at then raise exception 'Ordering is closed for this cycle'; end if;
  update public.household_order set status = 'draft', submitted_at = null where cycle_id = v_cycle.id and household_id = v_hh;
end $$;

-- Household dashboard numbers
create or replace function public.household_summary()
returns table (household_code text, flat_number text, total_saving numeric, total_spent numeric,
               deposit_balance numeric, bills_due numeric, cycles_ordered int)
language sql stable security definer set search_path = '' as $$
  select h.code, h.flat_number,
    coalesce((select sum(b.saving) from public.household_bill b where b.household_id = h.id and b.status = 'paid'),0),
    coalesce((select sum(b.amount) from public.household_bill b where b.household_id = h.id and b.status = 'paid'),0),
    coalesce((select sum(case d.kind when 'received' then d.amount when 'refunded' then -d.amount else d.amount end)
                from public.deposit d where d.household_id = h.id),0),
    coalesce((select sum(b.amount) from public.household_bill b where b.household_id = h.id and b.status = 'due'),0),
    (select count(*)::int from public.household_bill b where b.household_id = h.id)
  from public.household h where h.id = public.app_household()
$$;

-- ============ Onboarding (Admin) ============
create or replace function public.admin_add_household(p_code text, p_flat text, p_floor text, p_person text, p_email text, p_phone text)
returns text language plpgsql security definer set search_path = '' as $$
declare v_comm uuid := public.require_admin(); v_id uuid; v_code text;
begin
  insert into public.household (community_id, code, flat_number, floor, person_in_charge, email, phone)
  values (v_comm, trim(p_code), trim(p_flat), nullif(trim(p_floor),''), trim(p_person), lower(trim(p_email)), nullif(trim(p_phone),''))
  returning id into v_id;
  insert into public.member_invite (community_id, email, role, household_id) values (v_comm, lower(trim(p_email)), 'household', v_id)
  returning code into v_code;
  return v_code;
end $$;

create or replace function public.admin_add_vendor(p_code text, p_name text, p_contact text, p_email text, p_phone text, p_gstin text, p_payout text)
returns text language plpgsql security definer set search_path = '' as $$
declare v_comm uuid := public.require_admin(); v_id uuid; v_code text;
begin
  insert into public.vendor (community_id, code, name, contact_name, email, phone, gstin, payout_details)
  values (v_comm, trim(p_code), trim(p_name), nullif(trim(p_contact),''), lower(trim(p_email)), nullif(trim(p_phone),''), nullif(trim(p_gstin),''), nullif(trim(p_payout),''))
  returning id into v_id;
  insert into public.member_invite (community_id, email, role, vendor_id) values (v_comm, lower(trim(p_email)), 'vendor', v_id)
  returning code into v_code;
  return v_code;
end $$;

create or replace function public.admin_add_manager(p_email text) returns text
language plpgsql security definer set search_path = '' as $$
declare v_comm uuid := public.require_admin(); v_code text;
begin
  insert into public.member_invite (community_id, email, role) values (v_comm, lower(trim(p_email)), 'admin') returning code into v_code;
  return v_code;
end $$;

-- New invite code (e.g. lost code, or email changed). Cancels earlier open invites for that household/vendor.
create or replace function public.admin_reissue_invite(p_household uuid, p_vendor uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare v_comm uuid := public.require_admin(); v_email text; v_code text;
begin
  if p_household is not null then
    select email into v_email from public.household where id = p_household and community_id = v_comm;
    delete from public.member_invite where household_id = p_household and used_at is null;
    insert into public.member_invite (community_id, email, role, household_id) values (v_comm, v_email, 'household', p_household) returning code into v_code;
  else
    select email into v_email from public.vendor where id = p_vendor and community_id = v_comm;
    delete from public.member_invite where vendor_id = p_vendor and used_at is null;
    insert into public.member_invite (community_id, email, role, vendor_id) values (v_comm, v_email, 'vendor', p_vendor) returning code into v_code;
  end if;
  if v_email is null then raise exception 'Not found'; end if;
  return v_code;
end $$;

-- ============ Cycle workflow (Admin) ============
create or replace function public.admin_open_cycle(p_cutoff timestamptz) returns uuid
language plpgsql security definer set search_path = '' as $$
declare v_comm uuid := public.require_admin(); v_id uuid; v_no int;
begin
  if exists (select 1 from public.cycle where community_id = v_comm and status not in ('closed','cancelled')) then
    raise exception 'Finish or cancel the current cycle first';
  end if;
  if p_cutoff <= now() then raise exception 'Cut-off must be in the future'; end if;
  select coalesce(max(number),0)+1 into v_no from public.cycle where community_id = v_comm;
  insert into public.cycle (community_id, number, cutoff_at) values (v_comm, v_no, p_cutoff) returning id into v_id;
  return v_id;
end $$;

create or replace function public.admin_set_cutoff(p_cycle uuid, p_cutoff timestamptz) returns void
language plpgsql security definer set search_path = '' as $$
declare v_comm uuid := public.require_admin();
begin
  update public.cycle set cutoff_at = p_cutoff where id = p_cycle and community_id = v_comm and status = 'open';
  if not found then raise exception 'Cycle is not open'; end if;
end $$;

-- Cut-off: stop ordering, consolidate submitted orders, create draft POs at the slab reached.
create or replace function public.admin_cutoff_and_consolidate(p_cycle uuid) returns int
language plpgsql security definer set search_path = '' as $$
declare v_comm uuid := public.require_admin(); v_c public.cycle; r record; v_po uuid; v_n int := 0;
begin
  select * into v_c from public.cycle where id = p_cycle and community_id = v_comm for update;
  if v_c.status <> 'open' then raise exception 'Cycle is not open'; end if;
  update public.cycle set status = 'cut_off', cutoff_at = least(cutoff_at, now()) where id = p_cycle;
  update public.household_order set status = 'cancelled' where cycle_id = p_cycle and status = 'draft';
  -- products cancelled by a shortfall decision are removed from orders
  delete from public.order_line l using public.household_order o, public.shortfall_notice s
   where o.id = l.order_id and o.cycle_id = p_cycle and s.cycle_id = p_cycle and s.product_id = l.product_id and s.resolution = 'cancelled';
  for r in
    select p.vendor_id, l.product_id, p.mrp, sum(l.qty)::int as qty
      from public.order_line l join public.household_order o on o.id = l.order_id join public.product p on p.id = l.product_id
     where o.cycle_id = p_cycle and o.status = 'submitted'
     group by p.vendor_id, l.product_id, p.mrp
  loop
    insert into public.purchase_order (cycle_id, vendor_id, po_number)
    values (p_cycle, r.vendor_id, 'PO-' || v_c.number || '-' || (select code from public.vendor where id = r.vendor_id))
    on conflict (cycle_id, vendor_id) do update set po_number = excluded.po_number
    returning id into v_po;
    insert into public.po_line (po_id, product_id, qty_ordered, unit_price, mrp)
    values (v_po, r.product_id, r.qty, public.slab_unit_price(r.product_id, r.qty), r.mrp);
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

-- Issue POs: vendors can see them; an email notice is prepared for each vendor.
create or replace function public.admin_issue_pos(p_cycle uuid) returns int
language plpgsql security definer set search_path = '' as $$
declare v_comm uuid := public.require_admin(); r record; v_body text; v_n int := 0; v_cno int;
begin
  select number into v_cno from public.cycle where id = p_cycle and community_id = v_comm and status = 'cut_off';
  if v_cno is null then raise exception 'Cycle must be at cut-off'; end if;
  for r in select po.id, po.po_number, v.email, v.name from public.purchase_order po join public.vendor v on v.id = po.vendor_id
            where po.cycle_id = p_cycle and po.status = 'draft' loop
    select string_agg(p.name || ' (' || p.pack || ') x ' || l.qty_ordered || ' @ Rs ' || l.unit_price, E'\n' order by p.name)
      into v_body from public.po_line l join public.product p on p.id = l.product_id where l.po_id = r.id;
    update public.purchase_order set status = 'issued', issued_at = now() where id = r.id;
    insert into public.notice (community_id, to_email, subject, body, kind, related_id)
    values (v_comm, r.email, 'Purchase order ' || r.po_number,
            'Dear ' || r.name || E',\n\nPlease supply the following for cycle ' || v_cno || E':\n\n' || v_body ||
            E'\n\nPrices include GST. Please acknowledge this order in the vendor portal.\n', 'po_issued', r.id);
    v_n := v_n + 1;
  end loop;
  update public.cycle set status = 'po_issued' where id = p_cycle;
  return v_n;
end $$;

-- Vendor: acknowledge PO / mark dispatched-delivered / report a shortfall before cut-off
create or replace function public.vendor_update_po(p_po uuid, p_action text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_vendor uuid := public.app_vendor();
begin
  if v_vendor is null then raise exception 'Vendor login required'; end if;
  if p_action = 'acknowledge' then
    update public.purchase_order set status = 'acknowledged', acknowledged_at = now() where id = p_po and vendor_id = v_vendor and status = 'issued';
  elsif p_action = 'delivered' then
    update public.purchase_order set status = 'delivered', delivered_at = now() where id = p_po and vendor_id = v_vendor and status in ('issued','acknowledged');
  else raise exception 'Unknown action'; end if;
  if not found then raise exception 'This PO cannot be updated now'; end if;
end $$;

create or replace function public.vendor_report_shortfall(p_product uuid, p_available int, p_note text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_vendor uuid := public.app_vendor(); v_cycle uuid;
begin
  if v_vendor is null or not exists (select 1 from public.product where id = p_product and vendor_id = v_vendor) then
    raise exception 'Not your product'; end if;
  v_cycle := public.open_cycle_id(public.app_community());
  if v_cycle is null then raise exception 'No open cycle'; end if;
  insert into public.shortfall_notice (cycle_id, product_id, vendor_id, available_qty, note) values (v_cycle, p_product, v_vendor, p_available, p_note);
  update public.product set stock = p_available, updated_at = now() where id = p_product;
end $$;

-- Admin: record inspection for one PO line
create or replace function public.admin_record_receipt(p_line uuid, p_delivered int, p_accepted int, p_note text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_comm uuid := public.require_admin();
begin
  if p_accepted > p_delivered or p_accepted < 0 then raise exception 'Accepted cannot exceed delivered'; end if;
  update public.po_line l set qty_delivered = p_delivered, qty_accepted = p_accepted,
         qty_rejected = p_delivered - p_accepted, rejection_note = nullif(trim(p_note),'')
    from public.purchase_order po join public.cycle c on c.id = po.cycle_id
   where l.id = p_line and po.id = l.po_id and c.community_id = v_comm and po.status in ('issued','acknowledged','delivered');
  if not found then raise exception 'This line cannot be updated now'; end if;
  update public.cycle c set status = 'receiving' from public.po_line l join public.purchase_order po on po.id = l.po_id
   where l.id = p_line and c.id = po.cycle_id and c.status = 'po_issued';
end $$;

create or replace function public.admin_accept_po(p_po uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare v_comm uuid := public.require_admin();
begin
  if exists (select 1 from public.po_line where po_id = p_po and qty_accepted is null) then
    raise exception 'Record the inspection for every item first'; end if;
  update public.purchase_order po set status = 'accepted', accepted_at = now()
    from public.cycle c where po.id = p_po and c.id = po.cycle_id and c.community_id = v_comm and po.status in ('issued','acknowledged','delivered');
  if not found then raise exception 'This PO cannot be accepted now'; end if;
end $$;

-- Bills: accepted quantity is shared out to households in order of submission; billed at the PO slab price plus operator share.
create or replace function public.admin_generate_bills(p_cycle uuid) returns int
language plpgsql security definer set search_path = '' as $$
declare v_comm uuid := public.require_admin(); v_share numeric; r record; v_left int; v_give int; v_n int := 0; pl record;
begin
  if not exists (select 1 from public.cycle where id = p_cycle and community_id = v_comm and status in ('po_issued','receiving')) then
    raise exception 'Cycle is not ready for billing'; end if;
  if exists (select 1 from public.purchase_order where cycle_id = p_cycle and status not in ('accepted','cancelled')) then
    raise exception 'Accept or cancel every PO first'; end if;
  select operator_share_pct into v_share from public.community where id = v_comm;
  for pl in select l.product_id, l.qty_accepted, l.unit_price, l.mrp from public.po_line l join public.purchase_order po on po.id = l.po_id
             where po.cycle_id = p_cycle and po.status = 'accepted' loop
    v_left := coalesce(pl.qty_accepted,0);
    for r in select ol.id, ol.qty from public.order_line ol join public.household_order o on o.id = ol.order_id
              where o.cycle_id = p_cycle and o.status = 'submitted' and ol.product_id = pl.product_id
              order by o.submitted_at, o.id loop
      v_give := least(r.qty, v_left); v_left := v_left - v_give;
      update public.order_line set qty_accepted = v_give, unit_price = public.household_unit_price(pl.mrp, pl.unit_price, v_share) where id = r.id;
    end loop;
  end loop;
  insert into public.household_bill (order_id, household_id, cycle_id, amount, mrp_total, saving)
  select o.id, o.household_id, p_cycle, sum(ol.qty_accepted * ol.unit_price), sum(ol.qty_accepted * p.mrp),
         sum(ol.qty_accepted * p.mrp) - sum(ol.qty_accepted * ol.unit_price)
    from public.household_order o join public.order_line ol on ol.order_id = o.id join public.product p on p.id = ol.product_id
   where o.cycle_id = p_cycle and o.status = 'submitted' and coalesce(ol.qty_accepted,0) > 0
   group by o.id, o.household_id
  on conflict (order_id) do nothing;
  get diagnostics v_n = row_count;
  update public.cycle set status = 'billed' where id = p_cycle;
  return v_n;
end $$;

-- Until the payment gateway is added, the manager records household payments.
create or replace function public.admin_record_bill_payment(p_bill uuid, p_method text, p_reference text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_comm uuid := public.require_admin();
begin
  update public.household_bill b set status = 'paid', paid_method = p_method, paid_reference = nullif(trim(p_reference),''), paid_at = now()
    from public.cycle c where b.id = p_bill and c.id = b.cycle_id and c.community_id = v_comm and b.status = 'due';
  if not found then raise exception 'Bill is not due'; end if;
end $$;

create or replace function public.admin_record_vendor_payout(p_po uuid, p_amount numeric, p_method text, p_reference text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_comm uuid := public.require_admin();
begin
  if not exists (select 1 from public.purchase_order po join public.cycle c on c.id = po.cycle_id
                  where po.id = p_po and c.community_id = v_comm and po.status = 'accepted') then
    raise exception 'PO must be accepted before payment'; end if;
  insert into public.vendor_payout (po_id, amount, method, reference) values (p_po, p_amount, p_method, p_reference);
  update public.purchase_order set status = 'paid' where id = p_po;
end $$;

create or replace function public.admin_record_distribution(p_order uuid, p_received_by text, p_note text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_comm uuid := public.require_admin();
begin
  if not exists (select 1 from public.household_order o join public.cycle c on c.id = o.cycle_id where o.id = p_order and c.community_id = v_comm) then
    raise exception 'Order not found'; end if;
  insert into public.distribution (order_id, received_by, note) values (p_order, p_received_by, p_note)
  on conflict (order_id) do update set received_by = excluded.received_by, note = excluded.note, handed_over_at = now();
end $$;

create or replace function public.admin_close_cycle(p_cycle uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare v_comm uuid := public.require_admin();
begin
  update public.cycle set status = 'closed' where id = p_cycle and community_id = v_comm and status = 'billed';
  if not found then raise exception 'Only a billed cycle can be closed'; end if;
end $$;

create or replace function public.admin_cancel_cycle(p_cycle uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare v_comm uuid := public.require_admin();
begin
  update public.cycle set status = 'cancelled' where id = p_cycle and community_id = v_comm and status in ('open','cut_off');
  if not found then raise exception 'Only an open or cut-off cycle can be cancelled'; end if;
  update public.purchase_order set status = 'cancelled' where cycle_id = p_cycle;
  update public.household_order set status = 'cancelled' where cycle_id = p_cycle;
end $$;

-- Admin cycle overview: per product totals and slab reached (live during the open cycle)
create or replace function public.admin_cycle_products(p_cycle uuid)
returns table (product_id uuid, vendor_code text, category text, name text, pack text, mrp numeric, stock int,
               total_qty int, households int, slab_price numeric, next_slab_qty int, near_slab boolean)
language plpgsql stable security definer set search_path = '' as $$
declare v_comm uuid := public.require_admin(); v_thr numeric;
begin
  select near_slab_threshold_pct into v_thr from public.community where id = v_comm;
  return query
  with t as (
    select l.product_id, sum(l.qty)::int qty, count(distinct o.household_id)::int hh
      from public.order_line l join public.household_order o on o.id = l.order_id
     where o.cycle_id = p_cycle and o.status = 'submitted' group by l.product_id)
  select p.id, v.code, c.name, p.name, p.pack, p.mrp, p.stock, t.qty, t.hh,
         public.slab_unit_price(p.id, t.qty), ns.min_qty,
         (ns.min_qty is not null and t.qty >= ns.min_qty * v_thr / 100.0)
    from t join public.product p on p.id = t.product_id join public.vendor v on v.id = p.vendor_id
    join public.category c on c.id = p.category_id
    left join lateral (select s.min_qty from public.slab_price s where s.product_id = p.id and s.min_qty > t.qty order by s.min_qty limit 1) ns on true
   where v.community_id = v_comm
   order by v.code, c.name, p.name;
end $$;

-- Operator report (admin only): what households paid vs what vendors are owed per cycle
create or replace function public.admin_cycle_money(p_cycle uuid)
returns table (billed numeric, collected numeric, vendor_due numeric, vendor_paid numeric, operator_share numeric, household_saving numeric)
language plpgsql stable security definer set search_path = '' as $$
declare v_comm uuid := public.require_admin();
begin
  if not exists (select 1 from public.cycle where id = p_cycle and community_id = v_comm) then raise exception 'Not found'; end if;
  return query select
    coalesce((select sum(amount) from public.household_bill where cycle_id = p_cycle),0),
    coalesce((select sum(amount) from public.household_bill where cycle_id = p_cycle and status = 'paid'),0),
    coalesce((select sum(l.qty_accepted * l.unit_price) from public.po_line l join public.purchase_order po on po.id = l.po_id where po.cycle_id = p_cycle and po.status in ('accepted','paid')),0),
    coalesce((select sum(vp.amount) from public.vendor_payout vp join public.purchase_order po on po.id = vp.po_id where po.cycle_id = p_cycle),0),
    coalesce((select sum(amount) from public.household_bill where cycle_id = p_cycle),0)
      - coalesce((select sum(l.qty_accepted * l.unit_price) from public.po_line l join public.purchase_order po on po.id = l.po_id where po.cycle_id = p_cycle and po.status in ('accepted','paid')),0),
    coalesce((select sum(saving) from public.household_bill where cycle_id = p_cycle),0);
end $$;

-- Lock down execution: signed-in users only (each function checks the role itself)
revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated;
revoke execute on function public.handle_new_user() from authenticated;
