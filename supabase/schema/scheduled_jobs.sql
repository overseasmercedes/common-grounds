
-- --------------------------------------------------
-- COMMON GROUNDS SCHEDULED DATABASE JOBS
-- --------------------------------------------------

-- Enable automatic database scheduling.

create extension if not exists pg_cron;


-- Automatically activate upcoming leases.
-- This job runs every five minutes.

select cron.schedule(

    'activate-upcoming-residency-leases',

    '*/5 * * * *',

    $job$

        select *
        from public.process_upcoming_leases();

    $job$

);
