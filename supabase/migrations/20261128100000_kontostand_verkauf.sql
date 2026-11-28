-- Kontostand = alle Münz-Ereignisse (auch Verkäufe) minus Gekauftes.
-- Seit 20261118150000 zählt verdient() Verkäufe nicht mehr (nur fürs Freischalten gewollt, Jazz 2026-11-18 M1/M9);
-- kontostand() nutzte verdient(), darum kam Geld aus Verkäufen nicht mehr aufs Konto (Jazz 2026-11-28: Verkäufe wieder aufs Konto).
create or replace function public.kontostand(p_schueler uuid) returns integer
language sql stable set search_path = '' as $$
  select (coalesce((select sum(muenzen) from public.muenz_ereignisse where schueler_id = p_schueler), 0)
    - coalesce((select sum(preis) from public.besitz where schueler_id = p_schueler), 0))::integer
$$;
