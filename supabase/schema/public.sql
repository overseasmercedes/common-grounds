


SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;


CREATE SCHEMA IF NOT EXISTS "public";


ALTER SCHEMA "public" OWNER TO "pg_database_owner";


COMMENT ON SCHEMA "public" IS 'standard public schema';



CREATE OR REPLACE FUNCTION "public"."activate_upcoming_lease"("p_residency_id" "uuid") RETURNS boolean
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$

declare

    -- Store the current residency.

    v_residency public.residencies%rowtype;

    -- Store the upcoming lease.

    v_upcoming public.residency_upcoming_leases%rowtype;

    -- Store today's date.

    v_today date;

    -- Store the new verification expiration.

    v_new_expiration timestamptz;


begin


    -- --------------------------------------------------
    -- 1. RETRIEVE AND LOCK THE CURRENT RESIDENCY
    -- --------------------------------------------------

    select *

    into v_residency

    from public.residencies

    where id = p_residency_id

    for update;


    if not found then

        return false;

    end if;



    -- --------------------------------------------------
    -- 2. RETRIEVE AND LOCK THE UPCOMING LEASE
    -- --------------------------------------------------

    select *

    into v_upcoming

    from public.residency_upcoming_leases

    where residency_id = v_residency.id

    for update;


    if not found then

        return false;

    end if;



    -- --------------------------------------------------
    -- 3. CHECK WHETHER THE LEASE HAS STARTED
    -- --------------------------------------------------

    v_today :=

        (now() at time zone 'UTC')::date;


    -- Do not activate future leases prematurely.

    if v_upcoming.lease_start_date > v_today then

        return false;

    end if;



    -- --------------------------------------------------
    -- 4. CONFIRM RESIDENCY ELIGIBILITY
    -- --------------------------------------------------

    -- Never restore revoked or terminated residencies.

    if v_residency.verification_status
        is distinct from 'verified'

        or v_residency.verified_at is null

        or v_residency.verified_at > now()

        or v_residency.verification_expires_at is null

        or v_residency.moved_out_at is not null

    then

        return false;

    end if;



    -- --------------------------------------------------
    -- 5. CONFIRM THE HOUSEHOLD IS STILL ACTIVE
    -- --------------------------------------------------

    perform 1

    from public.households h

    join public.units u
        on u.id = h.unit_id

    join public.communities c
        on c.id = u.community_id

    where h.id = v_residency.household_id

    and h.ended_at is null

    and h.started_at <= now()

    and u.is_active = true

    and c.is_active = true

    for share of h, u, c;


    if not found then

        return false;

    end if;



    -- --------------------------------------------------
    -- 6. CHECK FOR CHANGES SINCE SCHEDULING
    -- --------------------------------------------------

    -- Do not overwrite a residency that has already
    -- been reconfirmed since the upcoming lease was saved.

    if v_residency.last_confirmed_at
        >= v_upcoming.confirmed_at

    then

        return false;

    end if;


    -- Revalidate the upcoming lease against the
    -- current residency and original confirmation time.

    v_new_expiration :=

        public.validate_upcoming_lease(

            v_residency.lease_type,

            v_residency.lease_start_date,

            v_residency.lease_end_date,

            v_residency.verification_expires_at,

            v_upcoming.lease_type,

            v_upcoming.lease_start_date,

            v_upcoming.lease_end_date,

            v_upcoming.confirmed_at

        );



    -- --------------------------------------------------
    -- 7. RECORD THE RENEWAL HISTORY
    -- --------------------------------------------------

    insert into public.residency_renewals (

        residency_id,

        previous_lease_type,

        previous_lease_start_date,

        previous_lease_end_date,

        previous_confirmed_at,

        previous_verification_expires_at,

        new_lease_type,

        new_lease_start_date,

        new_lease_end_date,

        new_verification_expires_at,

        confirmed_at,

        renewal_method

    )

    values (

        v_residency.id,

        v_residency.lease_type,

        v_residency.lease_start_date,

        v_residency.lease_end_date,

        v_residency.last_confirmed_at,

        v_residency.verification_expires_at,

        v_upcoming.lease_type,

        v_upcoming.lease_start_date,

        v_upcoming.lease_end_date,

        v_new_expiration,

        v_upcoming.confirmed_at,

        'self_confirmation'

    );



    -- --------------------------------------------------
    -- 8. ACTIVATE THE NEW LEASE
    -- --------------------------------------------------

    -- Preserve the residency, user and household.

    update public.residencies

    set

        lease_type = v_upcoming.lease_type,

        lease_start_date = v_upcoming.lease_start_date,

        lease_end_date = v_upcoming.lease_end_date,

        last_confirmed_at = v_upcoming.confirmed_at,

        verification_expires_at = v_new_expiration

    where id = v_residency.id;



    -- --------------------------------------------------
    -- 9. REMOVE THE COMPLETED UPCOMING LEASE
    -- --------------------------------------------------

    -- The lease information is now preserved in
    -- the current residency and renewal history.

    delete from public.residency_upcoming_leases

    where id = v_upcoming.id;



    -- --------------------------------------------------
    -- 10. CONFIRM SUCCESSFUL ACTIVATION
    -- --------------------------------------------------

    return true;


end;

$$;


ALTER FUNCTION "public"."activate_upcoming_lease"("p_residency_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."approve_residency_request"("p_request_id" "uuid", "p_confirmed_household_id" "uuid" DEFAULT NULL::"uuid", "p_review_notes" "text" DEFAULT NULL::"text") RETURNS "uuid"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$

declare

    -- Store the residency request.
    v_request public.residency_requests%rowtype;

    -- Store apartment and household information.
    v_unit_id uuid;
    v_unit_active boolean;
    v_household_id uuid;

    -- Store the new residency ID.
    v_residency_id uuid;

    -- Store verification and expiration dates.
    v_confirmed_at timestamptz;
    v_expiration timestamptz;

begin


    -- --------------------------------------------------
    -- 3. RETRIEVE THE RESIDENCY REQUEST
    -- --------------------------------------------------

    select *

    into v_request

    from public.residency_requests

    where id = p_request_id

    for update;


    -- Confirm that the request exists.

    if not found then

        raise exception
            'Residency request not found.';

    end if;


    -- Only pending requests can be approved.

    if v_request.status <> 'pending' then

        raise exception
            'This request is not pending.';

    end if;


    -- --------------------------------------------------
    -- 4. CALCULATE VERIFICATION EXPIRATION
    -- --------------------------------------------------

    -- Record when the residency is being confirmed.

    v_confirmed_at := now();


    -- Calculate expiration using the submitted lease.
    -- Invalid or missing lease dates prevent approval.

    v_expiration :=
        public.calculate_residency_expiration(

            v_request.lease_type,

            v_request.lease_start_date,

            v_request.lease_end_date,

            v_confirmed_at

        );


    -- --------------------------------------------------
    -- 5. CONFIRM THE COMMUNITY IS ACTIVE
    -- --------------------------------------------------

    perform 1

    from public.communities

    where id = v_request.community_id

    and is_active = true

    for update;


    if not found then

        raise exception
            'This community is not active.';

    end if;


    -- --------------------------------------------------
    -- 6. FIND THE APARTMENT UNIT
    -- --------------------------------------------------

    select

        id,
        is_active

    into

        v_unit_id,
        v_unit_active

    from public.units

    where community_id = v_request.community_id

    and lower(trim(unit_number)) =
        lower(trim(v_request.unit_number))

    for update;


    -- Create the apartment if it does not exist.

    if v_unit_id is null then

        insert into public.units (

            community_id,
            unit_number

        )

        values (

            v_request.community_id,
            trim(v_request.unit_number)

        )

        returning id into v_unit_id;


    -- Prevent approval for inactive apartments.

    elsif v_unit_active is not true then

        raise exception
            'This apartment unit is inactive.';

    end if;


    -- --------------------------------------------------
    -- 7. FIND THE ACTIVE HOUSEHOLD
    -- --------------------------------------------------

    select id

    into v_household_id

    from public.households

    where unit_id = v_unit_id

    and ended_at is null

    for update;


    -- Create a household if none currently exists.

    if v_household_id is null then


        -- Reject outdated household confirmations.

        if p_confirmed_household_id is not null then

            raise exception
                'The confirmed household is no longer active.';

        end if;


        insert into public.households (

            unit_id,
            started_at

        )

        values (

            v_unit_id,
            now()

        )

        returning id into v_household_id;


    else


        -- An occupied apartment requires explicit
        -- confirmation of its existing household.

        if p_confirmed_household_id
            is distinct from v_household_id then

            raise exception
                'Existing household requires confirmation.';

        end if;


    end if;


    -- --------------------------------------------------
    -- 8. PREVENT DUPLICATE RESIDENCIES
    -- --------------------------------------------------

    if exists (

        select 1

        from public.residencies

        where user_id = v_request.user_id

        and household_id = v_household_id

        and moved_out_at is null

        and verification_status in (
            'pending',
            'verified'
        )

    ) then

        raise exception
            'This person already has an open residency in this household.';

    end if;


    -- --------------------------------------------------
    -- 9. CREATE THE VERIFIED RESIDENCY
    -- --------------------------------------------------

    insert into public.residencies (

        user_id,

        household_id,

        verification_status,

        verified_at,

        verification_expires_at,

        lease_type,

        lease_start_date,

        lease_end_date,

        last_confirmed_at

    )

    values (

        v_request.user_id,

        v_household_id,

        'verified',

        v_confirmed_at,

        v_expiration,

        v_request.lease_type,

        v_request.lease_start_date,

        v_request.lease_end_date,

        v_confirmed_at

    )

    returning id into v_residency_id;


    -- --------------------------------------------------
    -- 10. MARK THE REQUEST AS APPROVED
    -- --------------------------------------------------

    update public.residency_requests

    set

        status = 'approved',

        reviewed_at = now(),

        review_notes = p_review_notes

    where id = p_request_id;


    -- Return the newly created residency ID.

    return v_residency_id;


end;

$$;


ALTER FUNCTION "public"."approve_residency_request"("p_request_id" "uuid", "p_confirmed_household_id" "uuid", "p_review_notes" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."approve_residency_request"("p_request_id" "uuid", "p_verification_expires_at" timestamp with time zone, "p_confirmed_household_id" "uuid" DEFAULT NULL::"uuid", "p_review_notes" "text" DEFAULT NULL::"text") RETURNS "uuid"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$

declare

    -- Store the residency request.
    v_request public.residency_requests%rowtype;

    -- Store the apartment unit ID.
    v_unit_id uuid;

    -- Store the apartment's active status.
    v_unit_active boolean;

    -- Store the household ID.
    v_household_id uuid;

    -- Store the new residency ID.
    v_residency_id uuid;

begin

    -- --------------------------------------------------
    -- 1. VALIDATE THE REQUEST
    -- --------------------------------------------------

    -- Verification must expire at a future date.
    if p_verification_expires_at is null
       or p_verification_expires_at <= now() then

        raise exception
            'Verification expiration must be in the future.';

    end if;


    -- Find and lock the request while processing it.
    -- This prevents simultaneous approval of the same request.

    select *
    into v_request

    from public.residency_requests

    where id = p_request_id

    for update;


    -- Stop if the request does not exist.

    if not found then

        raise exception 'Residency request not found.';

    end if;


    -- Only pending requests can be approved.

    if v_request.status <> 'pending' then

        raise exception 'This request is not pending.';

    end if;


    -- Confirm that the community is still active.
    -- Lock the community during approval.

    perform 1

    from public.communities

    where id = v_request.community_id
    and is_active = true

    for update;


    if not found then

        raise exception 'This community is not active.';

    end if;


    -- --------------------------------------------------
    -- 2. FIND OR CREATE THE APARTMENT UNIT
    -- --------------------------------------------------

    -- Search for the unit without considering capitalization
    -- or surrounding spaces.

    select id, is_active

    into v_unit_id, v_unit_active

    from public.units

    where community_id = v_request.community_id

    and lower(trim(unit_number)) =
        lower(trim(v_request.unit_number))

    for update;


    -- Create the unit if it does not already exist.

    if v_unit_id is null then

        insert into public.units (

            community_id,
            unit_number

        )

        values (

            v_request.community_id,
            trim(v_request.unit_number)

        )

        returning id into v_unit_id;


    -- Do not approve residency in an inactive unit.

    elsif v_unit_active is not true then

        raise exception 'This apartment unit is inactive.';

    end if;


    -- --------------------------------------------------
    -- 3. FIND OR CREATE THE HOUSEHOLD
    -- --------------------------------------------------

    -- Check whether the unit has an active household.

    select id

    into v_household_id

    from public.households

    where unit_id = v_unit_id
    and ended_at is null

    for update;


    -- Create a household if one does not exist.

    if v_household_id is null then

        -- Stop if an administrator expected an existing
        -- household that is no longer active.

        if p_confirmed_household_id is not null then

            raise exception
                'The confirmed household is no longer active.';

        end if;


        insert into public.households (

            unit_id,
            started_at

        )

        values (

            v_unit_id,
            now()

        )

        returning id into v_household_id;

    else

        -- An existing household requires explicit approval.
        -- The administrator must confirm its exact ID.

        if p_confirmed_household_id
           is distinct from v_household_id then

            raise exception
                'Existing household requires confirmation.';

        end if;

    end if;


    -- --------------------------------------------------
    -- 4. CHECK FOR DUPLICATE RESIDENCY
    -- --------------------------------------------------

    -- Prevent duplicate open residencies for the same
    -- person within the same household.

    if exists (

        select 1

        from public.residencies

        where user_id = v_request.user_id
        and household_id = v_household_id
        and moved_out_at is null

        and verification_status in (
            'pending',
            'verified'
        )

    ) then

        raise exception
            'This person already has an open residency in this household.';

    end if;


    -- --------------------------------------------------
    -- 5. CREATE VERIFIED RESIDENCY
    -- --------------------------------------------------

    insert into public.residencies (

        user_id,
        household_id,
        verification_status,
        verified_at,
        verification_expires_at

    )

    values (

        v_request.user_id,
        v_household_id,
        'verified',
        now(),
        p_verification_expires_at

    )

    returning id into v_residency_id;


    -- --------------------------------------------------
    -- 6. APPROVE THE ORIGINAL REQUEST
    -- --------------------------------------------------

    update public.residency_requests

    set

        status = 'approved',
        reviewed_at = now(),
        review_notes = p_review_notes

    where id = p_request_id;


    -- Return the new residency ID.

    return v_residency_id;

end;

$$;


ALTER FUNCTION "public"."approve_residency_request"("p_request_id" "uuid", "p_verification_expires_at" timestamp with time zone, "p_confirmed_household_id" "uuid", "p_review_notes" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."calculate_residency_expiration"("p_lease_type" "text", "p_lease_start_date" "date", "p_lease_end_date" "date", "p_confirmed_at" timestamp with time zone) RETURNS timestamp with time zone
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$

declare

    -- Store the annual renewal deadline.
    v_annual_expiration timestamptz;

    -- Store the lease expiration deadline.
    v_lease_expiration timestamptz;

    -- Store the confirmation date.
    v_confirmation_date date;

begin


    -- --------------------------------------------------
    -- 2. VALIDATE REQUIRED INFORMATION
    -- --------------------------------------------------

    if p_lease_type is null

        or p_lease_type not in (
            'fixed_term',
            'month_to_month'
        )

    then

        raise exception 'Invalid lease type.';

    end if;


    if p_lease_start_date is null then

        raise exception 'Lease start date is required.';

    end if;


    if p_confirmed_at is null then

        raise exception 'Confirmation date is required.';

    end if;


    -- Use a consistent time zone for date calculations.

    v_confirmation_date :=
        (p_confirmed_at at time zone 'UTC')::date;


    -- --------------------------------------------------
    -- 3. VALIDATE THE LEASE START DATE
    -- --------------------------------------------------

    -- Residents must already be occupying the apartment
    -- before receiving verified community access.

    if p_lease_start_date > v_confirmation_date then

        raise exception
            'Lease has not started yet.';

    end if;


    -- --------------------------------------------------
    -- 4. CALCULATE THE ANNUAL RENEWAL DEADLINE
    -- --------------------------------------------------

    -- Require confirmation at least once every year.

    v_annual_expiration :=

        (
            (p_confirmed_at at time zone 'UTC')
            + interval '1 year'
        ) at time zone 'UTC';


    -- --------------------------------------------------
    -- 5. HANDLE MONTH-TO-MONTH LEASES
    -- --------------------------------------------------

    if p_lease_type = 'month_to_month' then

        -- Month-to-month leases have no fixed end date.

        if p_lease_end_date is not null then

            raise exception
                'Month-to-month leases cannot have a fixed end date.';

        end if;


        -- Require annual residency confirmation.

        return v_annual_expiration;

    end if;


    -- --------------------------------------------------
    -- 6. VALIDATE FIXED-TERM LEASES
    -- --------------------------------------------------

    if p_lease_end_date is null then

        raise exception
            'Lease end date is required.';

    end if;


    if p_lease_end_date < p_lease_start_date then

        raise exception
            'Lease end date cannot precede the start date.';

    end if;


    if p_lease_end_date < v_confirmation_date then

        raise exception
            'Lease has already expired.';

    end if;


    -- --------------------------------------------------
    -- 7. CALCULATE THE LEASE EXPIRATION
    -- --------------------------------------------------

    -- Allow access through the recorded lease end date.
    -- Expiration occurs at the start of the following day.

    v_lease_expiration :=

        (p_lease_end_date + 1)::timestamp
        at time zone 'UTC';


    -- --------------------------------------------------
    -- 8. RETURN THE EARLIEST DEADLINE
    -- --------------------------------------------------

    -- Access expires at the lease deadline or the
    -- annual confirmation deadline, whichever comes first.

    return least(

        v_annual_expiration,

        v_lease_expiration

    );


end;

$$;


ALTER FUNCTION "public"."calculate_residency_expiration"("p_lease_type" "text", "p_lease_start_date" "date", "p_lease_end_date" "date", "p_confirmed_at" timestamp with time zone) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_effective_residency_expiration"("p_residency_id" "uuid") RETURNS timestamp with time zone
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$

declare

    -- Store the current residency.

    v_residency public.residencies%rowtype;

    -- Store the upcoming lease.

    v_upcoming public.residency_upcoming_leases%rowtype;

    -- Store the effective expiration.

    v_effective_expiration timestamptz;

    -- Store today's date.

    v_today date :=
        (now() at time zone 'UTC')::date;


begin


    -- --------------------------------------------------
    -- 1. FIND THE RESIDENCY
    -- --------------------------------------------------

    select *

    into v_residency

    from public.residencies

    where id = p_residency_id;


    if not found then

        return null;

    end if;



    -- --------------------------------------------------
    -- 2. VALIDATE RESIDENCY ELIGIBILITY
    -- --------------------------------------------------

    -- An upcoming lease must never restore access
    -- to a revoked or former resident.

    if v_residency.verification_status
        is distinct from 'verified'

        or v_residency.verified_at is null

        or v_residency.verified_at > now()

        or v_residency.verification_expires_at is null

        or v_residency.moved_out_at is not null

    then

        return null;

    end if;



    -- --------------------------------------------------
    -- 3. VALIDATE HOUSEHOLD AND COMMUNITY
    -- --------------------------------------------------

    -- Require an active household, unit and community.

    if not exists (

        select 1

        from public.households h

        join public.units u
            on u.id = h.unit_id

        join public.communities c
            on c.id = u.community_id

        where h.id = v_residency.household_id

        and h.ended_at is null

        and h.started_at <= now()

        and u.is_active = true

        and c.is_active = true

    ) then

        return null;

    end if;



    -- --------------------------------------------------
    -- 4. FIND THE UPCOMING LEASE
    -- --------------------------------------------------

    select *

    into v_upcoming

    from public.residency_upcoming_leases

    where residency_id = v_residency.id;


    -- If there is no upcoming lease, use the
    -- current verification expiration.

    if not found then

        return v_residency.verification_expires_at;

    end if;



    -- --------------------------------------------------
    -- 5. CHECK WHETHER THE NEW LEASE HAS STARTED
    -- --------------------------------------------------

    -- Future leases cannot grant early access.

    if v_upcoming.lease_start_date > v_today then

        return v_residency.verification_expires_at;

    end if;



    -- --------------------------------------------------
    -- 6. CHECK FOR OUTDATED CONFIRMATION
    -- --------------------------------------------------

    -- Ignore an upcoming lease if the residency
    -- has been confirmed more recently.

    if v_residency.last_confirmed_at
        >= v_upcoming.confirmed_at

        or v_upcoming.confirmed_at > now()

    then

        return v_residency.verification_expires_at;

    end if;



    -- --------------------------------------------------
    -- 7. VALIDATE THE UPCOMING LEASE
    -- --------------------------------------------------

    begin

        -- Reuse our existing validation rules.
        -- Evaluate the lease using the original
        -- confirmation date.

        v_effective_expiration :=

            public.validate_upcoming_lease(

                v_residency.lease_type,

                v_residency.lease_start_date,

                v_residency.lease_end_date,

                v_residency.verification_expires_at,

                v_upcoming.lease_type,

                v_upcoming.lease_start_date,

                v_upcoming.lease_end_date,

                v_upcoming.confirmed_at

            );


    exception

        when sqlstate 'P0001' then

            -- Invalid upcoming leases must not
            -- extend verification.

            return v_residency.verification_expires_at;


    end;



    -- --------------------------------------------------
    -- 8. RETURN THE EFFECTIVE EXPIRATION
    -- --------------------------------------------------

    return v_effective_expiration;


end;

$$;


ALTER FUNCTION "public"."get_effective_residency_expiration"("p_residency_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_my_communities"() RETURNS TABLE("residency_id" "uuid", "community_id" "uuid", "community_name" "text", "unit_number" "text", "verified_at" timestamp with time zone, "verification_expires_at" timestamp with time zone, "lease_type" "text", "lease_start_date" "date", "lease_end_date" "date", "last_confirmed_at" timestamp with time zone)
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$


    -- --------------------------------------------------
    -- 1. RETRIEVE COMMUNITY MEMBERSHIP INFORMATION
    -- --------------------------------------------------

    select

        r.id,

        c.id,

        c.name,

        u.unit_number,

        r.verified_at,


        -- Return the effective expiration instead
        -- of relying only on the stored expiration.

        effective.expiration,


        -- Return the upcoming lease information
        -- if the lease has already started and is valid.

        case

            when effective.expiration >
                r.verification_expires_at

            then upcoming.lease_type

            else r.lease_type

        end,


        case

            when effective.expiration >
                r.verification_expires_at

            then upcoming.lease_start_date

            else r.lease_start_date

        end,


        case

            when effective.expiration >
                r.verification_expires_at

            then upcoming.lease_end_date

            else r.lease_end_date

        end,


        case

            when effective.expiration >
                r.verification_expires_at

            then upcoming.confirmed_at

            else r.last_confirmed_at

        end



    -- --------------------------------------------------
    -- 2. CONNECT THE MEMBERSHIP RECORDS
    -- --------------------------------------------------

    from public.residencies r


    -- Find the resident's household.

    join public.households h

        on r.household_id = h.id


    -- Find the household's apartment unit.

    join public.units u

        on h.unit_id = u.id


    -- Find the apartment community.

    join public.communities c

        on u.community_id = c.id


    -- Retrieve an upcoming lease if one exists.

    left join public.residency_upcoming_leases upcoming

        on upcoming.residency_id = r.id



    -- --------------------------------------------------
    -- 3. CALCULATE EFFECTIVE VERIFICATION
    -- --------------------------------------------------

    -- Calculate the expiration using our shared
    -- effective expiration function.

    cross join lateral (

        select

            public.get_effective_residency_expiration(

                r.id

            ) as expiration

    ) effective



    -- --------------------------------------------------
    -- 4. CONFIRM ACCOUNT OWNERSHIP
    -- --------------------------------------------------

    -- Only return memberships belonging to
    -- the signed-in user.

    where r.user_id = (select auth.uid())



    -- --------------------------------------------------
    -- 5. CONFIRM RESIDENCY ELIGIBILITY
    -- --------------------------------------------------

    and r.verification_status = 'verified'

    and r.verified_at is not null

    and r.verified_at <= now()

    and r.moved_out_at is null



    -- --------------------------------------------------
    -- 6. CONFIRM HOUSEHOLD AND COMMUNITY STATUS
    -- --------------------------------------------------

    and h.ended_at is null

    and h.started_at <= now()

    and u.is_active = true

    and c.is_active = true



    -- --------------------------------------------------
    -- 7. CONFIRM ACTIVE VERIFICATION
    -- --------------------------------------------------

    -- Use the effective expiration so that delayed
    -- automatic activation does not interrupt access.

    and effective.expiration > now()


    -- Confirm access using our central security function.

    and public.has_community_access(c.id)



    -- --------------------------------------------------
    -- 8. SORT THE MEMBERSHIPS
    -- --------------------------------------------------

    -- Return the most recently verified membership first.

    order by

        r.verified_at desc,

        r.id;


$$;


ALTER FUNCTION "public"."get_my_communities"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_my_renewable_residencies"() RETURNS TABLE("residency_id" "uuid", "community_id" "uuid", "community_name" "text", "unit_number" "text", "lease_type" "text", "lease_start_date" "date", "lease_end_date" "date", "verified_at" timestamp with time zone, "last_confirmed_at" timestamp with time zone, "verification_expires_at" timestamp with time zone, "renewal_opens_at" timestamp with time zone, "is_expired" boolean, "can_renew" boolean)
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$


    -- --------------------------------------------------
    -- 1. RETRIEVE RESIDENCY INFORMATION
    -- --------------------------------------------------

    select

        r.id,

        c.id,

        c.name,

        u.unit_number,


        -- Return the applicable lease type.

        case

            when effective.expiration >
                r.verification_expires_at

            then upcoming.lease_type

            else r.lease_type

        end,


        -- Return the applicable lease start date.

        case

            when effective.expiration >
                r.verification_expires_at

            then upcoming.lease_start_date

            else r.lease_start_date

        end,


        -- Return the applicable lease end date.

        case

            when effective.expiration >
                r.verification_expires_at

            then upcoming.lease_end_date

            else r.lease_end_date

        end,


        -- Preserve the original verification date.

        r.verified_at,


        -- Return the most applicable confirmation date.

        case

            when effective.expiration >
                r.verification_expires_at

            then upcoming.confirmed_at

            else r.last_confirmed_at

        end,



        -- --------------------------------------------------
        -- 2. CALCULATE RENEWAL INFORMATION
        -- --------------------------------------------------

        -- Return the effective verification expiration.

        effective.expiration,


        -- Open the renewal window 60 days
        -- before verification expires.

        effective.expiration
            - interval '1440 hours',


        -- Determine whether verification has expired.

        effective.expiration <= now(),


        -- Allow renewal only when the renewal window
        -- is open and no upcoming lease exists.

        (

            now() >= (

                effective.expiration
                    - interval '1440 hours'

            )

            and upcoming.id is null

        )



    -- --------------------------------------------------
    -- 3. CONNECT THE RESIDENCY RECORDS
    -- --------------------------------------------------

    from public.residencies r


    -- Find the resident's household.

    join public.households h

        on h.id = r.household_id


    -- Find the household's apartment unit.

    join public.units u

        on u.id = h.unit_id


    -- Find the apartment community.

    join public.communities c

        on c.id = u.community_id


    -- Retrieve the upcoming lease, if one exists.

    left join public.residency_upcoming_leases upcoming

        on upcoming.residency_id = r.id



    -- --------------------------------------------------
    -- 4. CALCULATE EFFECTIVE EXPIRATION
    -- --------------------------------------------------

    cross join lateral (

        select

            public.get_effective_residency_expiration(

                r.id

            ) as expiration

    ) effective



    -- --------------------------------------------------
    -- 5. CONFIRM ACCOUNT OWNERSHIP
    -- --------------------------------------------------

    -- Residents may only retrieve their own
    -- residency information.

    where r.user_id = (select auth.uid())



    -- --------------------------------------------------
    -- 6. CONFIRM RESIDENCY ELIGIBILITY
    -- --------------------------------------------------

    -- Only previously verified residents may renew.

    and r.verification_status = 'verified'

    and r.verified_at is not null

    and r.verified_at <= now()

    and r.verification_expires_at is not null


    -- Exclude former residents.

    and r.moved_out_at is null



    -- --------------------------------------------------
    -- 7. CONFIRM HOUSEHOLD AND COMMUNITY STATUS
    -- --------------------------------------------------

    and h.ended_at is null

    and h.started_at <= now()

    and u.is_active = true

    and c.is_active = true



    -- --------------------------------------------------
    -- 8. INCLUDE ELIGIBLE EXPIRED RESIDENCIES
    -- --------------------------------------------------

    -- An expired residency must remain visible
    -- so the resident can renew it.

    -- Only exclude residencies that are no longer
    -- eligible for verification.

    and effective.expiration is not null



    -- --------------------------------------------------
    -- 9. SORT THE RESIDENCIES
    -- --------------------------------------------------

    -- Display the soonest expiration first.

    order by

        effective.expiration asc,

        r.id;


$$;


ALTER FUNCTION "public"."get_my_renewable_residencies"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_my_upcoming_leases"() RETURNS TABLE("residency_id" "uuid", "community_id" "uuid", "community_name" "text", "lease_type" "text", "lease_start_date" "date", "lease_end_date" "date", "confirmed_at" timestamp with time zone)
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

    -- Retrieve the scheduled lease information.

    select

        r.id,

        c.id,

        c.name,

        upcoming.lease_type,

        upcoming.lease_start_date,

        upcoming.lease_end_date,

        upcoming.confirmed_at


    from public.residency_upcoming_leases upcoming


    -- Connect the upcoming lease to the residency.

    join public.residencies r

        on r.id = upcoming.residency_id


    -- Find the household and apartment unit.

    join public.households h

        on h.id = r.household_id


    join public.units u

        on u.id = h.unit_id


    -- Find the apartment community.

    join public.communities c

        on c.id = u.community_id


    -- Only return the signed-in user's leases.

    where r.user_id = (select auth.uid())


    -- Exclude ineligible residencies.

    and public.get_effective_residency_expiration(
        r.id
    ) is not null


    -- Display the earliest upcoming lease first.

    order by

        upcoming.lease_start_date,

        r.id;

$$;


ALTER FUNCTION "public"."get_my_upcoming_leases"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."has_community_access"("p_community_id" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$


    -- --------------------------------------------------
    -- 1. CHECK WHETHER AN ELIGIBLE RESIDENCY EXISTS
    -- --------------------------------------------------

    select exists (

        select 1

        from public.residencies r


        -- Connect the resident to their household.

        join public.households h

            on r.household_id = h.id


        -- Connect the household to its apartment unit.

        join public.units u

            on h.unit_id = u.id


        -- Connect the apartment unit to its community.

        join public.communities c

            on u.community_id = c.id



        -- --------------------------------------------------
        -- 2. CONFIRM ACCOUNT AND COMMUNITY
        -- --------------------------------------------------

        -- Only check the signed-in user's residencies.

        where r.user_id = (select auth.uid())


        -- Only check the requested community.

        and c.id = p_community_id



        -- --------------------------------------------------
        -- 3. CONFIRM RESIDENCY ELIGIBILITY
        -- --------------------------------------------------

        -- Require a verified residency.

        and r.verification_status = 'verified'


        -- Require a valid verification date.

        and r.verified_at is not null

        and r.verified_at <= now()


        -- Former residents cannot access the community.

        and r.moved_out_at is null



        -- --------------------------------------------------
        -- 4. CONFIRM HOUSEHOLD AND COMMUNITY STATUS
        -- --------------------------------------------------

        -- Require an active household.

        and h.ended_at is null

        and h.started_at <= now()


        -- Require an active apartment unit.

        and u.is_active = true


        -- Require an active community.

        and c.is_active = true



        -- --------------------------------------------------
        -- 5. CHECK EFFECTIVE VERIFICATION EXPIRATION
        -- --------------------------------------------------

        -- Consider both the current lease and any
        -- valid upcoming lease that has already started.

        and public.get_effective_residency_expiration(

            r.id

        ) > now()


    );


$$;


ALTER FUNCTION "public"."has_community_access"("p_community_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."has_residential_access"("p_household_id" "uuid", "p_unit_id" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

    select exists (

        select 1

        from public.residencies r

        join public.households h
            on h.id = r.household_id

        where r.user_id = (select auth.uid())


        -- Match either the requested household
        -- or the requested apartment unit.

        and (

            (
                p_household_id is not null

                and p_unit_id is null

                and h.id = p_household_id
            )

            or

            (
                p_unit_id is not null

                and p_household_id is null

                and h.unit_id = p_unit_id
            )

        )


        -- Apply our existing residency security rules,
        -- including upcoming lease verification.

        and public.get_effective_residency_expiration(
            r.id
        ) > now()

    );

$$;


ALTER FUNCTION "public"."has_residential_access"("p_household_id" "uuid", "p_unit_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."process_upcoming_leases"() RETURNS TABLE("checked_count" integer, "activated_count" integer, "skipped_count" integer, "failed_count" integer)
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$

declare

    -- Store each upcoming residency being processed.

    v_lease record;


    -- Track the processing results.

    v_checked integer := 0;

    v_activated integer := 0;

    v_skipped integer := 0;

    v_failed integer := 0;


begin


    -- --------------------------------------------------
    -- 1. FIND UPCOMING LEASES READY FOR ACTIVATION
    -- --------------------------------------------------

    -- Only select leases that have reached
    -- their scheduled start date.

    for v_lease in (

        select residency_id

        from public.residency_upcoming_leases

        where lease_start_date <=

            (now() at time zone 'UTC')::date

        order by lease_start_date, residency_id

    )

    loop


        -- Count each lease being checked.

        v_checked := v_checked + 1;


        -- --------------------------------------------------
        -- 2. ATTEMPT LEASE ACTIVATION
        -- --------------------------------------------------

        begin


            -- Reuse our existing activation function.

            if public.activate_upcoming_lease(

                v_lease.residency_id

            ) then


                -- The lease was successfully activated.

                v_activated := v_activated + 1;


            else


                -- The lease was not eligible for activation.

                v_skipped := v_skipped + 1;


            end if;


        exception

            when others then


                -- Record the failure without stopping
                -- the remaining lease activations.

                v_failed := v_failed + 1;


                -- Write the error to the database logs.

                raise warning

                    'Lease activation failed for residency %: %',

                    v_lease.residency_id,

                    sqlerrm;


        end;


    end loop;



    -- --------------------------------------------------
    -- 3. RETURN THE PROCESSING SUMMARY
    -- --------------------------------------------------

    return query

    select

        v_checked,

        v_activated,

        v_skipped,

        v_failed;


end;

$$;


ALTER FUNCTION "public"."process_upcoming_leases"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."renew_my_residency"("p_residency_id" "uuid", "p_lease_type" "text", "p_lease_start_date" "date", "p_lease_end_date" "date", "p_confirm_occupancy" boolean) RETURNS timestamp with time zone
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

declare

    -- Store the signed-in user's identity.

    v_user_id uuid;

    -- Store the existing residency.

    v_residency public.residencies%rowtype;

    -- Store the current confirmation time.

    v_confirmed_at timestamptz;

    -- Store the newly calculated expiration.

    v_new_expiration timestamptz;


begin


    -- --------------------------------------------------
    -- 1. CONFIRM ACCOUNT OWNERSHIP
    -- --------------------------------------------------

    v_user_id := auth.uid();


    if v_user_id is null then

        raise exception
            'You must be signed in to renew your residency.';

    end if;


    -- Require confirmation of continued occupancy.

    if p_confirm_occupancy is distinct from true then

        raise exception
            'You must confirm that you still live here.';

    end if;



    -- --------------------------------------------------
    -- 2. RETRIEVE AND LOCK THE RESIDENCY
    -- --------------------------------------------------

    -- Lock the residency to prevent simultaneous changes.

    select *

    into v_residency

    from public.residencies

    where id = p_residency_id

    and user_id = v_user_id

    for update;


    if not found then

        raise exception
            'Residency not found.';

    end if;



    -- --------------------------------------------------
    -- 3. VALIDATE RESIDENCY STATUS
    -- --------------------------------------------------

    -- Only previously verified residents may renew.

    if v_residency.verification_status
        is distinct from 'verified'

        or v_residency.verified_at is null

        or v_residency.verified_at > now()

        or v_residency.verification_expires_at is null

    then

        raise exception
            'This residency is not eligible for renewal.';

    end if;


    -- Former residents cannot restore their own access.

    if v_residency.moved_out_at is not null then

        raise exception
            'This residency has ended.';

    end if;



    -- --------------------------------------------------
    -- 4. VALIDATE THE HOUSEHOLD AND COMMUNITY
    -- --------------------------------------------------

    -- Require an active household, unit and community.

    perform 1

    from public.households h

    join public.units u
        on u.id = h.unit_id

    join public.communities c
        on c.id = u.community_id

    where h.id = v_residency.household_id

    and h.ended_at is null

    and h.started_at <= now()

    and u.is_active = true

    and c.is_active = true

    for share of h, u, c;


    if not found then

        raise exception
            'This household is no longer eligible for renewal.';

    end if;



    -- --------------------------------------------------
    -- 5. PREVENT CONFLICTING RENEWALS
    -- --------------------------------------------------

    -- Do not allow an immediate renewal when
    -- an upcoming lease is already scheduled.

    if exists (

        select 1

        from public.residency_upcoming_leases

        where residency_id = v_residency.id

    ) then

        raise exception
            'You already have an upcoming lease scheduled.';

    end if;



    -- --------------------------------------------------
    -- 6. CHECK THE RENEWAL WINDOW
    -- --------------------------------------------------

    -- Residents may renew within 60 days of expiration
    -- or after their verification has expired.

    v_confirmed_at := now();


    if v_confirmed_at < (

        v_residency.verification_expires_at
            - interval '1440 hours'

    ) then

        raise exception
            'Your renewal window has not opened yet.';

    end if;



    -- --------------------------------------------------
    -- 7. VALIDATE THE NEW LEASE INFORMATION
    -- --------------------------------------------------

    -- Validate the submitted lease dates
    -- and calculate the new expiration.

    v_new_expiration :=

        public.calculate_residency_expiration(

            p_lease_type,

            p_lease_start_date,

            p_lease_end_date,

            v_confirmed_at

        );


    -- Require the renewal to extend verification.

    if v_new_expiration <=
        v_residency.verification_expires_at

    then

        raise exception
            'The submitted lease information does not extend your verification.';

    end if;



    -- --------------------------------------------------
    -- 8. SAVE THE RENEWAL HISTORY
    -- --------------------------------------------------

    -- Preserve the previous and new lease information.

    insert into public.residency_renewals (

        residency_id,

        previous_lease_type,

        previous_lease_start_date,

        previous_lease_end_date,

        previous_confirmed_at,

        previous_verification_expires_at,

        new_lease_type,

        new_lease_start_date,

        new_lease_end_date,

        new_verification_expires_at,

        confirmed_at,

        renewal_method

    )

    values (

        v_residency.id,

        v_residency.lease_type,

        v_residency.lease_start_date,

        v_residency.lease_end_date,

        v_residency.last_confirmed_at,

        v_residency.verification_expires_at,

        p_lease_type,

        p_lease_start_date,

        p_lease_end_date,

        v_new_expiration,

        v_confirmed_at,

        'self_confirmation'

    );



    -- --------------------------------------------------
    -- 9. UPDATE THE EXISTING RESIDENCY
    -- --------------------------------------------------

    -- Update lease and confirmation information.
    -- Preserve the original residency and household.

    update public.residencies

    set

        lease_type = p_lease_type,

        lease_start_date = p_lease_start_date,

        lease_end_date = p_lease_end_date,

        last_confirmed_at = v_confirmed_at,

        verification_expires_at = v_new_expiration

    where id = v_residency.id

    and user_id = v_user_id;



    -- --------------------------------------------------
    -- 10. RETURN THE NEW EXPIRATION
    -- --------------------------------------------------

    return v_new_expiration;


end;

$$;


ALTER FUNCTION "public"."renew_my_residency"("p_residency_id" "uuid", "p_lease_type" "text", "p_lease_start_date" "date", "p_lease_end_date" "date", "p_confirm_occupancy" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."rls_auto_enable"() RETURNS "event_trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'pg_temp'
    AS $$
DECLARE
  cmd record;
BEGIN
  FOR cmd IN
    SELECT *
    FROM pg_event_trigger_ddl_commands()
    WHERE command_tag IN ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO')
      AND object_type IN ('table','partitioned table')
  LOOP
     IF cmd.schema_name IS NOT NULL AND cmd.schema_name IN ('public') AND cmd.schema_name NOT IN ('pg_catalog','information_schema') AND cmd.schema_name NOT LIKE 'pg_toast%' AND cmd.schema_name NOT LIKE 'pg_temp%' THEN
      BEGIN
        EXECUTE format('alter table if exists %s enable row level security', cmd.object_identity);
        RAISE LOG 'rls_auto_enable: enabled RLS on %', cmd.object_identity;
      EXCEPTION
        WHEN OTHERS THEN
          RAISE LOG 'rls_auto_enable: failed to enable RLS on %', cmd.object_identity;
          RAISE;
      END;
     ELSE
        RAISE LOG 'rls_auto_enable: skip % (either system schema or not in enforced list: %.)', cmd.object_identity, cmd.schema_name;
     END IF;
  END LOOP;
END;
$$;


ALTER FUNCTION "public"."rls_auto_enable"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."schedule_my_upcoming_lease"("p_residency_id" "uuid", "p_lease_type" "text", "p_lease_start_date" "date", "p_lease_end_date" "date", "p_confirm_occupancy" boolean) RETURNS timestamp with time zone
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

declare

    -- Store the signed-in user's identity.

    v_user_id uuid;


    -- Store the existing residency.

    v_residency public.residencies%rowtype;


    -- Store the confirmation time.

    v_confirmed_at timestamptz;


    -- Store the future verification expiration.

    v_new_expiration timestamptz;


begin


    -- --------------------------------------------------
    -- 1. CONFIRM USER IDENTITY
    -- --------------------------------------------------

    v_user_id := auth.uid();


    if v_user_id is null then

        raise exception
            'You must be signed in to schedule a lease.';

    end if;


    -- Require confirmation of continued occupancy.

    if p_confirm_occupancy is distinct from true then

        raise exception
            'You must confirm that you still live here.';

    end if;



    -- --------------------------------------------------
    -- 2. RETRIEVE AND LOCK THE RESIDENCY
    -- --------------------------------------------------

    -- Only retrieve a residency belonging to this user.

    select *

    into v_residency

    from public.residencies

    where id = p_residency_id

    and user_id = v_user_id

    for update;


    if not found then

        raise exception
            'Residency not found.';

    end if;



    -- --------------------------------------------------
    -- 3. CONFIRM RESIDENCY ELIGIBILITY
    -- --------------------------------------------------

    if v_residency.verification_status
        is distinct from 'verified'

        or v_residency.verified_at is null

        or v_residency.verified_at > now()

        or v_residency.verification_expires_at is null

        or v_residency.moved_out_at is not null

    then

        raise exception
            'This residency is not eligible for early renewal.';

    end if;



    -- --------------------------------------------------
    -- 4. CONFIRM THE HOUSEHOLD IS ACTIVE
    -- --------------------------------------------------

    -- Require an active household, unit and community.

    perform 1

    from public.households h

    join public.units u
        on u.id = h.unit_id

    join public.communities c
        on c.id = u.community_id

    where h.id = v_residency.household_id

    and h.ended_at is null

    and h.started_at <= now()

    and u.is_active = true

    and c.is_active = true

    for share of h, u, c;


    if not found then

        raise exception
            'This household is no longer eligible for renewal.';

    end if;



    -- --------------------------------------------------
    -- 5. CHECK FOR AN EXISTING UPCOMING LEASE
    -- --------------------------------------------------

    -- Prevent residents from accidentally scheduling
    -- multiple upcoming leases.

    if exists (

        select 1

        from public.residency_upcoming_leases

        where residency_id = v_residency.id

    ) then

        raise exception
            'An upcoming lease has already been scheduled.';

    end if;



    -- --------------------------------------------------
    -- 6. VALIDATE THE UPCOMING LEASE
    -- --------------------------------------------------

    v_confirmed_at := now();


    -- Reuse the validation function we already tested.

    v_new_expiration :=

        public.validate_upcoming_lease(

            v_residency.lease_type,

            v_residency.lease_start_date,

            v_residency.lease_end_date,

            v_residency.verification_expires_at,

            p_lease_type,

            p_lease_start_date,

            p_lease_end_date,

            v_confirmed_at

        );



    -- --------------------------------------------------
    -- 7. SAVE THE UPCOMING LEASE
    -- --------------------------------------------------

    -- Store the future lease without changing
    -- the resident's current lease information.

    insert into public.residency_upcoming_leases (

        residency_id,

        lease_type,

        lease_start_date,

        lease_end_date,

        confirmed_at

    )

    values (

        v_residency.id,

        p_lease_type,

        p_lease_start_date,

        p_lease_end_date,

        v_confirmed_at

    );



    -- --------------------------------------------------
    -- 8. RETURN THE FUTURE EXPIRATION
    -- --------------------------------------------------

    -- Return the calculated future verification deadline.

    return v_new_expiration;


end;

$$;


ALTER FUNCTION "public"."schedule_my_upcoming_lease"("p_residency_id" "uuid", "p_lease_type" "text", "p_lease_start_date" "date", "p_lease_end_date" "date", "p_confirm_occupancy" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."set_updated_at"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin

    -- Set the updated_at column to the current time.
    new.updated_at = now();

    -- Return the updated record so it can be saved.
    return new;

end;
$$;


ALTER FUNCTION "public"."set_updated_at"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."validate_upcoming_lease"("p_current_lease_type" "text", "p_current_lease_start_date" "date", "p_current_lease_end_date" "date", "p_current_verification_expires_at" timestamp with time zone, "p_new_lease_type" "text", "p_new_lease_start_date" "date", "p_new_lease_end_date" "date", "p_confirmed_at" timestamp with time zone) RETURNS timestamp with time zone
    LANGUAGE "plpgsql" STABLE
    SET "search_path" TO ''
    AS $$

declare

    -- Store today's date using UTC.

    v_today date;


    -- Store when the upcoming lease begins.

    v_new_lease_begins_at timestamptz;


    -- Store the new verification expiration.

    v_new_expiration timestamptz;


begin


    -- --------------------------------------------------
    -- CHECK CURRENT RESIDENCY INFORMATION
    -- --------------------------------------------------

    if p_confirmed_at is null

        or p_current_verification_expires_at is null

    then

        raise exception
            'Current verification information is required.';

    end if;


    v_today :=

        (p_confirmed_at at time zone 'UTC')::date;


    -- Require a valid current lease.

    if p_current_lease_type is null

        or p_current_lease_type not in (

            'fixed_term',

            'month_to_month'

        )

        or p_current_lease_start_date is null

        or p_current_lease_start_date > v_today

    then

        raise exception
            'Current lease information is invalid.';

    end if;


    -- Require active verification for early renewal.

    if p_current_verification_expires_at
        <= p_confirmed_at

    then

        raise exception
            'Expired residencies cannot schedule an early renewal.';

    end if;


    -- Require the renewal window to be open.

    if p_confirmed_at < (

        p_current_verification_expires_at
            - interval '1440 hours'

    ) then

        raise exception
            'Your renewal window has not opened yet.';

    end if;



    -- --------------------------------------------------
    -- CHECK THE UPCOMING LEASE
    -- --------------------------------------------------

    if p_new_lease_type is null

        or p_new_lease_type not in (

            'fixed_term',

            'month_to_month'

        )

    then

        raise exception
            'Invalid upcoming lease type.';

    end if;


    -- Require a future lease start date.

    if p_new_lease_start_date is null

        or p_new_lease_start_date <= v_today

    then

        raise exception
            'An upcoming lease must begin in the future.';

    end if;


    -- Validate fixed-term lease dates.

    if p_new_lease_type = 'fixed_term' then

        if p_new_lease_end_date is null

            or p_new_lease_end_date
                < p_new_lease_start_date

        then

            raise exception
                'Invalid upcoming lease end date.';

        end if;

    end if;


    -- Month-to-month leases cannot have an end date.

    if p_new_lease_type = 'month_to_month'

        and p_new_lease_end_date is not null

    then

        raise exception
            'Month-to-month leases cannot have a fixed end date.';

    end if;



    -- --------------------------------------------------
    -- PREVENT GAPS IN LEASE COVERAGE
    -- --------------------------------------------------

    if p_current_lease_type = 'fixed_term' then


        -- Validate the current lease end date.

        if p_current_lease_end_date is null

            or p_current_lease_end_date
                < p_current_lease_start_date

            or p_current_lease_end_date < v_today

        then

            raise exception
                'Current lease end date is invalid or expired.';

        end if;


        -- Allow consecutive or overlapping leases.

        if p_new_lease_start_date
            > p_current_lease_end_date + 1

        then

            raise exception
                'There cannot be a gap between leases.';

        end if;

    else

        -- Validate the current month-to-month lease.

        if p_current_lease_end_date is not null then

            raise exception
                'Current month-to-month lease is invalid.';

        end if;

    end if;



    -- --------------------------------------------------
    -- PREVENT GAPS IN VERIFICATION
    -- --------------------------------------------------

    -- Convert the new lease start date to midnight UTC.

    v_new_lease_begins_at :=

        p_new_lease_start_date::timestamp

        at time zone 'UTC';


    -- The upcoming lease must begin before or exactly
    -- when the existing verification expires.

    if v_new_lease_begins_at
        > p_current_verification_expires_at

    then

        raise exception
            'The upcoming lease begins after your verification expires.';

    end if;



    -- --------------------------------------------------
    -- CALCULATE THE NEW VERIFICATION EXPIRATION
    -- --------------------------------------------------

    -- Annual verification is based on the date
    -- the resident actually confirms occupancy.

    v_new_expiration :=

        (

            (p_confirmed_at at time zone 'UTC')

            + interval '1 year'

        )

        at time zone 'UTC';


    -- Fixed-term verification cannot extend
    -- beyond the final day of the upcoming lease.

    if p_new_lease_type = 'fixed_term' then

        v_new_expiration := least(

            v_new_expiration,

            (p_new_lease_end_date + 1)::timestamp

                at time zone 'UTC'

        );

    end if;


    -- Require the renewal to extend verification.

    if v_new_expiration
        <= p_current_verification_expires_at

    then

        raise exception
            'The upcoming lease does not extend your verification.';

    end if;


    return v_new_expiration;


end;

$$;


ALTER FUNCTION "public"."validate_upcoming_lease"("p_current_lease_type" "text", "p_current_lease_start_date" "date", "p_current_lease_end_date" "date", "p_current_verification_expires_at" timestamp with time zone, "p_new_lease_type" "text", "p_new_lease_start_date" "date", "p_new_lease_end_date" "date", "p_confirmed_at" timestamp with time zone) OWNER TO "postgres";

SET default_tablespace = '';

SET default_table_access_method = "heap";


CREATE TABLE IF NOT EXISTS "public"."communities" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "name" "text" NOT NULL,
    "street_address" "text" NOT NULL,
    "city" "text" NOT NULL,
    "state" "text" NOT NULL,
    "postal_code" "text" NOT NULL,
    "country" "text" DEFAULT 'US'::"text" NOT NULL,
    "description" "text",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "is_active" boolean DEFAULT true NOT NULL
);


ALTER TABLE "public"."communities" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."households" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "unit_id" "uuid" NOT NULL,
    "started_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "ended_at" timestamp with time zone,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "households_check" CHECK ((("ended_at" IS NULL) OR ("ended_at" >= "started_at")))
);


ALTER TABLE "public"."households" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."profiles" (
    "id" "uuid" NOT NULL,
    "first_name" "text" NOT NULL,
    "last_name" "text" NOT NULL,
    "display_name" "text",
    "avatar_url" "text",
    "bio" "text",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."profiles" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."residencies" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "user_id" "uuid" NOT NULL,
    "household_id" "uuid" NOT NULL,
    "verification_status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "verified_at" timestamp with time zone,
    "verification_expires_at" timestamp with time zone,
    "moved_in_at" timestamp with time zone,
    "moved_out_at" timestamp with time zone,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "lease_start_date" "date" NOT NULL,
    "lease_end_date" "date",
    "lease_type" "text" NOT NULL,
    "last_confirmed_at" timestamp with time zone,
    CONSTRAINT "residencies_check" CHECK ((("moved_out_at" IS NULL) OR ("moved_in_at" IS NULL) OR ("moved_out_at" >= "moved_in_at"))),
    CONSTRAINT "residencies_verification_status_check" CHECK (("verification_status" = ANY (ARRAY['pending'::"text", 'verified'::"text", 'rejected'::"text", 'revoked'::"text"]))),
    CONSTRAINT "valid_residency_lease_dates" CHECK (((("lease_type" IS NULL) AND ("lease_start_date" IS NULL) AND ("lease_end_date" IS NULL)) OR (("lease_type" IS NOT NULL) AND ("lease_type" = 'fixed_term'::"text") AND ("lease_start_date" IS NOT NULL) AND ("lease_end_date" IS NOT NULL) AND ("lease_end_date" >= "lease_start_date")) OR (("lease_type" IS NOT NULL) AND ("lease_type" = 'month_to_month'::"text") AND ("lease_start_date" IS NOT NULL) AND ("lease_end_date" IS NULL)))),
    CONSTRAINT "valid_residency_lease_type" CHECK (("lease_type" = ANY (ARRAY['fixed_term'::"text", 'month_to_month'::"text"])))
);


ALTER TABLE "public"."residencies" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."residency_renewals" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "residency_id" "uuid" NOT NULL,
    "previous_lease_type" "text" NOT NULL,
    "previous_lease_start_date" "date" NOT NULL,
    "previous_lease_end_date" "date",
    "previous_confirmed_at" timestamp with time zone,
    "previous_verification_expires_at" timestamp with time zone NOT NULL,
    "new_lease_type" "text" NOT NULL,
    "new_lease_start_date" "date" NOT NULL,
    "new_lease_end_date" "date",
    "new_verification_expires_at" timestamp with time zone NOT NULL,
    "confirmed_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "renewal_method" "text" DEFAULT 'self_confirmation'::"text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "valid_new_renewal_lease" CHECK (((("new_lease_type" = 'fixed_term'::"text") AND ("new_lease_end_date" IS NOT NULL) AND ("new_lease_end_date" >= "new_lease_start_date")) OR (("new_lease_type" = 'month_to_month'::"text") AND ("new_lease_end_date" IS NULL)))),
    CONSTRAINT "valid_previous_renewal_lease" CHECK (((("previous_lease_type" = 'fixed_term'::"text") AND ("previous_lease_end_date" IS NOT NULL) AND ("previous_lease_end_date" >= "previous_lease_start_date")) OR (("previous_lease_type" = 'month_to_month'::"text") AND ("previous_lease_end_date" IS NULL)))),
    CONSTRAINT "valid_renewal_expiration" CHECK (("new_verification_expires_at" > "confirmed_at")),
    CONSTRAINT "valid_renewal_method" CHECK (("renewal_method" = 'self_confirmation'::"text"))
);


ALTER TABLE "public"."residency_renewals" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."residency_requests" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "user_id" "uuid" NOT NULL,
    "community_id" "uuid" NOT NULL,
    "unit_number" "text" NOT NULL,
    "status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "reviewed_at" timestamp with time zone,
    "review_notes" "text",
    "lease_start_date" "date" NOT NULL,
    "lease_end_date" "date",
    "lease_type" "text" NOT NULL,
    CONSTRAINT "residency_requests_status_check" CHECK (("status" = ANY (ARRAY['pending'::"text", 'approved'::"text", 'rejected'::"text", 'cancelled'::"text"]))),
    CONSTRAINT "residency_requests_unit_number_check" CHECK ((("char_length"(TRIM(BOTH FROM "unit_number")) >= 1) AND ("char_length"(TRIM(BOTH FROM "unit_number")) <= 50))),
    CONSTRAINT "valid_request_lease_dates" CHECK (((("lease_type" IS NULL) AND ("lease_start_date" IS NULL) AND ("lease_end_date" IS NULL)) OR (("lease_type" IS NOT NULL) AND ("lease_type" = 'fixed_term'::"text") AND ("lease_start_date" IS NOT NULL) AND ("lease_end_date" IS NOT NULL) AND ("lease_end_date" >= "lease_start_date")) OR (("lease_type" IS NOT NULL) AND ("lease_type" = 'month_to_month'::"text") AND ("lease_start_date" IS NOT NULL) AND ("lease_end_date" IS NULL)))),
    CONSTRAINT "valid_request_lease_type" CHECK (("lease_type" = ANY (ARRAY['fixed_term'::"text", 'month_to_month'::"text"])))
);


ALTER TABLE "public"."residency_requests" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."residency_upcoming_leases" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "residency_id" "uuid" NOT NULL,
    "lease_type" "text" NOT NULL,
    "lease_start_date" "date" NOT NULL,
    "lease_end_date" "date",
    "confirmed_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "valid_upcoming_lease_dates" CHECK (((("lease_type" = 'fixed_term'::"text") AND ("lease_end_date" IS NOT NULL) AND ("lease_end_date" >= "lease_start_date")) OR (("lease_type" = 'month_to_month'::"text") AND ("lease_end_date" IS NULL)))),
    CONSTRAINT "valid_upcoming_lease_type" CHECK (("lease_type" = ANY (ARRAY['fixed_term'::"text", 'month_to_month'::"text"])))
);


ALTER TABLE "public"."residency_upcoming_leases" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."units" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "community_id" "uuid" NOT NULL,
    "unit_number" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "is_active" boolean DEFAULT true NOT NULL
);


ALTER TABLE "public"."units" OWNER TO "postgres";


ALTER TABLE ONLY "public"."communities"
    ADD CONSTRAINT "communities_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."households"
    ADD CONSTRAINT "households_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."residency_upcoming_leases"
    ADD CONSTRAINT "one_upcoming_lease_per_residency" UNIQUE ("residency_id");



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."residencies"
    ADD CONSTRAINT "residencies_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."residency_renewals"
    ADD CONSTRAINT "residency_renewals_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."residency_requests"
    ADD CONSTRAINT "residency_requests_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."residency_upcoming_leases"
    ADD CONSTRAINT "residency_upcoming_leases_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."units"
    ADD CONSTRAINT "units_community_id_unit_number_key" UNIQUE ("community_id", "unit_number");



ALTER TABLE ONLY "public"."units"
    ADD CONSTRAINT "units_pkey" PRIMARY KEY ("id");



CREATE UNIQUE INDEX "one_active_household_per_unit" ON "public"."households" USING "btree" ("unit_id") WHERE ("ended_at" IS NULL);



CREATE UNIQUE INDEX "one_open_residency_per_household" ON "public"."residencies" USING "btree" ("user_id", "household_id") WHERE (("moved_out_at" IS NULL) AND ("verification_status" = ANY (ARRAY['pending'::"text", 'verified'::"text"])));



CREATE UNIQUE INDEX "one_pending_request_per_user" ON "public"."residency_requests" USING "btree" ("user_id") WHERE ("status" = 'pending'::"text");



CREATE INDEX "residency_renewals_history_idx" ON "public"."residency_renewals" USING "btree" ("residency_id", "confirmed_at" DESC);



CREATE UNIQUE INDEX "unique_normalized_unit_per_community" ON "public"."units" USING "btree" ("community_id", "lower"(TRIM(BOTH FROM "unit_number")));



CREATE INDEX "upcoming_lease_start_date_idx" ON "public"."residency_upcoming_leases" USING "btree" ("lease_start_date");



CREATE OR REPLACE TRIGGER "profiles_set_updated_at" BEFORE UPDATE ON "public"."profiles" FOR EACH ROW EXECUTE FUNCTION "public"."set_updated_at"();



ALTER TABLE ONLY "public"."households"
    ADD CONSTRAINT "households_unit_id_fkey" FOREIGN KEY ("unit_id") REFERENCES "public"."units"("id");



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_id_fkey" FOREIGN KEY ("id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."residencies"
    ADD CONSTRAINT "residencies_household_id_fkey" FOREIGN KEY ("household_id") REFERENCES "public"."households"("id");



ALTER TABLE ONLY "public"."residencies"
    ADD CONSTRAINT "residencies_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."residency_renewals"
    ADD CONSTRAINT "residency_renewals_residency_id_fkey" FOREIGN KEY ("residency_id") REFERENCES "public"."residencies"("id");



ALTER TABLE ONLY "public"."residency_requests"
    ADD CONSTRAINT "residency_requests_community_id_fkey" FOREIGN KEY ("community_id") REFERENCES "public"."communities"("id");



ALTER TABLE ONLY "public"."residency_requests"
    ADD CONSTRAINT "residency_requests_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."residency_upcoming_leases"
    ADD CONSTRAINT "residency_upcoming_leases_residency_id_fkey" FOREIGN KEY ("residency_id") REFERENCES "public"."residencies"("id");



ALTER TABLE ONLY "public"."units"
    ADD CONSTRAINT "units_community_id_fkey" FOREIGN KEY ("community_id") REFERENCES "public"."communities"("id");



CREATE POLICY "Users can create their own profile" ON "public"."profiles" FOR INSERT TO "authenticated" WITH CHECK (("auth"."uid"() = "id"));



CREATE POLICY "Users can discover active communities" ON "public"."communities" FOR SELECT TO "authenticated" USING (("is_active" = true));



CREATE POLICY "Users can submit their own requests" ON "public"."residency_requests" FOR INSERT TO "authenticated" WITH CHECK ((("user_id" = ( SELECT "auth"."uid"() AS "uid")) AND ("status" = 'pending'::"text") AND (EXISTS ( SELECT 1
   FROM "public"."communities" "c"
  WHERE (("c"."id" = "residency_requests"."community_id") AND ("c"."is_active" = true)))) AND ("lease_start_date" <= (("now"() AT TIME ZONE 'UTC'::"text"))::"date") AND ((("lease_type" = 'month_to_month'::"text") AND ("lease_end_date" IS NULL)) OR (("lease_type" = 'fixed_term'::"text") AND ("lease_end_date" IS NOT NULL) AND ("lease_end_date" >= "lease_start_date") AND ("lease_end_date" >= (("now"() AT TIME ZONE 'UTC'::"text"))::"date")))));



CREATE POLICY "Users can update their own profile" ON "public"."profiles" FOR UPDATE TO "authenticated" USING (("auth"."uid"() = "id")) WITH CHECK (("auth"."uid"() = "id"));



CREATE POLICY "Users can view their own household" ON "public"."households" FOR SELECT TO "authenticated" USING ("public"."has_residential_access"("id", NULL::"uuid"));



CREATE POLICY "Users can view their own profile" ON "public"."profiles" FOR SELECT TO "authenticated" USING (("auth"."uid"() = "id"));



CREATE POLICY "Users can view their own requests" ON "public"."residency_requests" FOR SELECT TO "authenticated" USING (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can view their own residencies" ON "public"."residencies" FOR SELECT TO "authenticated" USING (("auth"."uid"() = "user_id"));



CREATE POLICY "Users can view their own unit" ON "public"."units" FOR SELECT TO "authenticated" USING ("public"."has_residential_access"(NULL::"uuid", "id"));



ALTER TABLE "public"."communities" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."households" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."profiles" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."residencies" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."residency_renewals" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."residency_requests" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."residency_upcoming_leases" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."units" ENABLE ROW LEVEL SECURITY;


GRANT USAGE ON SCHEMA "public" TO "postgres";
GRANT USAGE ON SCHEMA "public" TO "anon";
GRANT USAGE ON SCHEMA "public" TO "authenticated";
GRANT USAGE ON SCHEMA "public" TO "service_role";



REVOKE ALL ON FUNCTION "public"."activate_upcoming_lease"("p_residency_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."approve_residency_request"("p_request_id" "uuid", "p_confirmed_household_id" "uuid", "p_review_notes" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."approve_residency_request"("p_request_id" "uuid", "p_verification_expires_at" timestamp with time zone, "p_confirmed_household_id" "uuid", "p_review_notes" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."calculate_residency_expiration"("p_lease_type" "text", "p_lease_start_date" "date", "p_lease_end_date" "date", "p_confirmed_at" timestamp with time zone) FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."get_effective_residency_expiration"("p_residency_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."get_my_communities"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_my_communities"() TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_my_renewable_residencies"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_my_renewable_residencies"() TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_my_upcoming_leases"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_my_upcoming_leases"() TO "authenticated";



REVOKE ALL ON FUNCTION "public"."has_community_access"("p_community_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."has_community_access"("p_community_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."has_residential_access"("p_household_id" "uuid", "p_unit_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."has_residential_access"("p_household_id" "uuid", "p_unit_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."process_upcoming_leases"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."renew_my_residency"("p_residency_id" "uuid", "p_lease_type" "text", "p_lease_start_date" "date", "p_lease_end_date" "date", "p_confirm_occupancy" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."renew_my_residency"("p_residency_id" "uuid", "p_lease_type" "text", "p_lease_start_date" "date", "p_lease_end_date" "date", "p_confirm_occupancy" boolean) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."schedule_my_upcoming_lease"("p_residency_id" "uuid", "p_lease_type" "text", "p_lease_start_date" "date", "p_lease_end_date" "date", "p_confirm_occupancy" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."schedule_my_upcoming_lease"("p_residency_id" "uuid", "p_lease_type" "text", "p_lease_start_date" "date", "p_lease_end_date" "date", "p_confirm_occupancy" boolean) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."validate_upcoming_lease"("p_current_lease_type" "text", "p_current_lease_start_date" "date", "p_current_lease_end_date" "date", "p_current_verification_expires_at" timestamp with time zone, "p_new_lease_type" "text", "p_new_lease_start_date" "date", "p_new_lease_end_date" "date", "p_confirmed_at" timestamp with time zone) FROM PUBLIC;



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."communities" TO "anon";
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."communities" TO "authenticated";
GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."communities" TO "service_role";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."households" TO "anon";
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."households" TO "authenticated";
GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."households" TO "service_role";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."profiles" TO "anon";
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."profiles" TO "authenticated";
GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."profiles" TO "service_role";



GRANT INSERT("id") ON TABLE "public"."profiles" TO "authenticated";



GRANT INSERT("first_name"),UPDATE("first_name") ON TABLE "public"."profiles" TO "authenticated";



GRANT INSERT("last_name"),UPDATE("last_name") ON TABLE "public"."profiles" TO "authenticated";



GRANT INSERT("display_name"),UPDATE("display_name") ON TABLE "public"."profiles" TO "authenticated";



GRANT INSERT("avatar_url"),UPDATE("avatar_url") ON TABLE "public"."profiles" TO "authenticated";



GRANT INSERT("bio"),UPDATE("bio") ON TABLE "public"."profiles" TO "authenticated";



GRANT REFERENCES,TRIGGER,MAINTAIN ON TABLE "public"."residencies" TO "anon";
GRANT SELECT,REFERENCES,TRIGGER,MAINTAIN ON TABLE "public"."residencies" TO "authenticated";
GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."residencies" TO "service_role";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."residency_requests" TO "service_role";



GRANT SELECT("id") ON TABLE "public"."residency_requests" TO "authenticated";



GRANT SELECT("user_id"),INSERT("user_id") ON TABLE "public"."residency_requests" TO "authenticated";



GRANT SELECT("community_id"),INSERT("community_id") ON TABLE "public"."residency_requests" TO "authenticated";



GRANT SELECT("unit_number"),INSERT("unit_number") ON TABLE "public"."residency_requests" TO "authenticated";



GRANT SELECT("status") ON TABLE "public"."residency_requests" TO "authenticated";



GRANT SELECT("created_at") ON TABLE "public"."residency_requests" TO "authenticated";



GRANT SELECT("reviewed_at") ON TABLE "public"."residency_requests" TO "authenticated";



GRANT SELECT("lease_start_date"),INSERT("lease_start_date") ON TABLE "public"."residency_requests" TO "authenticated";



GRANT SELECT("lease_end_date"),INSERT("lease_end_date") ON TABLE "public"."residency_requests" TO "authenticated";



GRANT SELECT("lease_type"),INSERT("lease_type") ON TABLE "public"."residency_requests" TO "authenticated";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."units" TO "anon";
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."units" TO "authenticated";
GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."units" TO "service_role";



ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "postgres";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "postgres";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLES TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLES TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLES TO "service_role";







