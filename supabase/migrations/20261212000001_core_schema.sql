-- CBO Portal: core schema (pilot)
-- Roles: admin (community manager), vendor, household. Login: email + password (Supabase Auth).
-- Access is granted only to emails the manager has invited, with a matching invite code.

create extension if not exists pgcrypto;

-- ============ Community and settings ============
create table public.community (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  cycle_type text not null default 'weekly' check (cycle_type in ('weekly','monthly')),
  operator_share_pct numeric(5,2) not null default 25.00 check (operator_share_pct between 0 and 100),
  deposit_amount numeric(12,2) not null default 3000.00 check (deposit_amount >= 0),
  near_slab_threshold_pct numeric(5,2) not null default 90.00,
  default_cutoff_dow int check (default_cutoff_dow between 0 and 6),
  default_cutoff_time time,
  reply_to_email text,
  created_at timestamptz not null default now()
);

-- ============ Households (Admin > Households) ============
create table public.household (
  id uuid primary key default gen_random_uuid(),
  community_id uuid not null references public.community(id),
  code text not null,
  flat_number text not null,
  floor text,
  person_in_charge text not null,
  email text not null,
  phone text,
  status text not null default 'invited' check (status in ('invited','active','suspended','left')),
  created_at timestamptz not null default now(),
  unique (community_id, code),
  unique (community_id, flat_number)
);
create unique index household_email_uq on public.household (community_id, lower(email));

create table public.deposit (
  id uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.household(id),
  amount numeric(12,2) not null check (amount > 0),
  kind text not null check (kind in ('received','refunded','adjusted')),
  method text,
  reference text,
  recorded_by uuid references auth.users(id) default auth.uid(),
  recorded_at timestamptz not null default now()
);

-- ============ Vendors (Admin > Vendors) ============
create table public.vendor (
  id uuid primary key default gen_random_uuid(),
  community_id uuid not null references public.community(id),
  code text not null,
  name text not null,
  contact_name text,
  email text not null,
  phone text,
  gstin text,
  payout_details text,
  status text not null default 'invited' check (status in ('invited','active','suspended')),
  created_at timestamptz not null default now(),
  unique (community_id, code)
);

create table public.category (
  id uuid primary key default gen_random_uuid(),
  community_id uuid not null references public.community(id),
  name text not null,
  unique (community_id, name)
);

create table public.vendor_category (
  vendor_id uuid not null references public.vendor(id) on delete cascade,
  category_id uuid not null references public.category(id) on delete cascade,
  priority int not null default 1 check (priority in (1,2)),
  primary key (vendor_id, category_id)
);

-- ============ Logins ============
create table public.member_invite (
  id uuid primary key default gen_random_uuid(),
  community_id uuid not null references public.community(id),
  email text not null,
  role text not null check (role in ('admin','vendor','household')),
  household_id uuid references public.household(id) on delete cascade,
  vendor_id uuid references public.vendor(id) on delete cascade,
  code text not null default upper(substr(replace(gen_random_uuid()::text,'-',''),1,8)),
  used_at timestamptz,
  created_at timestamptz not null default now(),
  check ((role='household') = (household_id is not null)),
  check ((role='vendor') = (vendor_id is not null))
);
create unique index member_invite_open_uq on public.member_invite (lower(email)) where used_at is null;

create table public.profile (
  user_id uuid primary key references auth.users(id) on delete cascade,
  community_id uuid not null references public.community(id),
  role text not null check (role in ('admin','vendor','household')),
  full_name text,
  email text not null,
  household_id uuid references public.household(id),
  vendor_id uuid references public.vendor(id),
  active boolean not null default true,
  created_at timestamptz not null default now()
);

-- ============ Inventory and slabs (Vendor section) ============
create table public.product (
  id uuid primary key default gen_random_uuid(),
  vendor_id uuid not null references public.vendor(id),
  category_id uuid not null references public.category(id),
  name text not null,
  pack text not null,
  mrp numeric(12,2) not null check (mrp > 0),
  moq int not null default 1 check (moq >= 1),
  stock int check (stock >= 0),
  image_url text,
  active boolean not null default true,
  updated_at timestamptz not null default now()
);

-- Prices include GST. min_qty/max_qty refer to the community's total units of this product in a cycle.
create table public.slab_price (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.product(id) on delete cascade,
  min_qty int not null check (min_qty >= 1),
  max_qty int check (max_qty is null or max_qty >= min_qty),
  unit_price numeric(12,2) not null check (unit_price > 0),
  unique (product_id, min_qty)
);

-- ============ Cycles and orders ============
create table public.cycle (
  id uuid primary key default gen_random_uuid(),
  community_id uuid not null references public.community(id),
  number int not null,
  opens_at timestamptz not null default now(),
  cutoff_at timestamptz not null,
  status text not null default 'open' check (status in
    ('open','cut_off','po_issued','receiving','billed','closed','cancelled')),
  created_at timestamptz not null default now(),
  unique (community_id, number)
);

create table public.household_order (
  id uuid primary key default gen_random_uuid(),
  cycle_id uuid not null references public.cycle(id),
  household_id uuid not null references public.household(id),
  status text not null default 'draft' check (status in ('draft','submitted','cancelled')),
  submitted_at timestamptz,
  updated_at timestamptz not null default now(),
  unique (cycle_id, household_id)
);

create table public.order_line (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.household_order(id) on delete cascade,
  product_id uuid not null references public.product(id),
  qty int not null check (qty > 0),
  qty_accepted int,
  unit_price numeric(12,2),          -- household price fixed at billing
  unique (order_id, product_id)
);

-- ============ Purchase orders, receiving ============
create table public.purchase_order (
  id uuid primary key default gen_random_uuid(),
  cycle_id uuid not null references public.cycle(id),
  vendor_id uuid not null references public.vendor(id),
  po_number text not null,
  status text not null default 'draft' check (status in
    ('draft','issued','acknowledged','delivered','accepted','paid','cancelled')),
  issued_at timestamptz,
  acknowledged_at timestamptz,
  delivered_at timestamptz,
  accepted_at timestamptz,
  unique (cycle_id, vendor_id),
  unique (po_number)
);

create table public.po_line (
  id uuid primary key default gen_random_uuid(),
  po_id uuid not null references public.purchase_order(id) on delete cascade,
  product_id uuid not null references public.product(id),
  qty_ordered int not null check (qty_ordered >= 0),
  unit_price numeric(12,2) not null,  -- slab price reached
  mrp numeric(12,2) not null,
  qty_delivered int,
  qty_accepted int,
  qty_rejected int,
  rejection_note text,
  unique (po_id, product_id)
);

create table public.shortfall_notice (
  id uuid primary key default gen_random_uuid(),
  cycle_id uuid not null references public.cycle(id),
  product_id uuid not null references public.product(id),
  vendor_id uuid not null references public.vendor(id),
  available_qty int not null check (available_qty >= 0),
  note text,
  resolution text not null default 'pending' check (resolution in ('pending','accepted','cancelled')),
  created_at timestamptz not null default now()
);

-- ============ Money ============
create table public.household_bill (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null unique references public.household_order(id),
  household_id uuid not null references public.household(id),
  cycle_id uuid not null references public.cycle(id),
  amount numeric(12,2) not null,
  mrp_total numeric(12,2) not null,
  saving numeric(12,2) not null,       -- shown to household, net of operator share
  status text not null default 'due' check (status in ('due','paid','waived')),
  paid_method text,                    -- 'recorded_by_manager' until the gateway is added
  paid_reference text,
  paid_at timestamptz,
  created_at timestamptz not null default now()
);

create table public.vendor_payout (
  id uuid primary key default gen_random_uuid(),
  po_id uuid not null references public.purchase_order(id),
  amount numeric(12,2) not null check (amount > 0),
  method text not null,
  reference text not null,
  paid_at timestamptz not null default now(),
  recorded_by uuid references auth.users(id) default auth.uid()
);

create table public.distribution (
  order_id uuid primary key references public.household_order(id),
  handed_over_at timestamptz not null default now(),
  received_by text,
  note text,
  recorded_by uuid references auth.users(id) default auth.uid()
);

create table public.notice (            -- emails to vendors/households (sent from the manager's mail app in the pilot)
  id uuid primary key default gen_random_uuid(),
  community_id uuid not null references public.community(id),
  to_email text not null,
  subject text not null,
  body text not null,
  kind text not null,
  related_id uuid,
  status text not null default 'pending' check (status in ('pending','sent')),
  created_at timestamptz not null default now(),
  sent_at timestamptz
);

create index on public.product (vendor_id);
create index on public.slab_price (product_id);
create index on public.household_order (household_id);
create index on public.order_line (product_id);
create index on public.po_line (po_id);
create index on public.household_bill (household_id);
