-- READ-ONLY dry run for 2026-11-28_bulk_owner_pass.sql. Changes nothing.
-- Paste into Supabase SQL Editor and run. Three result sets.

-- 1. Would be set to PASS, by stage
with target as (
  select l.* from public.leads l
  where l.manual_check = 'PENDING'
    and l.ref not in (14, 64)
    and not l.on_hold
    and l.stage not in ('held', 'lost', 'do_not_contact')
    and not public.lead_is_frozen(l.id)
)
select 'WILL PASS' as bucket, stage::text, count(*) from target group by stage
union all
select 'WILL PASS', 'TOTAL', count(*) from target
order by 1, 2;

-- 2. Excluded leads, each listed with the reason (SQ-14 / SQ-64 must appear here)
select 'SQ-' || l.ref as code, c.name as business, l.stage::text, l.manual_check, l.on_hold,
       public.lead_is_frozen(l.id) as frozen,
       array_to_string(array_remove(array[
         case when l.ref in (14, 64) then 'protected ref' end,
         case when l.manual_check <> 'PENDING' then 'already ' || l.manual_check end,
         case when l.on_hold then 'on hold' end,
         case when l.stage in ('held', 'lost', 'do_not_contact') then 'stage ' || l.stage end,
         case when public.lead_is_frozen(l.id) then 'frozen' end], null), ', ') as excluded_because
from public.leads l join public.companies c on c.id = l.company_id
where not (l.manual_check = 'PENDING' and l.ref not in (14, 64) and not l.on_hold
           and l.stage not in ('held', 'lost', 'do_not_contact') and not public.lead_is_frozen(l.id))
order by l.ref;

-- 3. Current totals by manual_check (expect PENDING = 498 today)
select manual_check, count(*) from public.leads group by 1 order by 1;
