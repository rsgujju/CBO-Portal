-- This Supabase project does not grant table access to signed-in users by default.
-- Grant it here; row level security (20261212000002) still decides which rows each user can see or change.
grant usage on schema public to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
alter default privileges in schema public grant select, insert, update, delete on tables to authenticated;
