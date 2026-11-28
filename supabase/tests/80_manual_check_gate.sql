-- Manual-check gate regressions (migration 20261128000012 + supabase/oneoff/2026-11-28_bulk_owner_pass.sql).
-- These fail if PENDING blocks saving a draft again, if FAIL / frozen / on-hold leads become draftable,
-- if a non-PASS lead can be batched, approved or sent, if anyone but Marvin can set the manual check,
-- or if the one-time bulk pass touches SQ-14 / SQ-64.
\set QUIET off
set client_min_messages = notice;

-- ---------------------------------------------------------------------------
-- Setup: six fresh leads, domain cleared (NSC)
-- ---------------------------------------------------------------------------
select tests.login('hunter');
set role authenticated;
select set_config('tests.g_pend', (public.create_lead(p_business => 'Gate Pending Bakery', p_email => 'hola@gatepending.example', p_channel => 'email'))->>'lead_id', false);
select set_config('tests.g_fail', (public.create_lead(p_business => 'Gate Failed Gym',     p_email => 'hola@gatefailed.example',  p_channel => 'email'))->>'lead_id', false);
select set_config('tests.g_hold', (public.create_lead(p_business => 'Gate Held Salon',     p_email => 'hola@gateheld.example',    p_channel => 'email'))->>'lead_id', false);
select set_config('tests.g_frz',  (public.create_lead(p_business => 'Gate Frozen Cafe',    p_email => 'hola@gatefrozen.example',  p_channel => 'email'))->>'lead_id', false);
select set_config('tests.g_frz2', (public.create_lead(p_business => 'Gate Sister Diner',   p_email => 'hola@gatesister.example',  p_channel => 'email'))->>'lead_id', false);
select set_config('tests.g_flow', (public.create_lead(p_business => 'Gate Flow Studio',    p_email => 'hola@gateflow.example',    p_channel => 'email'))->>'lead_id', false);
select public.update_lead(id, '{"domain_status": "NSC"}', 'confirmed no site')
  from unnest(array[current_setting('tests.g_pend'), current_setting('tests.g_fail'), current_setting('tests.g_hold'),
                    current_setting('tests.g_frz'), current_setting('tests.g_frz2'), current_setting('tests.g_flow')]::uuid[]) id;
select public.set_lead_hold(current_setting('tests.g_hold')::uuid, true, 'Waiting for the owner');
select public.link_leads(current_setting('tests.g_frz')::uuid, current_setting('tests.g_frz2')::uuid, 'sister', 'Same owner');
reset role;
select tests.login('marvin');
set role authenticated;
select public.set_manual_check(current_setting('tests.g_fail')::uuid, 'FAIL', 'Closed business');
select public.set_manual_check(current_setting('tests.g_flow')::uuid, 'PASS', 'Checked');
reset role;

-- ---------------------------------------------------------------------------
-- create_draft: PENDING saves (record only); FAIL, frozen, related-frozen, on hold refuse
-- ---------------------------------------------------------------------------
select tests.login('jordan');
set role authenticated;
select set_config('tests.g_pend_draft',
  (public.create_draft(current_setting('tests.g_pend')::uuid, 'Hola, una idea.', p_recipient => 'hola@gatepending.example'))->>'draft_id', false);
select tests.eq((select status::text from public.outreach_drafts where id = current_setting('tests.g_pend_draft')::uuid), 'ready',
                'gate: create_draft saves a draft for a PENDING, domain-cleared, unfrozen lead');
select tests.eq((select stage::text from public.leads where id = current_setting('tests.g_pend')::uuid), 'found',
                'gate: a PENDING draft does not move the lead to draft_ready');
select tests.expect_error($$select public.create_draft(current_setting('tests.g_fail')::uuid, 'Hi', p_recipient => 'hola@gatefailed.example')$$, 'manual check is FAIL');
select tests.expect_error($$select public.create_draft(current_setting('tests.g_hold')::uuid, 'Hi', p_recipient => 'hola@gateheld.example')$$, 'on hold');
select tests.expect_error($$select public.create_draft(current_setting('tests.g_frz')::uuid, 'Hi', p_recipient => 'hola@gatefrozen.example')$$, 'frozen');
select tests.expect_error($$select public.create_draft(current_setting('tests.g_frz2')::uuid, 'Hi', p_recipient => 'hola@gatesister.example')$$, 'frozen');
select tests.eq((public.create_drafts_bulk(jsonb_build_array(
                   jsonb_build_object('lead_id', current_setting('tests.g_pend'), 'body', 'Bulk one', 'recipient', 'hola@gatepending.example'),
                   jsonb_build_object('lead_id', current_setting('tests.g_fail'), 'body', 'Bulk two', 'recipient', 'hola@gatefailed.example'))))
                ->>'saved', '1', 'gate: bulk saves the PENDING lead and refuses the FAIL lead');

-- batching a non-PASS lead is refused
select tests.expect_error($$select public.submit_draft_batch(array[current_setting('tests.g_pend_draft')::uuid])$$, 'manual check is PENDING');
-- a PASS lead batches
select set_config('tests.g_flow_draft',
  (public.create_draft(current_setting('tests.g_flow')::uuid, 'Hola Flow.', p_recipient => 'hola@gateflow.example'))->>'draft_id', false);
select set_config('tests.g_flow_batch',
  (public.submit_draft_batch(array[current_setting('tests.g_flow_draft')::uuid], 'gate test'))->>'batch_id', false);
reset role;

-- approval is refused once the lead is no longer PASS
select tests.login('marvin');
set role authenticated;
select public.set_manual_check(current_setting('tests.g_flow')::uuid, 'PENDING', 'Re-check');
reset role;
select tests.login('letty');
set role authenticated;
select tests.expect_error($$select public.record_approval(current_setting('tests.g_flow_batch')::uuid)$$, 'cannot be approved');
reset role;
select tests.login('marvin');
set role authenticated;
select public.set_manual_check(current_setting('tests.g_flow')::uuid, 'PASS', 'Re-checked');
reset role;
select tests.login('letty');
set role authenticated;
select public.record_approval(current_setting('tests.g_flow_batch')::uuid);
reset role;

-- sending is refused once the lead is no longer PASS
select tests.login('marvin');
set role authenticated;
select public.set_manual_check(current_setting('tests.g_flow')::uuid, 'PENDING', 'Re-check before send');
reset role;
select tests.login('jordan');
set role authenticated;
select tests.expect_error($$select public.log_send(current_setting('tests.g_flow_draft')::uuid)$$, 'cannot be sent');
reset role;

-- the gate also holds on direct table writes (trigger), even for an admin
select set_config('request.jwt.claims', '{}', false);
select set_config('squad.acting_agent', 'top_g', false);
select tests.expect_error($$update public.outreach_drafts set status = 'approved' where id = current_setting('tests.g_pend_draft')::uuid$$,
                          'manual check is PENDING');
select tests.expect_error($$update public.outreach_drafts set status = 'in_batch' where id = current_setting('tests.g_pend_draft')::uuid$$,
                          'manual check is PENDING');
select set_config('squad.acting_agent', '', false);

-- ---------------------------------------------------------------------------
-- Only Marvin can set the manual check (single and bulk)
-- ---------------------------------------------------------------------------
select tests.login('hunter');
set role authenticated;
select tests.expect_error($$select public.set_manual_check(current_setting('tests.g_pend')::uuid, 'PASS')$$, 'Only Marvin');
select tests.expect_error($$select public.set_manual_check_bulk(array[current_setting('tests.g_pend')::uuid], 'PASS')$$, 'Only Marvin');
reset role;
select tests.login('jordan');
set role authenticated;
select tests.expect_error($$select public.set_manual_check(current_setting('tests.g_pend')::uuid, 'PASS')$$, 'Only Marvin');
select tests.expect_error($$select public.set_manual_check_bulk(array[current_setting('tests.g_pend')::uuid], 'PASS')$$, 'Only Marvin');
reset role;
select tests.login('quinn');
set role authenticated;
select tests.expect_error($$select public.set_manual_check(current_setting('tests.g_pend')::uuid, 'PASS')$$, 'Only Marvin');
select tests.expect_error($$select public.set_manual_check_bulk(array[current_setting('tests.g_pend')::uuid], 'PASS')$$, 'Only Marvin');
reset role;
select tests.login('dana');
set role authenticated;
select tests.expect_error($$select public.set_manual_check(current_setting('tests.g_pend')::uuid, 'PASS')$$, 'Only Marvin');
select tests.expect_error($$select public.set_manual_check_bulk(array[current_setting('tests.g_pend')::uuid], 'PASS')$$, 'Only Marvin');
reset role;
select tests.login('top_g');
set role authenticated;
select tests.expect_error($$select public.set_manual_check(current_setting('tests.g_pend')::uuid, 'PASS')$$, 'Only Marvin');
select tests.expect_error($$select public.set_manual_check_bulk(array[current_setting('tests.g_pend')::uuid], 'PASS')$$, 'Only Marvin');
reset role;
select tests.login('letty');
set role authenticated;
select tests.expect_error($$select public.set_manual_check(current_setting('tests.g_pend')::uuid, 'PASS')$$, 'Only Marvin');
select tests.expect_error($$select public.set_manual_check_bulk(array[current_setting('tests.g_pend')::uuid], 'PASS')$$, 'Only Marvin');
reset role;
select tests.login('anon');
set role anon;
select tests.expect_error($$select public.set_manual_check_bulk(array[current_setting('tests.g_pend')::uuid], 'PASS')$$, 'permission denied');
reset role;

-- Marvin's bulk call: per-lead results, frozen leads skipped, unknown ids reported
select tests.login('marvin');
set role authenticated;
do $$
declare r jsonb;
begin
  r := public.set_manual_check_bulk(array[current_setting('tests.g_pend')::uuid, current_setting('tests.g_frz')::uuid,
                                          gen_random_uuid()], 'PASS', 'bulk test');
  perform tests.eq((r->>'updated')::int, 1, 'bulk check: one lead updated');
  perform tests.eq((r->>'skipped')::int, 1, 'bulk check: frozen lead skipped');
  perform tests.eq((r->>'not_found')::int, 1, 'bulk check: unknown id reported');
  perform tests.eq(jsonb_array_length(r->'results'), 3, 'bulk check: one result per lead');
  perform tests.eq((select manual_check from public.leads where id = current_setting('tests.g_frz')::uuid), 'PENDING',
                   'bulk check: frozen lead stays PENDING');
end $$;
select public.set_manual_check(current_setting('tests.g_pend')::uuid, 'PENDING', 'back to pending for the one-off test');
reset role;

-- ---------------------------------------------------------------------------
-- One-time bulk owner pass: SQ-14 and SQ-64 never change
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', '{}', false);
select set_config('squad.acting_agent', 'hunter', false);
do $$
declare n int := 0; m bigint;
begin
  loop
    select max(ref) into m from public.leads;
    exit when m >= 64 or n > 100;
    perform public.create_lead(p_business => 'Filler ' || md5(random()::text), p_email => md5(random()::text) || '@filler.example');
    n := n + 1;
  end loop;
end $$;
select set_config('squad.acting_agent', 'marvin', false);
-- live state: SQ-14 / SQ-64 PENDING, no checker recorded, frozen
update public.leads set manual_check = 'PENDING', manual_check_by = null, manual_check_at = null, manual_check_note = null
 where ref in (14, 64);
select public.link_leads((select id from public.leads where ref = 14), (select id from public.leads where ref = 64),
                         'duplicate', 'Protected test pair');
select tests.eq((select count(*) from public.leads where ref in (14, 64)), 2::bigint, 'one-off: SQ-14 and SQ-64 exist');
select set_config('squad.acting_agent', '', false);

\ir ../oneoff/2026-11-28_bulk_owner_pass.sql

select tests.eq((select count(*) from public.leads where ref in (14, 64) and manual_check = 'PENDING'
                   and manual_check_by is null and manual_check_at is null), 2::bigint,
                'one-off: SQ-14 and SQ-64 are still PENDING with no checker');
select tests.eq((select count(*) from public.leads l where l.manual_check = 'PENDING' and l.ref not in (14, 64)
                   and not l.on_hold and l.stage not in ('held', 'lost', 'do_not_contact') and not public.lead_is_frozen(l.id)),
                0::bigint, 'one-off: every eligible PENDING lead is now PASS');
select tests.eq((select manual_check from public.leads where id = current_setting('tests.g_hold')::uuid), 'PENDING',
                'one-off: on-hold lead untouched');
select tests.eq((select manual_check from public.leads where id = current_setting('tests.g_fail')::uuid), 'FAIL',
                'one-off: FAIL lead untouched');
select tests.eq((select manual_check_by from public.leads where id = current_setting('tests.g_pend')::uuid), 'marvin',
                'one-off: checker recorded as marvin');
select tests.eq((select count(*) from public.activity_log where action = 'set_manual_check'
                   and payload->>'note' = 'Bulk owner pass, 2026-11-28') > 0, true, 'one-off: every change is logged');
