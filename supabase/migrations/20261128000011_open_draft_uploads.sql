-- =============================================================================
-- Squad CRM — let every Grokbot upload drafts, with no count limits
--
-- Drafts written by the bots were being refused on upload:
--   1. create_draft (and set_draft_recipient / set_draft_hold / submit_draft_batch)
--      only accepted Jordan, so Hunter, Quinn and Dana got "not allowed".
--   2. create_draft refused the draft outright when the lead was not yet ready
--      (Marvin's manual check not PASS, domain UNVERIFIED, on hold, held, frozen).
--      Every new lead starts PENDING / UNVERIFIED, so most uploads failed.
--   3. When a non-Jordan agent saved a draft, the automatic move to draft_ready
--      was refused by the stage guard and rolled the whole upload back.
--
-- Now:
--   * every squad agent can create, fix, hold and batch drafts;
--   * a draft is always saved unless the contact is on the do-not-contact list
--     or the lead is lost / do-not-contact. Anything not ready yet comes back as
--     "warnings" and the draft is kept, ready to batch once it is cleared;
--   * create_drafts_bulk uploads any number of drafts in one call;
--   * create_leads_bulk no longer has a 100-lead cap.
--
-- Unchanged on purpose: nothing goes out without Letty's approval in a batch,
-- and the lead-quality checks still apply when a batch is submitted.
-- =============================================================================

create or replace function public.create_draft(
  p_lead_id         uuid,
  p_body            text,
  p_channel         outreach_channel default null,
  p_subject         text default null,
  p_language        text default 'es',
  p_personalisation text default null,
  p_recipient       text default null          -- REQUIRED: email, @handle, contact-form URL or phone
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me text := public.require_agent('hunter', 'jordan', 'quinn', 'dana');
  v_lead record; v_id uuid; v_dnc jsonb; v_warnings text[]; v_kind text; v_moved boolean := false;
  v_recipient text := nullif(trim(coalesce(p_recipient, '')), '');
begin
  select * into v_lead from public.leads where id = p_lead_id;
  if v_lead is null then raise exception 'Lead % not found', p_lead_id; end if;
  if coalesce(trim(p_body), '') = '' then raise exception 'p_body is required'; end if;
  if v_recipient is null then
    raise exception 'p_recipient is required: the exact email, @handle, contact-form URL or phone this goes to';
  end if;
  v_kind := public.recipient_kind(v_recipient);
  if v_kind is null then
    raise exception 'p_recipient "%" is not an email, @handle, http(s) URL or phone number', v_recipient;
  end if;
  v_dnc := public.lead_dnc_matches(p_lead_id) || public.check_do_not_contact(
             p_email => case when v_kind = 'email' then v_recipient end,
             p_phone => case when v_kind = 'phone' then v_recipient end,
             p_instagram => case when v_kind = 'handle' then v_recipient end,
             p_website => case when v_kind = 'form_url' then v_recipient end);
  if jsonb_array_length(v_dnc) > 0 then
    raise exception 'This contact is on the do-not-contact list (%). Do not write to them.', v_dnc;
  end if;
  if v_lead.stage in ('lost', 'do_not_contact') then
    raise exception 'Lead is %: no outreach to this lead', v_lead.stage;
  end if;
  if coalesce(p_channel, v_lead.channel) is null then
    raise exception 'Channel required (whatsapp, email or instagram)';
  end if;

  v_warnings := public.outreach_blockers(p_lead_id);

  insert into public.outreach_drafts (lead_id, channel, subject, body, language, personalisation, status, created_by,
                                      recipient, recipient_kind)
  values (p_lead_id, coalesce(p_channel, v_lead.channel), p_subject, p_body, coalesce(p_language, 'es'),
          p_personalisation, 'ready', me, v_recipient, v_kind)
  returning id into v_id;

  -- Move the lead to draft_ready only when it is cleared; a refused move never undoes the upload.
  if cardinality(v_warnings) = 0 and 'draft_ready' = any(public.allowed_target_stages(me)) then
    begin
      perform public._move_stage(p_lead_id, 'draft_ready', 'Personalised draft written');
      v_moved := true;
    exception when others then
      v_moved := false;
    end;
  end if;

  perform public.log_activity('create_draft', 'draft', v_id, p_lead_id,
    format('Draft ready for %s via %s → %s%s', public._lead_name(p_lead_id), coalesce(p_channel, v_lead.channel),
           v_recipient, case when cardinality(v_warnings) > 0
                             then ' (not batchable yet: ' || array_to_string(v_warnings, '; ') || ')' else '' end),
    jsonb_build_object('language', p_language, 'recipient', v_recipient, 'warnings', to_jsonb(v_warnings)));
  return jsonb_build_object('status', 'ready', 'draft_id', v_id, 'recipient', v_recipient, 'recipient_kind', v_kind,
                            'batchable', cardinality(v_warnings) = 0, 'warnings', to_jsonb(v_warnings));
end $$;

-- Upload any number of drafts in one call. Each row goes through create_draft;
-- one bad row is reported and never stops the rest.
-- Row keys: lead_id, body, recipient (required); channel, subject, language, personalisation.
create or replace function public.create_drafts_bulk(p_drafts jsonb)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me text := public.require_agent('hunter', 'jordan', 'quinn', 'dana');
  r jsonb; v_res jsonb; v_out jsonb := '[]'; i int := 0;
  n_saved int := 0; n_warn int := 0; n_err int := 0;
begin
  if p_drafts is null or jsonb_typeof(p_drafts) <> 'array' then
    raise exception 'p_drafts must be a JSON array of draft objects';
  end if;
  if jsonb_array_length(p_drafts) = 0 then raise exception 'p_drafts is empty'; end if;

  for r in select value from jsonb_array_elements(p_drafts) loop
    i := i + 1;
    begin
      if jsonb_typeof(r) <> 'object' then raise exception 'row is not a JSON object'; end if;
      if nullif(r->>'lead_id', '') is null then raise exception 'lead_id is required'; end if;
      v_res := public.create_draft(
        p_lead_id         => (r->>'lead_id')::uuid,
        p_body            => r->>'body',
        p_channel         => nullif(r->>'channel', '')::outreach_channel,
        p_subject         => r->>'subject',
        p_language        => coalesce(nullif(r->>'language', ''), 'es'),
        p_personalisation => r->>'personalisation',
        p_recipient       => r->>'recipient');
      n_saved := n_saved + 1;
      if not (v_res->>'batchable')::boolean then n_warn := n_warn + 1; end if;
      v_out := v_out || jsonb_build_object('row', i, 'lead_id', r->>'lead_id') || v_res;
    exception when others then
      n_err := n_err + 1;
      v_out := v_out || jsonb_build_object('row', i, 'lead_id', r->>'lead_id', 'status', 'error', 'message', sqlerrm);
    end;
  end loop;

  return jsonb_build_object('status', 'done', 'total', i, 'saved', n_saved, 'saved_with_warnings', n_warn,
                            'errors', n_err, 'results', v_out);
end $$;

create or replace function public.set_draft_recipient(p_draft_id uuid, p_recipient text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  me text := public.require_agent('hunter', 'jordan', 'quinn', 'dana');
  d record; v_kind text; v_dnc jsonb;
  v_recipient text := nullif(trim(coalesce(p_recipient, '')), '');
begin
  select * into d from public.outreach_drafts where id = p_draft_id;
  if d is null then raise exception 'Draft % not found', p_draft_id; end if;
  if d.status not in ('draft', 'ready') then
    raise exception 'Draft is %: its recipient is locked once submitted', d.status;
  end if;
  if v_recipient is null then raise exception 'p_recipient is required'; end if;
  v_kind := public.recipient_kind(v_recipient);
  if v_kind is null then
    raise exception 'p_recipient "%" is not an email, @handle, http(s) URL or phone number', v_recipient;
  end if;
  v_dnc := public.check_do_not_contact(
             p_email => case when v_kind = 'email' then v_recipient end,
             p_phone => case when v_kind = 'phone' then v_recipient end,
             p_instagram => case when v_kind = 'handle' then v_recipient end,
             p_website => case when v_kind = 'form_url' then v_recipient end);
  if jsonb_array_length(v_dnc) > 0 then
    raise exception 'This recipient is on the do-not-contact list (%).', v_dnc;
  end if;
  update public.outreach_drafts set recipient = v_recipient, recipient_kind = v_kind where id = p_draft_id;
  perform public.log_activity('set_draft_recipient', 'draft', p_draft_id, d.lead_id,
    format('Draft for %s will go to %s', public._lead_name(d.lead_id), v_recipient),
    jsonb_build_object('recipient', v_recipient, 'previous', d.recipient));
  return jsonb_build_object('status', 'updated', 'draft_id', p_draft_id, 'recipient', v_recipient, 'recipient_kind', v_kind);
end $$;

create or replace function public.set_draft_hold(p_draft_id uuid, p_on_hold boolean, p_reason text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me text := public.require_agent('hunter', 'jordan', 'quinn', 'dana'); d record;
begin
  select * into d from public.outreach_drafts where id = p_draft_id;
  if d is null then raise exception 'Draft % not found', p_draft_id; end if;
  if d.status not in ('draft', 'ready') then
    raise exception 'Only drafts that are not yet in a batch can be held (this one is %)', d.status;
  end if;
  if p_on_hold and coalesce(trim(p_reason), '') = '' then
    raise exception 'p_reason is required when putting a draft on hold';
  end if;
  update public.outreach_drafts set on_hold = p_on_hold, hold_reason = case when p_on_hold then p_reason end
   where id = p_draft_id;
  perform public.log_activity(case when p_on_hold then 'hold_draft' else 'release_draft' end, 'draft', p_draft_id, d.lead_id,
    format('Draft for %s %s%s', public._lead_name(d.lead_id), case when p_on_hold then 'put on hold' else 'released' end,
           coalesce(': ' || p_reason, '')), '{}');
  return jsonb_build_object('status', case when p_on_hold then 'on_hold' else 'released' end, 'draft_id', p_draft_id);
end $$;

create or replace function public.submit_draft_batch(p_draft_ids uuid[], p_note text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me text := public.require_agent('hunter', 'jordan', 'quinn', 'dana'); v_batch uuid; v_ref bigint; v_bad int; v_n int; v_problems text;
begin
  if coalesce(cardinality(p_draft_ids), 0) = 0 then raise exception 'p_draft_ids is empty'; end if;

  select count(*) into v_bad from public.outreach_drafts
  where id = any(p_draft_ids) and status not in ('draft', 'ready');
  if v_bad > 0 then raise exception '% draft(s) are not in draft/ready status', v_bad; end if;

  select count(*) into v_n from public.outreach_drafts where id = any(p_draft_ids);
  if v_n <> cardinality(p_draft_ids) then raise exception 'Some draft ids were not found'; end if;

  -- held, frozen, unchecked or recipient-less items never reach Marvin's queue
  select string_agg(format('%s (%s)', coalesce(public._lead_name(d.lead_id), d.id::text),
           array_to_string(
             case when d.on_hold then array[format('draft on hold: %s', coalesce(d.hold_reason, 'no reason'))] else '{}'::text[] end
             || case when nullif(trim(coalesce(d.recipient, '')), '') is null then array['no recipient'] else '{}'::text[] end
             || public.outreach_blockers(d.lead_id), '; ')), ' | ')
    into v_problems
    from public.outreach_drafts d
   where d.id = any(p_draft_ids)
     and (d.on_hold or nullif(trim(coalesce(d.recipient, '')), '') is null
          or cardinality(public.outreach_blockers(d.lead_id)) > 0);
  if v_problems is not null then
    raise exception 'Batch refused, these drafts are blocked: %', v_problems;
  end if;

  insert into public.approval_batches (status, submitted_by, note) values ('pending', me, p_note)
  returning id, ref into v_batch, v_ref;

  update public.outreach_drafts set status = 'in_batch', batch_id = v_batch where id = any(p_draft_ids);

  perform public.log_activity('submit_draft_batch', 'batch', v_batch, null,
    format('Batch #%s submitted for approval (%s drafts)', v_ref, v_n),
    jsonb_build_object('draft_ids', p_draft_ids, 'note', p_note));
  return jsonb_build_object('status', 'pending', 'batch_id', v_batch, 'batch_ref', v_ref, 'drafts', v_n);
end $$;

-- Bulk lead upload: same as before, without the 100-lead cap.
create or replace function public.create_leads_bulk(p_leads jsonb, p_force boolean default false,
                                         p_source_file text default null, p_note text default null)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me text := public.require_agent('hunter');
  r jsonb; v_res jsonb; v_out jsonb := '[]'; i int := 0;
  n_created int := 0; n_dup int := 0; n_dnc int := 0; n_err int := 0; n_excl int := 0;
  v_services text[]; v_langs text[]; v_batch uuid; v_batch_ref bigint;
  core constant text[] := array['business', 'contact_name', 'email', 'phone', 'website', 'instagram', 'industry', 'city',
    'country', 'market', 'service_interest', 'budget_band', 'timeline', 'languages', 'source', 'channel',
    'portfolio_case', 'notes', 'force', 'street', 'region', 'postcode', 'hold', 'hold_reason', 'source_key'];
begin
  if p_leads is null or jsonb_typeof(p_leads) <> 'array' then
    raise exception 'p_leads must be a JSON array of lead objects';
  end if;
  if jsonb_array_length(p_leads) = 0 then
    raise exception 'p_leads is empty';
  end if;

  insert into public.import_batches (source_file, note, created_by) values (p_source_file, p_note, me)
  returning id, ref into v_batch, v_batch_ref;

  for r in select value from jsonb_array_elements(p_leads) loop
    i := i + 1;
    begin
      if jsonb_typeof(r) <> 'object' then
        raise exception 'row is not a JSON object';
      end if;
      v_services := case jsonb_typeof(r->'service_interest')
                      when 'array' then (select coalesce(array_agg(x), '{}') from jsonb_array_elements_text(r->'service_interest') x)
                      when 'string' then string_to_array(regexp_replace(r->>'service_interest', '\s*,\s*', ',', 'g'), ',')
                      else '{}' end;
      v_langs := case jsonb_typeof(r->'languages')
                   when 'array' then (select coalesce(array_agg(x), '{}') from jsonb_array_elements_text(r->'languages') x)
                   when 'string' then string_to_array(regexp_replace(r->>'languages', '\s*,\s*', ',', 'g'), ',')
                   else '{es}' end;

      v_res := public.create_lead(
        p_business         => r->>'business',
        p_contact_name     => nullif(trim(r->>'contact_name'), ''),
        p_email            => nullif(trim(r->>'email'), ''),
        p_phone            => nullif(trim(r->>'phone'), ''),
        p_website          => nullif(trim(r->>'website'), ''),
        p_instagram        => nullif(trim(r->>'instagram'), ''),
        p_industry         => nullif(trim(r->>'industry'), ''),
        p_city             => nullif(trim(r->>'city'), ''),
        p_country          => nullif(trim(r->>'country'), ''),
        p_market           => coalesce(nullif(trim(r->>'market'), ''), 'US'),
        p_service_interest => v_services,
        p_budget_band      => coalesce(nullif(trim(r->>'budget_band'), ''), 'unknown'),
        p_timeline         => nullif(trim(r->>'timeline'), ''),
        p_languages        => v_langs,
        p_source           => nullif(trim(r->>'source'), ''),
        p_channel          => nullif(lower(trim(r->>'channel')), '')::outreach_channel,
        p_portfolio_case   => nullif(trim(r->>'portfolio_case'), ''),
        p_notes            => nullif(trim(r->>'notes'), ''),
        p_force            => coalesce((r->>'force')::boolean, p_force),
        p_street           => nullif(trim(r->>'street'), ''),
        p_region           => nullif(trim(r->>'region'), ''),
        p_postcode         => nullif(trim(r->>'postcode'), ''),
        p_hold             => coalesce((r->>'hold')::boolean, false),
        p_hold_reason      => nullif(trim(r->>'hold_reason'), ''),
        p_source_key       => nullif(trim(r->>'source_key'), ''),
        p_import_batch_id  => v_batch,
        p_details          => (select coalesce(jsonb_object_agg(key, value), '{}') from jsonb_each(r)
                                where not (key = any(core)) and value <> 'null'::jsonb));

      case v_res->>'status'
        when 'created'         then n_created := n_created + 1;
        when 'duplicate'       then n_dup := n_dup + 1;
        when 'do_not_contact'  then n_dnc := n_dnc + 1;
        when 'excluded_region' then n_excl := n_excl + 1;
        else null;
      end case;
      v_out := v_out || jsonb_build_object('row', i, 'business', r->>'business', 'source_key', r->>'source_key',
        'status', v_res->>'status', 'code', v_res->>'code', 'lead_id', v_res->>'lead_id', 'stage', v_res->>'stage',
        'matches', v_res->'matches');
    exception when others then
      n_err := n_err + 1;
      v_out := v_out || jsonb_build_object('row', i, 'business', r->>'business', 'source_key', r->>'source_key',
        'status', 'error', 'error', sqlerrm);
    end;
  end loop;

  update public.import_batches set rows_total = i, rows_created = n_created, rows_skipped = i - n_created
   where id = v_batch;
  perform public.log_activity('create_leads_bulk', 'import_batch', v_batch, null,
    format('Import #%s%s: %s rows → %s created, %s duplicates, %s do-not-contact, %s out of region, %s errors',
           v_batch_ref, coalesce(' (' || p_source_file || ')', ''), i, n_created, n_dup, n_dnc, n_excl, n_err),
    jsonb_build_object('rows', i, 'created', n_created, 'duplicates', n_dup, 'do_not_contact', n_dnc,
                       'excluded_region', n_excl, 'errors', n_err, 'source_file', p_source_file));

  return jsonb_build_object('status', 'done', 'import_batch_id', v_batch, 'import_ref', v_batch_ref,
                            'total', i, 'created', n_created, 'duplicates', n_dup, 'do_not_contact', n_dnc,
                            'excluded_region', n_excl, 'errors', n_err, 'results', v_out);
end $$;


grant execute on function public.create_drafts_bulk(jsonb) to authenticated, service_role;
