-- Trade price is MRP divided by a company factor (default 1.175).
-- Standard trade discount is then (factor - 1) of that trade price: 17.50% at 1.175.
-- SO discount and special discount stay percentages of the trade price.
-- Saved orders keep the prices they were booked at.

alter table public.app_settings add column if not exists tp_factor numeric(8,4);
update public.app_settings set tp_factor = 1.175 where id = 1 and tp_factor is null;
alter table public.app_settings alter column tp_factor set default 1.175;
alter table public.app_settings alter column tp_factor set not null;
alter table public.app_settings drop constraint if exists app_settings_tp_factor_check;
alter table public.app_settings add constraint app_settings_tp_factor_check check (tp_factor > 1 and tp_factor <= 5);

update public.app_settings set so_discount_max_pct = 2.5 where id = 1 and so_discount_max_pct = 5;
update public.app_settings set extra_discount_max_pct = 60 where id = 1 and extra_discount_max_pct = 20;

create or replace function public.sync_product_tp() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_factor numeric;
begin
  if new.kind = 'promotional' or coalesce(new.mrp, 0) <= 0 then
    new.base_trp := 0;
    new.trade_discount_pct := 0;
    return new;
  end if;
  select tp_factor into v_factor from public.app_settings where id = 1;
  if v_factor is null or v_factor <= 1 then v_factor := 1.175; end if;
  new.base_trp := round(new.mrp / v_factor, 2);
  new.trade_discount_pct := round((new.mrp - new.base_trp) / new.mrp * 100, 2);
  return new;
end $$;

create or replace function public.apply_tp_factor() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.tp_factor is distinct from old.tp_factor then
    update public.products p
       set updated_at = now()
     where p.kind = 'saleable' and p.mrp > 0
       and p.base_trp is distinct from round(p.mrp / new.tp_factor, 2);
  end if;
  return new;
end $$;

-- Postgres 16 cannot turn a generated column into a plain one in place.
do $$
begin
  if exists (
    select 1
    from pg_attribute a
    join pg_class c on c.oid = a.attrelid
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relname = 'products' and a.attname = 'base_trp' and a.attgenerated <> ''
  ) then
    alter table public.products add column base_trp_stored numeric(12,2);
    update public.products set base_trp_stored = base_trp;
    drop view if exists public.v_stock;
    alter table public.products drop column base_trp;
    alter table public.products rename column base_trp_stored to base_trp;
    alter table public.products alter column base_trp set default 0;
    alter table public.products alter column base_trp set not null;
  end if;
end $$;

drop trigger if exists trg_sync_product_tp on public.products;
create trigger trg_sync_product_tp before insert or update on public.products
  for each row execute function public.sync_product_tp();
drop trigger if exists trg_apply_tp_factor on public.app_settings;
create trigger trg_apply_tp_factor after update on public.app_settings
  for each row execute function public.apply_tp_factor();

update public.products p
   set updated_at = now()
  from public.app_settings s
 where s.id = 1
   and (
     (p.kind = 'saleable' and p.mrp > 0 and p.base_trp is distinct from round(p.mrp / s.tp_factor, 2))
     or (p.kind = 'promotional' and (p.base_trp <> 0 or p.trade_discount_pct <> 0))
   );

create or replace view public.v_stock with (security_invoker = on) as
select sb.location_id, l.kind as location_kind, l.name as location_name, l.so_id,
  sb.batch_id, b.batch_no, b.mfg_date, b.expiry_date, (b.expiry_date - public.today_bd()) as days_to_expiry,
  sb.product_id, p.code as product_code, p.name as product_name, p.kind as product_kind, p.mrp, p.base_trp, p.reorder_level,
  sb.qty, round(sb.qty * p.base_trp, 2) as value_trp
from public.stock_balances sb
join public.locations l on l.id = sb.location_id
join public.batches b on b.id = sb.batch_id
join public.products p on p.id = sb.product_id;

grant select on public.v_stock to biory_app;
revoke execute on function public.sync_product_tp() from biory_app;
revoke execute on function public.apply_tp_factor() from biory_app;
