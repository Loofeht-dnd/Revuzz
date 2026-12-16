-- Restore paid ownership that an older revuzz_save_account version could
-- delete. The coin_ledger is the durable record of every successful purchase,
-- so a purchase whose player_accessories / player_themes row is missing can be
-- recreated without charging the player twice.
insert into public.player_accessories (user_id, accessory_key, price_paid)
select distinct cl.user_id, split_part(cl.reason, ':', 3), a.price
from public.coin_ledger cl
join public.accessories a on a.key = split_part(cl.reason, ':', 3)
where cl.reason like 'buy:accessory:%'
  and cl.amount < 0
on conflict (user_id, accessory_key) do nothing;

insert into public.player_themes (user_id, theme_id)
select distinct cl.user_id, split_part(cl.reason, ':', 3)
from public.coin_ledger cl
join public.themes t on t.id = split_part(cl.reason, ':', 3)
where cl.reason like 'buy:theme:%'
  and cl.amount < 0
on conflict (user_id, theme_id) do nothing;
