-- Ajoute les conventions (agreements) en fin de vue pour préremplir la modification du profil expert.
create or replace view public.experts_with_profiles as
 SELECT e.id, e.user_id, e.organization_id, e.company_name, e.trade_name, e.siret, e.specialty, e.coverage_zone, e.rating, e.phone, e.email, e.address_line_1, e.address_line_2, e.postal_code, e.city, e.country, e.latitude, e.longitude, e.created_at, e.updated_at, e.photo_url, e.status_experts, e.first_name, e.last_name,
    COALESCE(json_agg(json_build_object('id', ep.id, 'code', ep.code, 'label', ep.label, 'icon', ep.icon, 'color', ep.color) ORDER BY ep.sort_order) FILTER (WHERE ep.id IS NOT NULL), '[]'::json)::jsonb AS profiles,
    count(ep.id) AS profile_count,
    up.last_seen_at,
    COALESCE(up.last_seen_at > (now() - '00:05:00'::interval), false) AS is_online,
    oe.added_at AS base_added_at,
    CASE
        WHEN oe.id IS NULL THEN NULL::text
        WHEN (EXISTS ( SELECT 1 FROM mandate_assignments a JOIN mandates m ON m.id = a.mandate_id
                       WHERE a.expert_id = e.id AND m.insurance_org_id = oe.organization_id)) THEN 'actif'::text
        ELSE 'new'::text
    END AS base_status,
    e.suspended_at,
    e.suspension_reason,
    e.agreements
   FROM experts e
     LEFT JOIN expert_profile_assignments epa ON e.id = epa.expert_id
     LEFT JOIN expert_profiles ep ON epa.profile_id = ep.id AND ep.is_active = true
     LEFT JOIN user_profiles up ON up.id = e.user_id
     LEFT JOIN org_experts oe ON oe.expert_id = e.id AND oe.organization_id = current_user_organization_id()
  WHERE auth.role() = 'service_role'::text OR is_manager() AND oe.id IS NOT NULL OR e.user_id = auth.uid()
  GROUP BY e.id, up.last_seen_at, oe.id, oe.added_at, oe.organization_id;
