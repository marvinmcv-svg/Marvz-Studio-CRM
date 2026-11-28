-- ONE-TIME DATA UPDATE. Do not add to supabase/migrations.
-- Sets Marvin's manual check to PASS on every PENDING lead except:
--   SQ-14 and SQ-64 (protected), any frozen lead, on_hold leads, and leads at
--   stage held / lost / do_not_contact. FAIL and existing PASS rows are untouched.
-- Runs as one transaction; any failed assertion rolls everything back.
-- Expected row count: shown by 2026-11-28_bulk_owner_pass_DRYRUN.sql (WILL PASS / TOTAL).
-- Changes nothing else: no stage, draft, batch, approval or send.

begin;

-- act as Marvin (SQL Editor runs as postgres; the guard trigger only lets Marvin change the check)
select set_config('squad.acting_agent', 'marvin', true);

do $$
declare
  v_expected int;
  v_updated int := 0;
  v_ids uuid[];
  v_note constant text := 'Bulk owner pass, 2026-11-28';
begin
  if public.current_agent() is distinct from 'marvin' then
    raise exception 'Not acting as marvin (got %): run this in the Supabase SQL Editor', public.current_agent();
  end if;
  if (select count(*) from public.leads where ref in (14, 64) and manual_check = 'PENDING') <> 2 then
    raise exception 'Expected SQ-14 and SQ-64 to exist and be PENDING before the update; aborting';
  end if;

  select array_agg(l.id order by l.ref) into v_ids
  from public.leads l
  where l.manual_check = 'PENDING'
    and l.ref not in (14, 64)
    and not l.on_hold
    and l.stage not in ('held', 'lost', 'do_not_contact')
    and not public.lead_is_frozen(l.id);
  v_expected := coalesce(cardinality(v_ids), 0);

  if v_expected > 0 then
    update public.leads
       set manual_check = 'PASS', manual_check_by = 'marvin', manual_check_at = now(), manual_check_note = v_note
     where id = any(v_ids) and manual_check = 'PENDING';
    get diagnostics v_updated = row_count;

    insert into public.activity_log (agent_code, action, entity_type, entity_id, lead_id, summary, payload)
    select 'marvin', 'set_manual_check', 'lead', l.id, l.id,
           format('Manual check PASS on SQ-%s: %s', l.ref, v_note),
           jsonb_build_object('result', 'PASS', 'note', v_note, 'previous', 'PENDING', 'bulk', true)
      from public.leads l where l.id = any(v_ids);
  end if;

  if v_updated <> v_expected then
    raise exception 'Updated % rows but expected %; rolled back', v_updated, v_expected;
  end if;
  if (select count(*) from public.leads where ref in (14, 64) and manual_check = 'PENDING'
        and manual_check_by is null) <> 2 then
    raise exception 'SQ-14 / SQ-64 changed; rolled back';
  end if;
  raise notice 'Bulk owner pass: % leads set to PASS', v_updated;
end $$;

commit;

-- read-back (run after commit)
select manual_check, count(*) from public.leads group by 1 order by 1;
select 'SQ-' || ref as code, manual_check, manual_check_by from public.leads where ref in (14, 64) order by ref;
