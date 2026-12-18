-- Stockage des fichiers (18/12/2026).
-- 1. Les trois espaces de stockage existent en production mais deux n'étaient créés par aucune migration :
--    on les déclare (sans effet en production, « on conflict do nothing »), pour que la CI les ait aussi.
-- 2. Envoi et remplacement des photos de rapport : jusqu'ici, n'importe quel expert pouvait déposer un fichier
--    dans le dossier de n'importe quel mandat (rapports/<mandat>/...). Désormais, seul l'expert affecté au mandat
--    le peut. Vérifié en production : toutes les photos déjà envoyées l'ont été par l'expert affecté.
insert into storage.buckets (id, name, public) values
  ('documents', 'documents', false),
  ('organization-logos', 'organization-logos', true)
on conflict (id) do nothing;

drop policy if exists "documents : upload des photos de rapport par un expert" on storage.objects;
create policy "documents : upload des photos de rapport par un expert" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'documents' and (storage.foldername(name))[1] = 'rapports' and public.is_expert()
              and exists (select 1 from public.mandates m
                           where m.id::text = (storage.foldername(name))[2]
                             and m.assigned_expert_id = public.current_expert_id()));

drop policy if exists "documents : remplacement de ses propres photos" on storage.objects;
create policy "documents : remplacement de ses propres photos" on storage.objects
  for update to authenticated
  using (bucket_id = 'documents' and (storage.foldername(name))[1] = 'rapports' and owner = auth.uid())
  with check (bucket_id = 'documents' and (storage.foldername(name))[1] = 'rapports' and owner = auth.uid()
              and exists (select 1 from public.mandates m
                           where m.id::text = (storage.foldername(name))[2]
                             and m.assigned_expert_id = public.current_expert_id()));
