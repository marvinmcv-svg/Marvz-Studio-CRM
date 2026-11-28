-- Open draft uploads (migration 20261128000011): every squad agent can upload drafts,
-- drafts are saved while the manual check is PENDING (record only), bulk has no cap.
\set QUIET off
set client_min_messages = notice;

select tests.login('hunter');
set role authenticated;
select set_config('tests.od_lead',
  (public.create_lead(p_business => 'Open Draft Studio', p_email => 'hola@opendraft.example', p_channel => 'email'))->>'lead_id', false);
select public.update_lead(current_setting('tests.od_lead')::uuid, '{"domain_status": "NSC"}', 'confirmed no site');
reset role;

-- Hunter, Quinn and Dana can all upload a draft; the lead is PENDING / UNVERIFIED, so it is saved with warnings.
select tests.login('hunter');
set role authenticated;
select tests.eq((public.create_draft(current_setting('tests.od_lead')::uuid, 'Hola, una idea.', p_recipient => 'hola@opendraft.example'))->>'status',
                'ready', 'open drafts: Hunter can upload a draft');
reset role;
select tests.login('quinn');
set role authenticated;
select tests.eq((public.create_draft(current_setting('tests.od_lead')::uuid, 'Hola otra vez.', p_recipient => 'hola@opendraft.example'))->>'batchable',
                'false', 'open drafts: Quinn can upload; not batchable until the lead is checked');
reset role;
select tests.login('dana');
set role authenticated;
select tests.eq((public.create_draft(current_setting('tests.od_lead')::uuid, 'Hola.', p_recipient => 'hola@opendraft.example'))->>'warnings' like '%manual check%',
                true, 'open drafts: Dana can upload; warning explains what is missing');
-- quality checks still apply when the batch goes to Letty
select tests.expect_error($$select public.submit_draft_batch(array(select id from public.outreach_drafts
                             where lead_id = current_setting('tests.od_lead')::uuid))$$, 'manual check');
reset role;

-- Bulk: 300 drafts in one call, a bad row does not stop the rest.
select tests.login('jordan');
set role authenticated;
do $$
declare r jsonb;
begin
  r := public.create_drafts_bulk((
    select jsonb_agg(jsonb_build_object('lead_id', current_setting('tests.od_lead'), 'body', 'Draft ' || g,
                                        'recipient', 'hola@opendraft.example'))
      from generate_series(1, 300) g)
    || jsonb_build_array(jsonb_build_object('lead_id', current_setting('tests.od_lead'), 'body', 'No recipient')));
  perform tests.eq((r->>'total')::int, 301, 'open drafts: bulk processes every row (no cap)');
  perform tests.eq((r->>'saved')::int, 300, 'open drafts: bulk saved 300 drafts');
  perform tests.eq((r->>'errors')::int, 1, 'open drafts: bad row reported, rest continue');
end $$;
select tests.expect_error($$select public.create_drafts_bulk('{}'::jsonb)$$, 'must be a JSON array');
reset role;

-- Never: do-not-contact and lost leads are still refused.
select tests.login('jordan');
set role authenticated;
select public.add_do_not_contact('email', 'stop@opendraft.example', 'Asked not to be contacted');
select tests.expect_error($$select public.create_draft(current_setting('tests.od_lead')::uuid, 'Hi', p_recipient => 'stop@opendraft.example')$$,
                          'do-not-contact');
reset role;
