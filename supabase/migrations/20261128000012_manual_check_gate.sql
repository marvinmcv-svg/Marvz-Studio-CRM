-- =============================================================================
-- Squad CRM — manual-check gate: PENDING no longer blocks saving a draft
--
-- Root cause (see PR): create_draft read leads.manual_check per row through
-- outreach_blockers(), which refuses anything that is not PASS. Every lead is
-- created PENDING (column default) and only set_manual_check, one lead per
-- call, changes it. No setting or config table feeds this check.
--
-- After this migration:
--   * create_draft SAVES a draft for a PENDING lead (as a record only).
--     It still REFUSES: manual check FAIL, frozen (incl. by a related lead),
--     on hold, stage held / lost / do_not_contact, domain UNVERIFIED,
--     do-not-contact matches.
--   * Batching, approval and sending need the lead to be fully cleared
--     (outreach_blockers() empty, so manual check PASS). Enforced by a new,
--     separate trigger; guard_draft() itself is not replaced.
--   * set_manual_check_bulk(p_lead_ids, p_result, p_note): Marvin only,
--     per-lead results, never touches frozen leads.
-- No lead data is changed by this migration.
-- =============================================================================

-- Reasons a draft may not even be SAVED for this lead ([] = may save).
-- Same as outreach_blockers() except that PENDING is allowed and FAIL is named.
create or replace function public.draft_save_blockers(p_lead_id uuid) returns text[]
language sql stable security definer set search_path = public as $$
  select array_remove(array[
    case when l.stage in ('held', 'lost', 'do_not_contact') then format('lead is %s', l.stage) end,
    case when l.on_hold then format('lead is on hold (%s)', coalesce(l.hold_reason, 'no reason given')) end,
    case when public.lead_is_frozen(l.id) then 'lead is frozen by a duplicate/sister link until Marvin clears it' end,
    case when l.manual_check = 'FAIL' then 'Marvin''s manual check is FAIL' end,
    case when l.domain_status = 'UNVERIFIED' then 'domain_status is UNVERIFIED (verify the domain or mark NSC first)' end
  ], null)
  from public.leads l where l.id = p_lead_id
$$;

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
  me text := public.require_agent('jordan');
  v_lead record; v_id uuid; v_dnc jsonb; v_blockers text[]; v_pending text[]; v_kind text;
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
  v_blockers := public.draft_save_blockers(p_lead_id);
  if cardinality(v_blockers) > 0 then
    raise exception 'Cannot draft for this lead: %', array_to_string(v_blockers, '; ') using errcode = '42501';
  end if;
  if coalesce(p_channel, v_lead.channel) is null then
    raise exception 'Channel required (whatsapp, email or instagram)';
  end if;

  -- what still stands between this draft and a batch (today: only a PENDING manual check)
  v_pending := public.outreach_blockers(p_lead_id);

  insert into public.outreach_drafts (lead_id, channel, subject, body, language, personalisation, status, created_by,
                                      recipient, recipient_kind)
  values (p_lead_id, coalesce(p_channel, v_lead.channel), p_subject, p_body, coalesce(p_language, 'es'),
          p_personalisation, 'ready', me, v_recipient, v_kind)
  returning id into v_id;

  -- the lead moves to draft_ready only once it is fully cleared; a refused move never undoes the save
  if cardinality(v_pending) = 0 and 'draft_ready' = any(public.allowed_target_stages(me)) then
    begin
      perform public._move_stage(p_lead_id, 'draft_ready', 'Personalised draft written');
    exception when others then null;
    end;
  end if;

  perform public.log_activity('create_draft', 'draft', v_id, p_lead_id,
    format('Draft saved for %s via %s → %s%s', public._lead_name(p_lead_id), coalesce(p_channel, v_lead.channel),
           v_recipient, case when cardinality(v_pending) > 0
                             then ' (record only, not batchable: ' || array_to_string(v_pending, '; ') || ')' else '' end),
    jsonb_build_object('language', p_language, 'recipient', v_recipient, 'warnings', to_jsonb(v_pending)));
  return jsonb_build_object('status', 'ready', 'draft_id', v_id, 'recipient', v_recipient, 'recipient_kind', v_kind,
                            'batchable', cardinality(v_pending) = 0, 'warnings', to_jsonb(v_pending));
end $$;

-- Send-side gate as its OWN trigger, so guard_draft() (approver rules, content
-- locks) is left exactly as it is in the live database. Batching, approval and
-- sending all require a fully cleared lead (manual check PASS) on every path.
create or replace function public.guard_draft_manual_check() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_block text[];
begin
  if new.status is distinct from old.status and new.status in ('in_batch', 'approved', 'sent') then
    v_block := public.outreach_blockers(new.lead_id);
    if cardinality(v_block) > 0 then
      raise exception 'Draft % cannot be %: %', new.id,
        case new.status when 'in_batch' then 'batched' when 'approved' then 'approved' else 'sent' end,
        array_to_string(v_block, '; ') using errcode = '42501';
    end if;
  end if;
  return new;
end $$;

drop trigger if exists trg_guard_draft_manual_check on public.outreach_drafts;
create trigger trg_guard_draft_manual_check
  before update on public.outreach_drafts
  for each row execute function public.guard_draft_manual_check();
revoke execute on function public.guard_draft_manual_check() from public, anon, authenticated;

-- Bulk manual check. Marvin only (same rule as set_manual_check and the
-- guard_lead_quality trigger). Frozen leads are never changed in bulk.
create or replace function public.set_manual_check_bulk(p_lead_ids uuid[], p_result text, p_note text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_res text := upper(trim(coalesce(p_result, '')));
  v_id uuid; l record; v_out jsonb := '[]'; n_ok int := 0; n_skip int := 0; n_err int := 0;
begin
  if not public.is_marvin() then
    raise exception 'Only Marvin can set the manual check' using errcode = '42501';
  end if;
  if v_res not in ('PASS', 'FAIL', 'PENDING') then
    raise exception 'p_result must be PASS, FAIL or PENDING';
  end if;
  if coalesce(cardinality(p_lead_ids), 0) = 0 then raise exception 'p_lead_ids is empty'; end if;

  foreach v_id in array (select array_agg(distinct x) from unnest(p_lead_ids) x) loop
    select id, ref, manual_check into l from public.leads where id = v_id for update;
    if l.id is null then
      n_err := n_err + 1;
      v_out := v_out || jsonb_build_object('lead_id', v_id, 'status', 'not_found');
    elsif public.lead_is_frozen(v_id) then
      n_skip := n_skip + 1;
      v_out := v_out || jsonb_build_object('lead_id', v_id, 'code', 'SQ-' || l.ref, 'status', 'skipped_frozen',
                                           'manual_check', l.manual_check);
    elsif l.manual_check = v_res then
      n_skip := n_skip + 1;
      v_out := v_out || jsonb_build_object('lead_id', v_id, 'code', 'SQ-' || l.ref, 'status', 'unchanged',
                                           'manual_check', l.manual_check);
    else
      update public.leads set manual_check = v_res, manual_check_note = p_note,
             manual_check_by = 'marvin', manual_check_at = now()
       where id = v_id;
      perform public.log_activity('set_manual_check', 'lead', v_id, v_id,
        format('Manual check %s on %s%s (bulk)', v_res, public._lead_name(v_id), coalesce(': ' || p_note, '')),
        jsonb_build_object('result', v_res, 'note', p_note, 'previous', l.manual_check, 'bulk', true));
      n_ok := n_ok + 1;
      v_out := v_out || jsonb_build_object('lead_id', v_id, 'code', 'SQ-' || l.ref, 'status', 'updated',
                                           'from', l.manual_check, 'to', v_res);
    end if;
  end loop;

  return jsonb_build_object('status', 'done', 'result', v_res, 'updated', n_ok, 'skipped', n_skip,
                            'not_found', n_err, 'results', v_out);
end $$;

grant execute on function public.draft_save_blockers(uuid), public.set_manual_check_bulk(uuid[], text, text)
  to authenticated, service_role;
