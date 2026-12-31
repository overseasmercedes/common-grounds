
-- Enable automatic database scheduling.
create extension if not exists pg_cron;

-- Activate upcoming residency leases every five minutes.
select cron.schedule(
  'activate-upcoming-residency-leases',
  '*/5 * * * *',
  $job$
    select public.process_upcoming_leases();
  $job$
);

-- Check club inactivity and abandonment every day.
-- Runs at 10:00 AM UTC.
select cron.schedule(
  'process-club-lifecycle',
  '0 10 * * *',
  $job$
    select public.process_club_lifecycle();
  $job$
);
