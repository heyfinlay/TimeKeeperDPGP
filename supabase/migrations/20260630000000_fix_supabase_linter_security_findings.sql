-- Resolve Supabase database linter security findings for exposed public schema objects.
-- - Convert listed views from SECURITY DEFINER behavior to SECURITY INVOKER.
-- - Enable RLS on public tables flagged as exposed without RLS.
-- - Add least-privilege policies for telemetry, wallet accounting, and timing result data.

alter view if exists public.wallet_balances set (security_invoker = true);
alter view if exists public.race_control_events set (security_invoker = true);
alter view if exists public.race_results_view set (security_invoker = true);
alter view if exists public.championship_lineup_view set (security_invoker = true);
alter view if exists public.live_driver_gaps set (security_invoker = true);
alter view if exists public.driver_standings_view set (security_invoker = true);
alter view if exists public.team_standings_view set (security_invoker = true);
alter view if exists public.live_driver_standings set (security_invoker = true);
alter view if exists public.sports_provider_health set (security_invoker = true);
alter view if exists public.wallet_admin_accounts set (security_invoker = true);

-- quote_telemetry is written by SECURITY DEFINER quote/pricing RPCs. Do not expose
-- inserts or updates directly through PostgREST; admins may inspect sampled telemetry.
do $$
begin
  if to_regclass('public.quote_telemetry') is not null then
    execute 'alter table public.quote_telemetry enable row level security';
    execute 'alter table public.quote_telemetry force row level security';

    execute 'drop policy if exists "quote_telemetry_admin_select" on public.quote_telemetry';
    execute 'drop policy if exists "quote_telemetry_no_direct_writes" on public.quote_telemetry';

    execute 'create policy "quote_telemetry_admin_select" on public.quote_telemetry for select to authenticated using (public.is_admin())';
    execute 'create policy "quote_telemetry_no_direct_writes" on public.quote_telemetry for all to authenticated using (false) with check (false)';

    execute 'revoke all on table public.quote_telemetry from anon, authenticated';
    execute 'grant select on table public.quote_telemetry to authenticated';
  end if;
end $$;

-- market_wallets holds house/market accounting. Keep it admin-only and block all anon access.
do $$
begin
  if to_regclass('public.market_wallets') is not null then
    execute 'alter table public.market_wallets enable row level security';
    execute 'alter table public.market_wallets force row level security';

    execute 'drop policy if exists "market_wallets_admin_read" on public.market_wallets';
    execute 'drop policy if exists "market_wallets_admin_all" on public.market_wallets';

    execute 'create policy "market_wallets_admin_read" on public.market_wallets for select to authenticated using (public.is_admin())';
    execute 'create policy "market_wallets_admin_all" on public.market_wallets for all to authenticated using (public.is_admin()) with check (public.is_admin())';

    execute 'revoke all on table public.market_wallets from anon, authenticated';
    execute 'grant select on table public.market_wallets to authenticated';
  end if;
end $$;

-- timing_results exists on the deployed project and includes session_id. Restrict it
-- to admins, session creators, and session members. If a drifted copy lacks
-- session_id, fall back to admin-only access rather than exposing rows broadly.
do $$
declare
  has_session_id boolean;
begin
  if to_regclass('public.timing_results') is not null then
    select exists (
      select 1
      from information_schema.columns
      where table_schema = 'public'
        and table_name = 'timing_results'
        and column_name = 'session_id'
    ) into has_session_id;

    execute 'alter table public.timing_results enable row level security';
    execute 'alter table public.timing_results force row level security';

    execute 'drop policy if exists "timing_results_session_select" on public.timing_results';
    execute 'drop policy if exists "timing_results_session_insert" on public.timing_results';
    execute 'drop policy if exists "timing_results_session_update" on public.timing_results';
    execute 'drop policy if exists "timing_results_admin_delete" on public.timing_results';

    if has_session_id then
      execute $policy$
        create policy "timing_results_session_select"
          on public.timing_results
          for select
          to authenticated
          using (
            public.is_admin()
            or exists (
              select 1 from public.sessions
              where sessions.id = timing_results.session_id
                and sessions.created_by = auth.uid()
            )
            or exists (
              select 1 from public.session_members
              where session_members.session_id = timing_results.session_id
                and session_members.user_id = auth.uid()
            )
          )
      $policy$;

      execute $policy$
        create policy "timing_results_session_insert"
          on public.timing_results
          for insert
          to authenticated
          with check (
            public.is_admin()
            or exists (
              select 1 from public.sessions
              where sessions.id = timing_results.session_id
                and sessions.created_by = auth.uid()
            )
            or exists (
              select 1 from public.session_members
              where session_members.session_id = timing_results.session_id
                and session_members.user_id = auth.uid()
            )
          )
      $policy$;

      execute $policy$
        create policy "timing_results_session_update"
          on public.timing_results
          for update
          to authenticated
          using (
            public.is_admin()
            or exists (
              select 1 from public.sessions
              where sessions.id = timing_results.session_id
                and sessions.created_by = auth.uid()
            )
            or exists (
              select 1 from public.session_members
              where session_members.session_id = timing_results.session_id
                and session_members.user_id = auth.uid()
            )
          )
          with check (
            public.is_admin()
            or exists (
              select 1 from public.sessions
              where sessions.id = timing_results.session_id
                and sessions.created_by = auth.uid()
            )
            or exists (
              select 1 from public.session_members
              where session_members.session_id = timing_results.session_id
                and session_members.user_id = auth.uid()
            )
          )
      $policy$;

      execute $policy$
        create policy "timing_results_admin_delete"
          on public.timing_results
          for delete
          to authenticated
          using (
            public.is_admin()
            or exists (
              select 1 from public.sessions
              where sessions.id = timing_results.session_id
                and sessions.created_by = auth.uid()
            )
          )
      $policy$;
    else
      execute 'create policy "timing_results_session_select" on public.timing_results for select to authenticated using (public.is_admin())';
      execute 'create policy "timing_results_session_insert" on public.timing_results for insert to authenticated with check (public.is_admin())';
      execute 'create policy "timing_results_session_update" on public.timing_results for update to authenticated using (public.is_admin()) with check (public.is_admin())';
      execute 'create policy "timing_results_admin_delete" on public.timing_results for delete to authenticated using (public.is_admin())';
    end if;

    execute 'revoke all on table public.timing_results from anon, authenticated';
    execute 'grant select, insert, update, delete on table public.timing_results to authenticated';
  end if;
end $$;
