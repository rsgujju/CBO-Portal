-- Internal helpers are used only inside other functions; signed-in users must not call them directly
-- (slab_unit_price would otherwise reveal vendor slab prices to households).
revoke execute on function public.slab_unit_price(uuid, int) from authenticated;
revoke execute on function public.open_cycle_id(uuid) from authenticated;
revoke execute on function public.require_admin() from authenticated;
