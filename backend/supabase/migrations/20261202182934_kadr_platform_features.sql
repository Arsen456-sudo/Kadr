create table public.app_features (
  platform text primary key check (platform in ('ios','android')),
  inbox_enabled boolean not null default true,
  updated_at timestamptz not null default now()
);
alter table public.app_features enable row level security;
revoke all on public.app_features from anon, authenticated;
grant select on public.app_features to anon, authenticated;
create policy app_features_read on public.app_features for select to anon, authenticated using (true);
insert into public.app_features(platform) values ('ios'), ('android');
create function private.stamp_app_features() returns trigger language plpgsql security invoker set search_path='' as $$
begin
  new.updated_at = clock_timestamp();
  return new;
end;
$$;
revoke all on function private.stamp_app_features() from public, anon, authenticated;
create trigger stamp_app_features before update on public.app_features for each row execute function private.stamp_app_features();
alter table public.app_features replica identity full;
alter publication supabase_realtime add table public.app_features;
comment on table public.app_features is 'Operator-controlled availability. Only dashboard/database administrators may update. Platforms are independent; normal user authorization remains unchanged.';
