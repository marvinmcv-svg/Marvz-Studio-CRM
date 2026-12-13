-- Squad CRM: every lead plus its drafts, one row per draft (leads with no draft get one row).
-- Paste into Supabase > SQL Editor on the production project, Run, then "Download CSV".
select
  'SQ-' || l.ref                         as sq,
  c.name                                 as business,
  l.stage,
  l.manual_check,
  l.domain_status,
  l.on_hold,
  l.market_code                          as market,
  c.city,
  c.country,
  l.industry,
  c.website,
  c.instagram,
  k.full_name                            as contact_name,
  k.email,
  k.phone,
  l.fit_score,
  l.source,
  l.created_at::date                     as lead_created,
  d.status                               as draft_status,
  d.channel                              as draft_channel,
  d.recipient                            as draft_recipient,
  d.language                             as draft_language,
  d.subject                              as draft_subject,
  d.body                                 as draft_body,
  d.created_at::date                     as draft_created
from public.leads l
join public.companies c      on c.id = l.company_id
left join public.contacts k  on k.id = l.contact_id
left join public.outreach_drafts d on d.lead_id = l.id
order by l.ref, d.created_at;
