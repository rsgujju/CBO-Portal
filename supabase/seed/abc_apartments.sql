-- Pilot community and the categories from the sample catalogue (run once).
insert into public.community (name, cycle_type) values ('ABC Apartments', 'weekly');
insert into public.category (community_id, name)
select c.id, x.name from public.community c,
  (values ('Rice'),('Atta'),('Pulses'),('Edible oil'),('Tea'),('Bathing soap'),('Shampoo'),('Toothpaste'),('Detergent'),('Dishwash')) as x(name)
where c.name = 'ABC Apartments';
