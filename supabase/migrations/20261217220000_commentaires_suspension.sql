-- Correction de deux commentaires du 17/12/2026 : la suspension d'un expert et sa levée
-- sont réservées au superviseur (vérifié par le test pgTAP 41), pas à tout gestionnaire.
comment on function public.suspend_expert(uuid,text,uuid) is 'Superviseur : suspend un expert (motif) ; les mandats sont retirés par expert_suspend_internal.';
comment on function public.lift_expert_suspension(uuid,text) is 'Superviseur : lève la suspension d''un expert (il retrouve la carte, aucun mandat ne lui est rendu).';
