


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


CREATE OR REPLACE FUNCTION "public"."can_discover_club"("p_club_id" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

    select exists (

        select 1

        from public.clubs c

        where c.id = p_club_id

        and c.status in ('active', 'archived')

        and public.has_community_access(
            c.community_id
        )

        and (

            -- Public and private clubs are discoverable.

            c.visibility in ('public', 'private')

            or exists (

                -- Hidden clubs are only discoverable
                -- by active or invited members.

                select 1

                from public.club_memberships m

                where m.club_id = c.id

                and m.user_id = (select auth.uid())

                and m.status in (
                    'active',
                    'invited'
                )

            )

        )

    );

$$;


ALTER FUNCTION "public"."can_discover_club"("p_club_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."cancel_club_event"("p_event_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

declare

    v_club_id uuid;

begin

    -- Require the resident to be signed in.

    if auth.uid() is null then
        raise exception 'You must be signed in.';
    end if;


    -- Identify the event's club.

    select e.club_id

    into v_club_id

    from public.club_events e

    where e.id = p_event_id

    and e.cancelled_at is null;


    if not found then
        raise exception 'Event is unavailable.';
    end if;


    -- Lock the club before cancelling.

    perform 1

    from public.clubs

    where id = v_club_id

    for update;


    if not found then
        raise exception 'Event is unavailable.';
    end if;


    -- Allow organizers to cancel their own events.
    -- Verified club leaders can also cancel events.

    update public.club_events

    set cancelled_at = now()

    where id = p_event_id

    and cancelled_at is null

    and starts_at > now()

    and (

        created_by = auth.uid()

        or public.has_club_leadership(v_club_id)

    );


    if not found then
        raise exception 'Event cannot be cancelled.';
    end if;


    -- Cancellation preserves event history
    -- and does not reset the inactivity clock.

end;

$$;


ALTER FUNCTION "public"."cancel_club_event"("p_event_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."claim_club_leadership"("p_club_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

declare

    -- Identify the resident claiming the club.

    v_user_id uuid := auth.uid();

    -- Store the selected club.

    v_club public.clubs%rowtype;

begin

    -- Require the resident to be signed in.

    if v_user_id is null then

        raise exception 'You must be signed in.';

    end if;


    -- Lock the club so two residents
    -- cannot claim it simultaneously.

    select *

    into v_club

    from public.clubs

    where id = p_club_id

    for update;


    -- Require an existing, discoverable club.

    if not found

        or v_club.status not in ('active', 'archived')

        or not public.can_discover_club(p_club_id)

    then

        raise exception 'Club is unavailable.';

    end if;


    -- Prevent claiming a club that still
    -- has a verified creator or co-creator.

    if exists (

        select 1

        from public.club_memberships m

        where m.club_id = p_club_id

        and m.status = 'active'

        and m.role in ('creator', 'co_creator')

        and public.user_has_community_access(

            m.user_id,

            v_club.community_id

        )

    ) then

        raise exception 'This club still has active leadership.';

    end if;


    -- Existing verified members can claim
    -- leadership before outside residents.

    if not public.has_club_membership(p_club_id) then


        -- Only public clubs can be claimed
        -- by residents outside the club.

        if v_club.visibility <> 'public' then

            raise exception 'Club membership is required.';

        end if;


        -- Give existing verified members priority.

        if exists (

            select 1

            from public.club_memberships m

            where m.club_id = p_club_id

            and m.status = 'active'

            and public.user_has_community_access(

                m.user_id,

                v_club.community_id

            )

        ) then

            raise exception 'Existing club members have priority.';

        end if;


        -- Prevent previously removed residents
        -- from bypassing membership restrictions.

        if exists (

            select 1

            from public.club_memberships m

            where m.club_id = p_club_id

            and m.user_id = v_user_id

            and m.status = 'removed'

        ) then

            raise exception 'Club membership is unavailable.';

        end if;

    end if;


    -- Remove outdated leadership privileges.
    -- Preserve existing membership records.

    update public.club_memberships

    set role = 'member'

    where club_id = p_club_id

    and role in ('creator', 'co_creator');


    -- Register the new club creator.

    insert into public.club_memberships (

        club_id,

        user_id,

        role,

        status,

        joined_at,

        left_at

    )

    values (

        p_club_id,

        v_user_id,

        'creator',

        'active',

        now(),

        null

    )

    on conflict (club_id, user_id)

    do update set

        role = 'creator',

        status = 'active',

        joined_at = case

            when public.club_memberships.status = 'active'

            then public.club_memberships.joined_at

            else now()

        end,

        left_at = null;


    -- Clear the abandonment clock because
    -- the club now has a verified member.

    update public.clubs

    set abandoned_at = null

    where id = p_club_id;

end;

$$;


ALTER FUNCTION "public"."claim_club_leadership"("p_club_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."create_club"("p_community_id" "uuid", "p_name" "text", "p_description" "text", "p_visibility" "text" DEFAULT 'public'::"text") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

declare

    -- Store the resident's identity.

    v_user_id uuid := auth.uid();


    -- Store the newly created club ID.

    v_club_id uuid;

begin

    -- Require the resident to be signed in.

    if v_user_id is null then

        raise exception 'You must be signed in.';

    end if;


    -- Require verified residency in the community.

    if not public.has_community_access(
        p_community_id
    ) then

        raise exception 'Verified residency is required.';

    end if;


    -- Validate the club name.

    if p_name is null

        or char_length(trim(p_name))
            not between 1 and 100

    then

        raise exception 'Enter a club name between 1 and 100 characters.';

    end if;


    -- Validate the club description.

    if p_description is not null

        and char_length(trim(p_description)) > 2000

    then

        raise exception 'Club descriptions cannot exceed 2000 characters.';

    end if;


    -- Validate the selected privacy option.

    if p_visibility is null

        or p_visibility not in (
            'public',
            'private',
            'hidden'
        )

    then

        raise exception 'Select a valid club visibility.';

    end if;


    -- Create the club and start its
    -- six-month inactivity clock.

    insert into public.clubs (

        community_id,

        created_by,

        name,

        description,

        visibility,

        status,

        last_activity_at

    )

    values (

        p_community_id,

        v_user_id,

        trim(p_name),

        nullif(trim(p_description), ''),

        p_visibility,

        'active',

        now()

    )

    returning id into v_club_id;


    -- Register the founder as the first
    -- active member and club creator.

    insert into public.club_memberships (

        club_id,

        user_id,

        role,

        status,

        joined_at

    )

    values (

        v_club_id,

        v_user_id,

        'creator',

        'active',

        now()

    );


    -- Return the newly created club ID.

    return v_club_id;

end;

$$;


ALTER FUNCTION "public"."create_club"("p_community_id" "uuid", "p_name" "text", "p_description" "text", "p_visibility" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."create_club_comment"("p_post_id" "uuid", "p_body" "text", "p_parent_comment_id" "uuid" DEFAULT NULL::"uuid") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

declare

    v_club_id uuid;

    v_comment_id uuid;

begin

    -- Require the resident to be signed in.

    if auth.uid() is null then
        raise exception 'You must be signed in.';
    end if;


    -- Validate the comment.

    if p_body is null

        or char_length(trim(p_body))
            not between 1 and 2000

    then

        raise exception 'Enter a comment between 1 and 2000 characters.';

    end if;


    -- Identify the club associated with the post.

    select cp.club_id

    into v_club_id

    from public.club_posts cp

    where cp.id = p_post_id

    and cp.deleted_at is null;


    if not found then
        raise exception 'Post is unavailable.';
    end if;


    -- Lock the club to prevent conflicting changes.

    perform 1

    from public.clubs

    where id = v_club_id

    for update;


    -- Require active club membership.

    if not found

        or not public.has_club_access(v_club_id)

    then

        raise exception 'Club is unavailable.';

    end if;


    -- Confirm the post is still available.

    perform 1

    from public.club_posts

    where id = p_post_id

    and deleted_at is null

    for update;


    if not found then
        raise exception 'Post is unavailable.';
    end if;


    -- Validate the parent comment when replying.

    if p_parent_comment_id is not null then

        perform 1

        from public.club_post_comments

        where id = p_parent_comment_id

        and post_id = p_post_id

        and deleted_at is null

        for update;


        if not found then

            raise exception 'Comment is unavailable.';

        end if;

    end if;


    -- Save the new comment or reply.

    insert into public.club_post_comments (

        post_id,

        author_id,

        parent_comment_id,

        body

    )

    values (

        p_post_id,

        auth.uid(),

        p_parent_comment_id,

        trim(p_body)

    )

    returning id into v_comment_id;


    -- Comments do not reset the inactivity clock.

    return v_comment_id;

end;

$$;


ALTER FUNCTION "public"."create_club_comment"("p_post_id" "uuid", "p_body" "text", "p_parent_comment_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."create_club_event"("p_club_id" "uuid", "p_title" "text", "p_description" "text", "p_location" "text", "p_starts_at" timestamp with time zone, "p_ends_at" timestamp with time zone) RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

declare

    v_event_id uuid;

begin

    -- Require the resident to be signed in.

    if auth.uid() is null then
        raise exception 'You must be signed in.';
    end if;


    -- Lock the club before creating an event.

    perform 1

    from public.clubs

    where id = p_club_id

    for update;


    -- Require active club membership.

    if not found

        or not public.has_club_access(p_club_id)

    then

        raise exception 'Club is unavailable.';

    end if;


    -- Validate the event title.

    if p_title is null

        or char_length(trim(p_title))
            not between 1 and 150

    then

        raise exception 'Enter an event title between 1 and 150 characters.';

    end if;


    -- Validate the event description.

    if char_length(trim(p_description)) > 5000 then

        raise exception 'Event descriptions cannot exceed 5000 characters.';

    end if;


    -- Validate the event location.

    if char_length(trim(p_location)) > 300 then

        raise exception 'Event locations cannot exceed 300 characters.';

    end if;


    -- Require a future event start date.

    if p_starts_at is null

        or p_starts_at <= now()

    then

        raise exception 'Select a future event start date.';

    end if;


    -- Validate the optional end date.

    if p_ends_at is not null

        and p_ends_at <= p_starts_at

    then

        raise exception 'The event must end after it starts.';

    end if;


    -- Create the event.

    insert into public.club_events (

        club_id,

        created_by,

        title,

        description,

        location,

        starts_at,

        ends_at

    )

    values (

        p_club_id,

        auth.uid(),

        trim(p_title),

        nullif(trim(p_description), ''),

        nullif(trim(p_location), ''),

        p_starts_at,

        p_ends_at

    )

    returning id into v_event_id;


    -- Restart the six-month inactivity clock.

    update public.clubs

    set

        last_activity_at = now(),

        abandoned_at = null

    where id = p_club_id;


    return v_event_id;

end;

$$;


ALTER FUNCTION "public"."create_club_event"("p_club_id" "uuid", "p_title" "text", "p_description" "text", "p_location" "text", "p_starts_at" timestamp with time zone, "p_ends_at" timestamp with time zone) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."delete_my_club_comment"("p_comment_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

begin

    -- Require the resident to be signed in.

    if auth.uid() is null then
        raise exception 'You must be signed in.';
    end if;


    -- Hide the comment while preserving replies.

    update public.club_post_comments

    set deleted_at = now()

    where id = p_comment_id

    and author_id = auth.uid()

    and deleted_at is null;


    if not found then
        raise exception 'Comment is unavailable.';
    end if;

end;

$$;


ALTER FUNCTION "public"."delete_my_club_comment"("p_comment_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."delete_my_club_post"("p_post_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

begin

    -- Require the resident to be signed in.

    if auth.uid() is null then
        raise exception 'You must be signed in.';
    end if;


    -- Hide the post without immediately
    -- destroying its database record.

    update public.club_posts

    set

        deleted_at = now(),

        deletion_reason = 'author_deleted'

    where id = p_post_id

    and author_id = auth.uid()

    and deleted_at is null;


    -- Prevent residents from deleting
    -- another resident's post.

    if not found then
        raise exception 'Post is unavailable.';
    end if;

end;

$$;


ALTER FUNCTION "public"."delete_my_club_post"("p_post_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."delete_my_comment"("p_comment_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

begin

    -- Hide the comment without deleting its replies.

    update public.post_comments

    set deleted_at = now()

    where id = p_comment_id

    and author_id = auth.uid()

    and deleted_at is null;


    -- Prevent residents from deleting
    -- someone else's comment.

    if not found then

        raise exception 'Comment is unavailable.';

    end if;

end;

$$;


ALTER FUNCTION "public"."delete_my_comment"("p_comment_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."delete_my_post"("p_post_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

begin

    -- Hide the post without permanently erasing it.

    update public.posts

    set

        deleted_at = now(),

        deletion_reason = 'author_deleted'

    where id = p_post_id

    and author_id = auth.uid()

    and deleted_at is null;


    -- Prevent residents from deleting someone else's post.

    if not found then

        raise exception 'Post is unavailable.';

    end if;

end;

$$;


ALTER FUNCTION "public"."delete_my_post"("p_post_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."edit_club"("p_club_id" "uuid", "p_name" "text", "p_description" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

declare

    -- Store the selected club.

    v_club public.clubs%rowtype;

begin

    -- Require the resident to be signed in.

    if auth.uid() is null then

        raise exception 'You must be signed in.';

    end if;


    -- Find and lock the selected club.

    select *

    into v_club

    from public.clubs

    where id = p_club_id

    for update;


    -- Require an active club.

    if not found

        or v_club.status <> 'active'

    then

        raise exception 'Club is unavailable.';

    end if;


    -- Require verified creator or co-creator
    -- permissions.

    if not public.has_club_leadership(p_club_id) then

        raise exception 'Club leadership is required.';

    end if;


    -- Validate the club name.

    if p_name is null

        or char_length(trim(p_name))
            not between 1 and 100

    then

        raise exception 'Enter a club name between 1 and 100 characters.';

    end if;


    -- Validate the club description.

    if p_description is not null

        and char_length(trim(p_description)) > 2000

    then

        raise exception 'Club descriptions cannot exceed 2000 characters.';

    end if;


    -- Update the club details without changing
    -- its membership or inactivity clock.

    update public.clubs

    set

        name = trim(p_name),

        description = nullif(
            trim(p_description), ''
        )

    where id = p_club_id;

end;

$$;


ALTER FUNCTION "public"."edit_club"("p_club_id" "uuid", "p_name" "text", "p_description" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."edit_club_event"("p_event_id" "uuid", "p_title" "text", "p_description" "text", "p_location" "text", "p_starts_at" timestamp with time zone, "p_ends_at" timestamp with time zone) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

declare

    v_club_id uuid;

begin

    -- Require the resident to be signed in.

    if auth.uid() is null then
        raise exception 'You must be signed in.';
    end if;


    -- Identify the event's club.

    select e.club_id

    into v_club_id

    from public.club_events e

    where e.id = p_event_id

    and e.cancelled_at is null;


    if not found then
        raise exception 'Event is unavailable.';
    end if;


    -- Lock the club before editing.

    perform 1

    from public.clubs

    where id = v_club_id

    for update;


    -- Require active club membership.

    if not found

        or not public.has_club_access(v_club_id)

    then

        raise exception 'Club is unavailable.';

    end if;


    -- Validate the event title.

    if p_title is null

        or char_length(trim(p_title))
            not between 1 and 150

    then

        raise exception 'Enter a valid event title.';

    end if;


    -- Validate the description and location.

    if char_length(trim(p_description)) > 5000

        or char_length(trim(p_location)) > 300

    then

        raise exception 'Event details are too long.';

    end if;


    -- Validate the event dates.

    if p_starts_at is null

        or p_starts_at <= now()

        or (

            p_ends_at is not null

            and p_ends_at <= p_starts_at

        )

    then

        raise exception 'Select valid future event dates.';

    end if;


    -- Allow the organizer or club leaders
    -- to edit upcoming events.

    update public.club_events

    set

        title = trim(p_title),

        description = nullif(trim(p_description), ''),

        location = nullif(trim(p_location), ''),

        starts_at = p_starts_at,

        ends_at = p_ends_at

    where id = p_event_id

    and cancelled_at is null

    and starts_at > now()

    and (

        created_by = auth.uid()

        or public.has_club_leadership(v_club_id)

    );


    if not found then
        raise exception 'Event cannot be edited.';
    end if;


    -- Editing does not reset the inactivity clock.

end;

$$;


ALTER FUNCTION "public"."edit_club_event"("p_event_id" "uuid", "p_title" "text", "p_description" "text", "p_location" "text", "p_starts_at" timestamp with time zone, "p_ends_at" timestamp with time zone) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."edit_my_club_comment"("p_comment_id" "uuid", "p_body" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

declare

    v_club_id uuid;

    v_post_id uuid;

begin

    -- Require the resident to be signed in.

    if auth.uid() is null then
        raise exception 'You must be signed in.';
    end if;


    -- Validate the updated comment.

    if p_body is null

        or char_length(trim(p_body))
            not between 1 and 2000

    then

        raise exception 'Enter a comment between 1 and 2000 characters.';

    end if;


    -- Find the resident's own comment.

    select cp.club_id, cp.id

    into v_club_id, v_post_id

    from public.club_post_comments cc

    join public.club_posts cp

        on cp.id = cc.post_id

    where cc.id = p_comment_id

    and cc.author_id = auth.uid()

    and cc.deleted_at is null

    and cp.deleted_at is null;


    if not found then
        raise exception 'Comment is unavailable.';
    end if;


    -- Lock the club before editing.

    perform 1

    from public.clubs

    where id = v_club_id

    for update;


    -- Require active club membership.

    if not found

        or not public.has_club_access(v_club_id)

    then

        raise exception 'Club is unavailable.';

    end if;


    -- Confirm the post has not been deleted.

    perform 1

    from public.club_posts

    where id = v_post_id

    and deleted_at is null

    for update;


    if not found then
        raise exception 'Post is unavailable.';
    end if;


    -- Update only the resident's own comment.

    update public.club_post_comments

    set body = trim(p_body)

    where id = p_comment_id

    and author_id = auth.uid()

    and deleted_at is null;


    if not found then
        raise exception 'Comment is unavailable.';
    end if;

end;

$$;


ALTER FUNCTION "public"."edit_my_club_comment"("p_comment_id" "uuid", "p_body" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."edit_my_club_post"("p_post_id" "uuid", "p_title" "text", "p_body" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

declare

    v_club_id uuid;

begin

    -- Require the resident to be signed in.

    if auth.uid() is null then
        raise exception 'You must be signed in.';
    end if;


    -- Identify the club associated with the post.

    select club_id

    into v_club_id

    from public.club_posts

    where id = p_post_id

    and author_id = auth.uid()

    and deleted_at is null;


    if not found then
        raise exception 'Post is unavailable.';
    end if;


    -- Lock the club to prevent conflicting changes.

    perform 1

    from public.clubs

    where id = v_club_id

    for update;


    -- Require active club membership.

    if not found

        or not public.has_club_access(v_club_id)

    then

        raise exception 'Club is unavailable.';

    end if;


    -- Validate the post title.

    if p_title is not null

        and char_length(trim(p_title)) > 150

    then

        raise exception 'Post titles cannot exceed 150 characters.';

    end if;


    -- Validate the post content.

    if p_body is null

        or char_length(trim(p_body))
            not between 1 and 5000

    then

        raise exception 'Enter a post between 1 and 5000 characters.';

    end if;


    -- Update the resident's own post.
    -- Do not reset the club's inactivity clock.

    update public.club_posts

    set

        title = nullif(trim(p_title), ''),

        body = trim(p_body)

    where id = p_post_id

    and author_id = auth.uid()

    and deleted_at is null;


    if not found then
        raise exception 'Post is unavailable.';
    end if;

end;

$$;


ALTER FUNCTION "public"."edit_my_club_post"("p_post_id" "uuid", "p_title" "text", "p_body" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."edit_my_comment"("p_comment_id" "uuid", "p_body" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

begin

    -- Require valid comment content.

    if p_body is null
        or char_length(trim(p_body)) not between 1 and 2000
    then

        raise exception 'Enter a comment between 1 and 2000 characters.';

    end if;


    -- Update the comment only if the resident owns it
    -- and still has access to the community post.

    update public.post_comments c

    set body = trim(p_body)

    from public.posts p

    where c.id = p_comment_id

    and c.author_id = auth.uid()

    and c.deleted_at is null

    and p.id = c.post_id

    and p.deleted_at is null

    and public.has_community_access(p.community_id);


    -- Prevent unauthorized editing.

    if not found then

        raise exception 'Comment is unavailable.';

    end if;

end;

$$;


ALTER FUNCTION "public"."edit_my_comment"("p_comment_id" "uuid", "p_body" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."edit_my_post"("p_post_id" "uuid", "p_category" "text", "p_title" "text", "p_body" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

declare

    v_community_id uuid;

    v_body text;

begin

    -- Find the resident's active post.

    select community_id

    into v_community_id

    from public.posts

    where id = p_post_id

    and author_id = auth.uid()

    and deleted_at is null

    for update;


    -- Confirm ownership and community access.

    if not found then

        raise exception 'Post is unavailable.';

    end if;

    if not public.has_community_access(v_community_id)
    then

        raise exception 'You cannot access this post.';

    end if;


    -- Convert empty text into null.

    v_body := nullif(trim(p_body), '');


    -- Prevent the resident from creating an empty post.

    if v_body is null

        and not exists (

            select 1

            from public.post_images

            where post_id = p_post_id

        )

    then

        raise exception 'A post must contain text or a photo.';

    end if;


    -- Save the updated post content.

    update public.posts

    set

        category = p_category,

        title = nullif(trim(p_title), ''),

        body = v_body

    where id = p_post_id;

end;

$$;


ALTER FUNCTION "public"."edit_my_post"("p_post_id" "uuid", "p_category" "text", "p_title" "text", "p_body" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_club_events"("p_club_id" "uuid") RETURNS TABLE("event_id" "uuid", "organizer_id" "uuid", "organizer_name" "text", "title" "text", "description" "text", "location" "text", "starts_at" timestamp with time zone, "ends_at" timestamp with time zone, "cancelled_at" timestamp with time zone, "is_own_event" boolean, "can_manage" boolean)
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

begin

    -- Require verified club membership.
    -- Archived event history remains accessible.

    if auth.uid() is null

        or not public.has_club_membership(p_club_id)

    then

        raise exception 'Club membership is required.';

    end if;


    -- Retrieve event information.

    return query

    select

        e.id,

        e.created_by,

        coalesce(

            nullif(trim(p.display_name), ''),

            p.first_name || ' ' ||
                left(p.last_name, 1) || '.'

        ),

        e.title,

        e.description,

        e.location,

        e.starts_at,

        e.ends_at,

        e.cancelled_at,

        e.created_by = auth.uid(),

        (

            e.cancelled_at is null

            and e.starts_at > now()

            and public.has_club_access(p_club_id)

            and (

                e.created_by = auth.uid()

                or public.has_club_leadership(p_club_id)

            )

        )

    from public.club_events e

    join public.profiles p

        on p.id = e.created_by

    where e.club_id = p_club_id


    -- Display upcoming events first,
    -- followed by event history.

    order by

        case

            when e.starts_at >= now()

                and e.cancelled_at is null

            then 0

            else 1

        end,

        case

            when e.starts_at >= now()

                and e.cancelled_at is null

            then e.starts_at

        end asc,

        e.starts_at desc,

        e.id;

end;

$$;


ALTER FUNCTION "public"."get_club_events"("p_club_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_club_feed"("p_club_id" "uuid", "p_limit" integer DEFAULT 20, "p_offset" integer DEFAULT 0) RETURNS TABLE("post_id" "uuid", "author_id" "uuid", "author_name" "text", "author_avatar_url" "text", "title" "text", "body" "text", "created_at" timestamp with time zone, "updated_at" timestamp with time zone, "is_own_post" boolean, "like_count" bigint, "dislike_count" bigint, "comment_count" bigint, "my_reaction" "text")
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

begin

    -- Require verified club membership.

    if auth.uid() is null

        or not public.has_club_membership(p_club_id)

    then

        raise exception 'Club membership is required.';

    end if;


    -- Retrieve posts and their engagement counts.

    return query

    select

        cp.id,

        cp.author_id,

        coalesce(

            nullif(trim(p.display_name), ''),

            p.first_name || ' ' ||
                left(p.last_name, 1) || '.'

        ),

        p.avatar_url,

        cp.title,

        cp.body,

        cp.created_at,

        cp.updated_at,

        cp.author_id = auth.uid(),


        -- Return total likes and dislikes.

        reactions.likes,

        reactions.dislikes,


        -- Return the number of active comments.

        comments.total,


        -- Return only the current resident's reaction.

        mr.reaction_type


    from public.club_posts cp

    join public.profiles p

        on p.id = cp.author_id


    -- Count likes and dislikes.

    cross join lateral (

        select

            count(*) filter (

                where r.reaction_type = 'like'

            ) as likes,

            count(*) filter (

                where r.reaction_type = 'dislike'

            ) as dislikes

        from public.club_post_reactions r

        where r.post_id = cp.id

    ) reactions


    -- Count comments and replies.
    -- Exclude deleted comments.

    cross join lateral (

        select count(*) as total

        from public.club_post_comments cc

        where cc.post_id = cp.id

        and cc.deleted_at is null

    ) comments


    -- Retrieve the current resident's reaction.

    left join public.club_post_reactions mr

        on mr.post_id = cp.id

        and mr.user_id = auth.uid()


    -- Restrict results to the selected club.

    where cp.club_id = p_club_id

    and cp.deleted_at is null


    -- Display the newest posts first.

    order by cp.created_at desc, cp.id desc


    -- Load posts in manageable batches.

    limit least(
        greatest(coalesce(p_limit, 20), 1),
        50
    )

    offset greatest(coalesce(p_offset, 0), 0);

end;

$$;


ALTER FUNCTION "public"."get_club_feed"("p_club_id" "uuid", "p_limit" integer, "p_offset" integer) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_club_members"("p_club_id" "uuid") RETURNS TABLE("user_id" "uuid", "display_name" "text", "avatar_url" "text", "role" "text", "membership_status" "text", "joined_at" timestamp with time zone, "requested_at" timestamp with time zone)
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

declare

    -- Store the club's community ID.

    v_community_id uuid;


    -- Determine whether the resident
    -- has club leadership permissions.

    v_is_leader boolean;

begin

    -- Require verified club membership.
    -- Archived club members can still view members.

    if auth.uid() is null

        or not public.has_club_membership(p_club_id)

    then

        raise exception 'Club membership is required.';

    end if;


    -- Identify the club's apartment community.

    select c.community_id

    into v_community_id

    from public.clubs c

    where c.id = p_club_id;


    -- Check whether the resident is a leader.

    v_is_leader :=
        public.has_club_leadership(p_club_id);


    -- Retrieve authorized membership information.

    return query

    select

        m.user_id,


        -- Use the resident's chosen display name.
        -- Otherwise use their first name and last initial.

        coalesce(

            nullif(trim(p.display_name), ''),

            p.first_name || ' ' ||
                left(p.last_name, 1) || '.'

        ),


        p.avatar_url,

        m.role,

        m.status,

        m.joined_at,

        case

            when m.status in ('pending', 'invited')

            then m.updated_at

            else null

        end


    from public.club_memberships m


    -- Retrieve the resident's profile information.

    join public.profiles p

        on p.id = m.user_id


    -- Only retrieve memberships for this club.

    where m.club_id = p_club_id


    -- Only include currently verified residents.

    and public.user_has_community_access(

        m.user_id,

        v_community_id

    )


    -- All members can see active members.
    -- Only leaders can see requests and invitations.

    and (

        m.status = 'active'

        or (

            v_is_leader

            and m.status in ('pending', 'invited')

        )

    )


    -- Display creators first, followed by
    -- co-creators, members, and pending requests.

    order by

        case

            when m.status = 'pending' then 3

            when m.status = 'invited' then 4

            when m.role = 'creator' then 0

            when m.role = 'co_creator' then 1

            else 2

        end,

        lower(

            coalesce(

                nullif(trim(p.display_name), ''),

                p.first_name || ' ' ||
                    left(p.last_name, 1) || '.'

            )

        ),

        m.user_id;

end;

$$;


ALTER FUNCTION "public"."get_club_members"("p_club_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_club_post_comments"("p_post_id" "uuid") RETURNS TABLE("comment_id" "uuid", "parent_comment_id" "uuid", "author_id" "uuid", "author_name" "text", "author_avatar_url" "text", "body" "text", "created_at" timestamp with time zone, "updated_at" timestamp with time zone, "is_own_comment" boolean, "is_deleted" boolean)
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

declare

    v_club_id uuid;

begin

    -- Identify the club associated with the post.

    select cp.club_id

    into v_club_id

    from public.club_posts cp

    where cp.id = p_post_id

    and cp.deleted_at is null;


    -- Require verified membership.
    -- Archived club history remains readable.

    if not found

        or auth.uid() is null

        or not public.has_club_membership(v_club_id)

    then

        raise exception 'Post is unavailable.';

    end if;


    -- Retrieve comments and their authors.

    return query

    select

        cc.id,

        cc.parent_comment_id,


        -- Hide the identity of deleted comments.

        case

            when cc.deleted_at is null

            then cc.author_id

            else null

        end,


        case

            when cc.deleted_at is null

            then coalesce(

                nullif(trim(p.display_name), ''),

                p.first_name || ' ' ||
                    left(p.last_name, 1) || '.'

            )

            else null

        end,


        case

            when cc.deleted_at is null

            then p.avatar_url

            else null

        end,


        -- Preserve reply threads when
        -- a parent comment is deleted.

        case

            when cc.deleted_at is null

            then cc.body

            else '[Comment deleted]'

        end,

        cc.created_at,

        cc.updated_at,

        (

            cc.author_id = auth.uid()

            and cc.deleted_at is null

        ),

        cc.deleted_at is not null


    from public.club_post_comments cc

    join public.profiles p

        on p.id = cc.author_id

    where cc.post_id = p_post_id

    order by cc.created_at, cc.id;

end;

$$;


ALTER FUNCTION "public"."get_club_post_comments"("p_post_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_community_clubs"("p_community_id" "uuid") RETURNS TABLE("club_id" "uuid", "name" "text", "description" "text", "cover_image_path" "text", "visibility" "text", "status" "text", "founder_name" "text", "created_at" timestamp with time zone, "last_activity_at" timestamp with time zone, "archived_at" timestamp with time zone, "member_count" bigint, "my_membership_status" "text", "my_role" "text", "can_claim" boolean, "can_restore" boolean)
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

begin

    -- Require verified community residency.

    if auth.uid() is null

        or not public.has_community_access(
            p_community_id
        )

    then

        raise exception 'Verified residency is required.';

    end if;


    -- Retrieve the club directory.

    return query

    select

        c.id,

        c.name,

        c.description,

        c.cover_image_path,

        c.visibility,

        c.status,


        -- Preserve the original founder's credit.

        coalesce(

            nullif(trim(p.display_name), ''),

            p.first_name || ' ' ||
                left(p.last_name, 1) || '.'

        ),


        c.created_at,

        c.last_activity_at,

        c.archived_at,


        -- Count only members who currently
        -- have verified community residency.

        members.total,


        -- Retrieve the current resident's
        -- membership status and role.

        m.status,

        case

            when m.status = 'active'
                then m.role

            else null

        end,


        -- Determine whether the current resident
        -- is eligible to claim leadership.

        (

            leaders.total = 0

            and (

                coalesce(m.status = 'active', false)

                or (

                    c.visibility = 'public'

                    and members.total = 0

                    and m.status is distinct from 'removed'

                )

            )

        ),


        -- Determine whether the current resident
        -- can restore an archived club.

        (

            c.status = 'archived'

            and public.has_club_leadership(c.id)

        )


    from public.clubs c


    -- Retrieve the original founder's profile.

    join public.profiles p

        on p.id = c.created_by


    -- Retrieve only the current resident's membership.

    left join public.club_memberships m

        on m.club_id = c.id

        and m.user_id = auth.uid()


    -- Count currently verified club members.

    cross join lateral (

        select count(*) as total

        from public.club_memberships cm

        where cm.club_id = c.id

        and cm.status = 'active'

        and public.user_has_community_access(

            cm.user_id,

            c.community_id

        )

    ) members


    -- Count currently verified club leaders.

    cross join lateral (

        select count(*) as total

        from public.club_memberships cm

        where cm.club_id = c.id

        and cm.status = 'active'

        and cm.role in ('creator', 'co_creator')

        and public.user_has_community_access(

            cm.user_id,

            c.community_id

        )

    ) leaders


    -- Restrict results to discoverable clubs
    -- within the selected community.

    where c.community_id = p_community_id

    and public.can_discover_club(c.id)


    -- Display active clubs before archived clubs.
    -- Sort clubs alphabetically within each group.

    order by

        case

            when c.status = 'active' then 0

            else 1

        end,

        lower(c.name),

        c.id;

end;

$$;


ALTER FUNCTION "public"."get_community_clubs"("p_community_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_community_feed"("p_community_id" "uuid", "p_limit" integer DEFAULT 20, "p_offset" integer DEFAULT 0) RETURNS TABLE("post_id" "uuid", "author_id" "uuid", "author_name" "text", "author_avatar_url" "text", "category" "text", "title" "text", "body" "text", "created_at" timestamp with time zone, "updated_at" timestamp with time zone, "is_own_post" boolean, "like_count" bigint, "dislike_count" bigint, "comment_count" bigint, "my_reaction" "text", "my_removal_vote" boolean, "images" "jsonb")
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

begin

    -- Confirm verified community access.

    if auth.uid() is null

        or not public.has_community_access(p_community_id)

    then

        raise exception 'You cannot access this community.';

    end if;


    -- Retrieve community posts and related information.

    return query

    select

        p.id,

        p.author_id,

        -- Display the resident's chosen public name.

        coalesce(

            nullif(trim(pr.display_name), ''),

            pr.first_name || ' ' ||
                left(pr.last_name, 1) || '.'

        ),

        pr.avatar_url,

        p.category,

        p.title,

        p.body,

        p.created_at,

        p.updated_at,

        -- Identify posts belonging to the signed-in resident.

        p.author_id = auth.uid(),


        -- Count likes.

        (

            select count(*)

            from public.post_reactions r

            where r.post_id = p.id

            and r.reaction_type = 'like'

        ),


        -- Count dislikes.

        (

            select count(*)

            from public.post_reactions r

            where r.post_id = p.id

            and r.reaction_type = 'dislike'

        ),


        -- Count active comments and replies.

        (

            select count(*)

            from public.post_comments c

            where c.post_id = p.id

            and c.deleted_at is null

        ),


        -- Retrieve the signed-in resident's reaction.

        (

            select r.reaction_type

            from public.post_reactions r

            where r.post_id = p.id

            and r.user_id = auth.uid()

        ),


        -- Check whether the resident voted for removal.
        -- Do not reveal other residents' votes.

        exists (

            select 1

            from public.post_removal_votes v

            where v.post_id = p.id

            and v.user_id = auth.uid()

        ),


        -- Retrieve attached photos in display order.

        coalesce(

            (

                select jsonb_agg(

                    jsonb_build_object(

                        'id', i.id,

                        'storage_path', i.storage_path,

                        'display_order', i.display_order,

                        'alt_text', i.alt_text

                    )

                    order by i.display_order

                )

                from public.post_images i

                where i.post_id = p.id

            ),

            '[]'::jsonb

        )


    from public.posts p

    join public.profiles pr

        on pr.id = p.author_id


    -- Only retrieve active posts in this community.

    where p.community_id = p_community_id

    and p.deleted_at is null


    -- Display the newest posts first.

    order by p.created_at desc, p.id desc


    -- Load a limited number of posts at a time.

    limit least(greatest(coalesce(p_limit, 20), 1), 50)

    offset greatest(coalesce(p_offset, 0), 0);

end;

$$;


ALTER FUNCTION "public"."get_community_feed"("p_community_id" "uuid", "p_limit" integer, "p_offset" integer) OWNER TO "postgres";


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


CREATE OR REPLACE FUNCTION "public"."get_post_comments"("p_post_id" "uuid") RETURNS TABLE("comment_id" "uuid", "parent_comment_id" "uuid", "author_id" "uuid", "author_name" "text", "author_avatar_url" "text", "body" "text", "created_at" timestamp with time zone, "updated_at" timestamp with time zone, "is_own_comment" boolean, "is_deleted" boolean)
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

declare

    v_community_id uuid;

begin

    -- Find the active post.

    select p.community_id

    into v_community_id

    from public.posts p

    where p.id = p_post_id

    and p.deleted_at is null;


    -- Confirm the resident can access this post.

    if not found

        or auth.uid() is null

        or not public.has_community_access(v_community_id)

    then

        raise exception 'Post is unavailable.';

    end if;


    -- Retrieve comments and their public author information.

    return query

    select

        c.id,

        c.parent_comment_id,


        -- Hide the identity of deleted comment authors.

        case

            when c.deleted_at is not null then null

            else c.author_id

        end,


        -- Display the resident's chosen public name.

        case

            when c.deleted_at is not null then null

            else coalesce(

                nullif(trim(pr.display_name), ''),

                pr.first_name || ' ' ||
                    left(pr.last_name, 1) || '.'

            )

        end,


        -- Hide the profile photo of deleted comment authors.

        case

            when c.deleted_at is not null then null

            else pr.avatar_url

        end,


        -- Replace deleted content with a placeholder.

        case

            when c.deleted_at is not null
                then '[Comment deleted]'

            else c.body

        end,


        c.created_at,

        c.updated_at,


        -- Identify comments belonging to the current resident.

        (
            c.author_id = auth.uid()

            and c.deleted_at is null
        ),


        -- Identify deleted comments.

        c.deleted_at is not null


    from public.post_comments c

    join public.profiles pr

        on pr.id = c.author_id


    -- Only retrieve comments belonging to this post.

    where c.post_id = p_post_id


    -- Preserve the chronological conversation order.

    order by c.created_at asc, c.id asc;

end;

$$;


ALTER FUNCTION "public"."get_post_comments"("p_post_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."has_club_access"("p_club_id" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

    select exists (

        select 1

        from public.clubs c

        where c.id = p_club_id

        and c.status = 'active'

        and public.has_club_membership(c.id)

    );

$$;


ALTER FUNCTION "public"."has_club_access"("p_club_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."has_club_leadership"("p_club_id" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

    select exists (

        select 1

        from public.club_memberships m

        where m.club_id = p_club_id

        and m.user_id = (select auth.uid())

        and m.status = 'active'

        and m.role in (
            'creator',
            'co_creator'
        )

        and public.has_club_membership(
            m.club_id
        )

    );

$$;


ALTER FUNCTION "public"."has_club_leadership"("p_club_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."has_club_membership"("p_club_id" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

    select exists (

        select 1

        from public.club_memberships m

        join public.clubs c
            on c.id = m.club_id

        where m.club_id = p_club_id

        and m.user_id = (select auth.uid())

        and m.status = 'active'

        and c.status in ('active', 'archived')

        and public.has_community_access(
            c.community_id
        )

    );

$$;


ALTER FUNCTION "public"."has_club_membership"("p_club_id" "uuid") OWNER TO "postgres";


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


CREATE OR REPLACE FUNCTION "public"."invite_to_club"("p_club_id" "uuid", "p_user_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

declare

    -- Identify the resident sending the invitation.

    v_inviter_id uuid := auth.uid();

    -- Store the selected club.

    v_club public.clubs%rowtype;

begin

    -- Require the inviter to be signed in.

    if v_inviter_id is null then

        raise exception 'You must be signed in.';

    end if;


    -- Find and lock the selected club.

    select *

    into v_club

    from public.clubs

    where id = p_club_id

    for update;


    -- Require an active club and verified leadership.

    if not found

        or v_club.status <> 'active'

        or not public.has_club_leadership(p_club_id)

    then

        raise exception 'Club is unavailable.';

    end if;


    -- Prevent residents from inviting themselves.

    if p_user_id is null

        or p_user_id = v_inviter_id

    then

        raise exception 'Select another resident.';

    end if;


    -- Confirm that the invited resident has
    -- valid residency in the same community.

    if not exists (

        select 1

        from public.residencies r

        join public.households h
            on h.id = r.household_id

        join public.units u
            on u.id = h.unit_id

        join public.communities c
            on c.id = u.community_id

        where r.user_id = p_user_id

        and c.id = v_club.community_id

        and r.verification_status = 'verified'

        and r.verified_at is not null

        and r.verified_at <= now()

        and r.moved_out_at is null

        and h.ended_at is null

        and h.started_at <= now()

        and u.is_active = true

        and c.is_active = true

        and public.get_effective_residency_expiration(
            r.id
        ) > now()

    ) then

        raise exception 'Resident is unavailable.';

    end if;


    -- Create an invitation for the resident.

    insert into public.club_memberships (

        club_id,

        user_id,

        role,

        status,

        invited_by

    )

    values (

        p_club_id,

        p_user_id,

        'member',

        'invited',

        v_inviter_id

    )


    -- Reuse an existing membership record
    -- without creating duplicate memberships.

    on conflict (club_id, user_id)

    do update set

        role = 'member',

        status = 'invited',

        invited_by = v_inviter_id,

        joined_at = null,

        left_at = null


    -- Do not overwrite active memberships
    -- or existing invitations.

    where public.club_memberships.status in (

        'pending',

        'declined',

        'left',

        'removed'

    );

end;

$$;


ALTER FUNCTION "public"."invite_to_club"("p_club_id" "uuid", "p_user_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."join_club"("p_club_id" "uuid") RETURNS "text"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

declare

    -- Identify the current resident.

    v_user_id uuid := auth.uid();

    -- Store the selected club.

    v_club public.clubs%rowtype;

    -- Store any existing membership.

    v_membership public.club_memberships%rowtype;

    -- Store the new membership status.

    v_status text;

begin

    -- Require the resident to be signed in.

    if v_user_id is null then

        raise exception 'You must be signed in.';

    end if;


    -- Find and lock the selected club.
    -- This prevents conflicting membership changes.

    select *

    into v_club

    from public.clubs

    where id = p_club_id

    for update;


    -- Require an active and discoverable club.

    if not found

        or v_club.status <> 'active'

        or not public.can_discover_club(p_club_id)

    then

        raise exception 'Club is unavailable.';

    end if;


    -- Find any existing membership record.

    select *

    into v_membership

    from public.club_memberships

    where club_id = p_club_id

    and user_id = v_user_id

    for update;


    -- Avoid creating duplicate memberships.

    if v_membership.status = 'active' then

        return 'active';

    end if;


    -- Avoid creating duplicate membership requests.

    if v_membership.status = 'pending' then

        return 'pending';

    end if;


    -- Prevent removed members from rejoining
    -- without a new invitation.

    if v_membership.status = 'removed' then

        raise exception 'A new invitation is required.';

    end if;


    -- Determine how the resident can join.

    if v_membership.status = 'invited' then

        -- Accept an existing invitation.

        v_status := 'active';

    elsif v_club.visibility = 'public' then

        -- Public clubs allow immediate membership.

        v_status := 'active';

    elsif v_club.visibility = 'private' then

        -- Private clubs require leader approval.

        v_status := 'pending';

    else

        -- Hidden clubs require an invitation.

        raise exception 'Club is unavailable.';

    end if;


    -- Create or update the resident's membership.

    insert into public.club_memberships (

        club_id,

        user_id,

        role,

        status,

        joined_at,

        left_at

    )

    values (

        p_club_id,

        v_user_id,

        'member',

        v_status,

        case

            when v_status = 'active' then now()

            else null

        end,

        null

    )

    on conflict (club_id, user_id)

    do update set

        role = 'member',

        status = excluded.status,

        joined_at = excluded.joined_at,

        left_at = null;


    -- Return the resident's membership status.

    return v_status;

end;

$$;


ALTER FUNCTION "public"."join_club"("p_club_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."leave_club"("p_club_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

declare

    -- Identify the current resident.

    v_user_id uuid := auth.uid();

begin

    -- Require the resident to be signed in.

    if v_user_id is null then

        raise exception 'You must be signed in.';

    end if;


    -- Lock the club to prevent conflicting
    -- membership and leadership changes.

    perform 1

    from public.clubs

    where id = p_club_id

    for update;


    -- Update only the resident's own membership.

    update public.club_memberships

    set

        -- Decline invitations or leave the club.

        status = case

            when status = 'invited'
                then 'declined'

            else 'left'

        end,


        -- Relinquish any leadership privileges.

        role = 'member',


        -- Record when the resident left.

        left_at = now()


    where club_id = p_club_id

    and user_id = v_user_id

    and status in (

        'active',

        'pending',

        'invited'

    );


    -- Prevent unauthorized membership changes.

    if not found then

        raise exception 'Membership is unavailable.';

    end if;

end;

$$;


ALTER FUNCTION "public"."leave_club"("p_club_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."process_club_lifecycle"() RETURNS TABLE("checked_count" integer, "archived_count" integer, "abandonment_started_count" integer, "abandonment_cleared_count" integer, "deleted_count" integer, "failed_count" integer)
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

declare

    v_club_id uuid;

    v_club public.clubs%rowtype;

    v_has_verified_members boolean;

begin

    -- Initialize the processing counters.

    checked_count := 0;

    archived_count := 0;

    abandonment_started_count := 0;

    abandonment_cleared_count := 0;

    deleted_count := 0;

    failed_count := 0;


    -- Process active and archived clubs.
    -- Moderation-related removals are excluded.

    for v_club_id in

        select c.id

        from public.clubs c

        where c.status in ('active', 'archived')

        order by c.id

    loop

        checked_count := checked_count + 1;

        begin

            -- Lock the club before making changes.

            select *

            into v_club

            from public.clubs

            where id = v_club_id

            for update skip locked;


            -- Skip unavailable or busy clubs.

            if not found

                or v_club.status not in (
                    'active', 'archived'
                )

            then

                continue;

            end if;


            -- Check whether any active club member
            -- still has verified community residency.

            select exists (

                select 1

                from public.club_memberships m

                where m.club_id = v_club.id

                and m.status = 'active'

                and public.user_has_community_access(

                    m.user_id,

                    v_club.community_id

                )

            )

            into v_has_verified_members;


            -- ==================================
            -- 2. HANDLE ABANDONMENT
            -- ==================================

            -- Public clubs are preserved.
            -- Clubs with verified members are
            -- no longer considered abandoned.

            if v_club.visibility = 'public'

                or v_has_verified_members

            then

                if v_club.abandoned_at is not null then

                    update public.clubs

                    set abandoned_at = null

                    where id = v_club.id;

                    abandonment_cleared_count :=
                        abandonment_cleared_count + 1;

                end if;


            -- Private and hidden clubs without
            -- verified members enter a grace period.

            elsif v_club.abandoned_at is null then

                update public.clubs

                set abandoned_at = now()

                where id = v_club.id;

                abandonment_started_count :=
                    abandonment_started_count + 1;


            -- Delete private or hidden clubs after
            -- the 30-day abandonment period.

            elsif v_club.abandoned_at
                <= now() - interval '30 days'

            then

                delete from public.clubs

                where id = v_club.id;

                deleted_count := deleted_count + 1;


                -- Skip further processing because
                -- the club no longer exists.

                continue;

            end if;


            -- ==================================
            -- 3. HANDLE INACTIVITY
            -- ==================================

            -- Archive clubs after six calendar months
            -- without a new post or event.

            if v_club.status = 'active'

                and v_club.last_activity_at
                    <= now() - interval '6 months'

            then

                update public.clubs

                set

                    status = 'archived',

                    archived_at = now()

                where id = v_club.id;

                archived_count := archived_count + 1;

            end if;


        -- Continue processing other clubs
        -- if an individual club fails.

        exception when others then

            failed_count := failed_count + 1;

            raise warning

                'Club lifecycle processing failed for %: %',

                v_club_id,

                sqlerrm;

        end;

    end loop;


    -- Return the processing results.

    return next;

end;

$$;


ALTER FUNCTION "public"."process_club_lifecycle"() OWNER TO "postgres";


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


CREATE OR REPLACE FUNCTION "public"."publish_club_post"("p_club_id" "uuid", "p_title" "text", "p_body" "text") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

declare

    -- Identify the current resident.

    v_user_id uuid := auth.uid();


    -- Store the newly created post ID.

    v_post_id uuid;

begin

    -- Require the resident to be signed in.

    if v_user_id is null then

        raise exception 'You must be signed in.';

    end if;


    -- Lock the club to prevent publishing
    -- during archiving or deletion.

    perform 1

    from public.clubs

    where id = p_club_id

    for update;


    -- Require an active club and verified membership.

    if not found

        or not public.has_club_access(p_club_id)

    then

        raise exception 'Club is unavailable.';

    end if;


    -- Validate the optional post title.

    if p_title is not null

        and char_length(trim(p_title)) > 150

    then

        raise exception 'Post titles cannot exceed 150 characters.';

    end if;


    -- Require valid post content.

    if p_body is null

        or char_length(trim(p_body))
            not between 1 and 5000

    then

        raise exception 'Enter a post between 1 and 5000 characters.';

    end if;


    -- Create the new discussion post.

    insert into public.club_posts (

        club_id,

        author_id,

        title,

        body

    )

    values (

        p_club_id,

        v_user_id,

        nullif(trim(p_title), ''),

        trim(p_body)

    )

    returning id into v_post_id;


    -- Restart the six-month inactivity clock.
    -- Clear abandonment because a verified
    -- member is actively participating.

    update public.clubs

    set

        last_activity_at = now(),

        abandoned_at = null

    where id = p_club_id;


    -- Return the newly created post ID.

    return v_post_id;

end;

$$;


ALTER FUNCTION "public"."publish_club_post"("p_club_id" "uuid", "p_title" "text", "p_body" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."publish_post"("p_community_id" "uuid", "p_category" "text", "p_title" "text", "p_body" "text", "p_image_paths" "text"[] DEFAULT ARRAY[]::"text"[]) RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

declare

    v_user_id uuid;

    v_post_id uuid;

    v_image_path text;

    v_image_order integer := 0;

    v_body text;

    v_title text;

begin

    -- Identify the signed-in resident.

    v_user_id := auth.uid();

    if v_user_id is null then

        raise exception 'You must be signed in.';

    end if;


    -- Confirm verified access to the selected community.

    if not public.has_community_access(p_community_id)
    then

        raise exception 'You cannot post in this community.';

    end if;


    -- Remove unnecessary spaces.
    -- Treat empty text fields as null.

    v_body := nullif(trim(p_body), '');

    v_title := nullif(trim(p_title), '');


    -- Require text or at least one photo.

    if v_body is null

        and coalesce(cardinality(p_image_paths), 0) = 0

    then

        raise exception 'Add some text or a photo.';

    end if;


    -- Limit each post to five photos.

    if coalesce(cardinality(p_image_paths), 0) > 5 then

        raise exception 'You can attach up to five photos.';

    end if;


    -- Create the community post.

    insert into public.posts (

        community_id,

        author_id,

        category,

        title,

        body

    )

    values (

        p_community_id,

        v_user_id,

        p_category,

        v_title,

        v_body

    )

    returning id into v_post_id;


    -- Process each attached photo.

    foreach v_image_path in array
        coalesce(p_image_paths, array[]::text[])

    loop

        -- Confirm the photo belongs to this resident
        -- and exists in the correct storage bucket.

        if v_image_path is null or not exists (

            select 1

            from storage.objects o

            where o.bucket_id = 'post-images'

            and o.name = v_image_path

            and (storage.foldername(o.name))[1]
                = v_user_id::text

            and o.owner_id = v_user_id::text

        ) then

            raise exception 'An attached photo is unavailable.';

        end if;


        -- Assign the photo's display position.

        v_image_order := v_image_order + 1;


        -- Attach the photo to the new post.

        insert into public.post_images (

            post_id,

            storage_path,

            display_order

        )

        values (

            v_post_id,

            v_image_path,

            v_image_order

        );

    end loop;


    -- Return the ID of the newly published post.

    return v_post_id;

end;

$$;


ALTER FUNCTION "public"."publish_post"("p_community_id" "uuid", "p_category" "text", "p_title" "text", "p_body" "text", "p_image_paths" "text"[]) OWNER TO "postgres";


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


CREATE OR REPLACE FUNCTION "public"."restore_club"("p_club_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

declare

    -- Store the selected club.

    v_club public.clubs%rowtype;

begin

    -- Require the resident to be signed in.

    if auth.uid() is null then

        raise exception 'You must be signed in.';

    end if;


    -- Find and lock the selected club.

    select *

    into v_club

    from public.clubs

    where id = p_club_id

    for update;


    -- Only archived clubs can be restored.
    -- Removed clubs cannot be restored by residents.

    if not found

        or v_club.status <> 'archived'

    then

        raise exception 'Archived club is unavailable.';

    end if;


    -- Require verified club leadership.

    if not public.has_club_leadership(p_club_id) then

        raise exception 'Club leadership is required.';

    end if;


    -- Reactivate the club and restart
    -- its six-month inactivity clock.

    update public.clubs

    set

        status = 'active',

        archived_at = null,

        abandoned_at = null,

        last_activity_at = now()

    where id = p_club_id;

end;

$$;


ALTER FUNCTION "public"."restore_club"("p_club_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."review_club_membership"("p_club_id" "uuid", "p_user_id" "uuid", "p_approve" boolean) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

declare

    -- Store the selected club.

    v_club public.clubs%rowtype;

begin

    -- Require the reviewer to be signed in.

    if auth.uid() is null then

        raise exception 'You must be signed in.';

    end if;


    -- Require an approval or decline decision.

    if p_approve is null then

        raise exception 'Select approve or decline.';

    end if;


    -- Find and lock the selected club.

    select *

    into v_club

    from public.clubs

    where id = p_club_id

    for update;


    -- Require an active private club
    -- and verified club leadership.

    if not found

        or v_club.status <> 'active'

        or v_club.visibility <> 'private'

        or not public.has_club_leadership(p_club_id)

    then

        raise exception 'Club is unavailable.';

    end if;


    -- When approving a request, confirm that
    -- the applicant still has valid residency.

    if p_approve and not exists (

        select 1

        from public.residencies r

        join public.households h
            on h.id = r.household_id

        join public.units u
            on u.id = h.unit_id

        join public.communities c
            on c.id = u.community_id

        where r.user_id = p_user_id

        and c.id = v_club.community_id

        and r.verification_status = 'verified'

        and r.verified_at is not null

        and r.verified_at <= now()

        and r.moved_out_at is null

        and h.ended_at is null

        and h.started_at <= now()

        and u.is_active = true

        and c.is_active = true

        and public.get_effective_residency_expiration(
            r.id
        ) > now()

    ) then

        raise exception 'The applicant no longer has verified residency.';

    end if;


    -- Approve or decline the pending request.

    update public.club_memberships

    set

        status = case

            when p_approve then 'active'

            else 'declined'

        end,

        role = 'member',

        joined_at = case

            when p_approve then now()

            else null

        end,

        left_at = null


    -- Only change the selected pending request.

    where club_id = p_club_id

    and user_id = p_user_id

    and status = 'pending';


    -- Prevent changes to existing active memberships.

    if not found then

        raise exception 'Membership request is unavailable.';

    end if;

end;

$$;


ALTER FUNCTION "public"."review_club_membership"("p_club_id" "uuid", "p_user_id" "uuid", "p_approve" boolean) OWNER TO "postgres";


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


CREATE OR REPLACE FUNCTION "public"."search_club_invite_candidates"("p_club_id" "uuid", "p_search" "text") RETURNS TABLE("user_id" "uuid", "display_name" "text", "avatar_url" "text")
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

declare

    -- Store the club's community ID.

    v_community_id uuid;


    -- Store the cleaned search text.

    v_search text := trim(p_search);

begin

    -- Require the resident to be signed in.

    if auth.uid() is null then

        raise exception 'You must be signed in.';

    end if;


    -- Require verified club leadership.

    if not public.has_club_leadership(p_club_id) then

        raise exception 'Club leadership is required.';

    end if;


    -- Identify the club's community.
    -- Only active clubs can send invitations.

    select c.community_id

    into v_community_id

    from public.clubs c

    where c.id = p_club_id

    and c.status = 'active';


    if not found then

        raise exception 'Club is unavailable.';

    end if;


    -- Require at least two search characters.
    -- Prevent unrestricted resident listings.

    if v_search is null

        or char_length(v_search) not between 2 and 80

    then

        return;

    end if;


    -- Retrieve eligible residents.

    return query

    select

        p.id,

        coalesce(

            nullif(trim(p.display_name), ''),

            p.first_name || ' ' ||
                left(p.last_name, 1) || '.'

        ),

        p.avatar_url

    from public.profiles p


    -- Exclude the resident performing the search.

    where p.id <> auth.uid()


    -- Only include verified residents
    -- from the same apartment community.

    and public.user_has_community_access(

        p.id,

        v_community_id

    )


    -- Search only publicly displayed names.
    -- Treat search characters as literal text.

    and strpos(

        lower(

            coalesce(

                nullif(trim(p.display_name), ''),

                p.first_name || ' ' ||
                    left(p.last_name, 1) || '.'

            )

        ),

        lower(v_search)

    ) > 0


    -- Exclude existing active members,
    -- pending applicants, and outstanding invitations.

    and not exists (

        select 1

        from public.club_memberships m

        where m.club_id = p_club_id

        and m.user_id = p.id

        and m.status in (

            'active',

            'pending',

            'invited'

        )

    )


    -- Sort results alphabetically.

    order by

        lower(

            coalesce(

                nullif(trim(p.display_name), ''),

                p.first_name || ' ' ||
                    left(p.last_name, 1) || '.'

            )

        ),

        p.id


    -- Limit the number of returned residents.

    limit 20;

end;

$$;


ALTER FUNCTION "public"."search_club_invite_candidates"("p_club_id" "uuid", "p_search" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."set_club_co_creator"("p_club_id" "uuid", "p_user_id" "uuid", "p_promote" boolean) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

declare

    -- Identify the current resident.

    v_user_id uuid := auth.uid();

    -- Store the selected club.

    v_club public.clubs%rowtype;

begin

    -- Require the resident to be signed in.

    if v_user_id is null then

        raise exception 'You must be signed in.';

    end if;


    -- Require a promotion or demotion decision.

    if p_promote is null then

        raise exception 'Select a valid leadership action.';

    end if;


    -- Prevent creators from changing their own role.

    if p_user_id is null or p_user_id = v_user_id then

        raise exception 'Select another club member.';

    end if;


    -- Find and lock the selected club.

    select *

    into v_club

    from public.clubs

    where id = p_club_id

    for update;


    -- Require an active club.

    if not found

        or v_club.status <> 'active'

    then

        raise exception 'Club is unavailable.';

    end if;


    -- Require verified club membership.

    if not public.has_club_access(p_club_id) then

        raise exception 'Club is unavailable.';

    end if;


    -- Only the current creator can appoint
    -- or demote co-creators.

    if not exists (

        select 1

        from public.club_memberships

        where club_id = p_club_id

        and user_id = v_user_id

        and role = 'creator'

        and status = 'active'

    ) then

        raise exception 'Only the club creator can manage co-creators.';

    end if;


    -- Before promoting a member, confirm
    -- that their residency is still verified.

    if p_promote and not exists (

        select 1

        from public.residencies r

        join public.households h
            on h.id = r.household_id

        join public.units u
            on u.id = h.unit_id

        join public.communities c
            on c.id = u.community_id

        where r.user_id = p_user_id

        and c.id = v_club.community_id

        and r.verification_status = 'verified'

        and r.verified_at is not null

        and r.verified_at <= now()

        and r.moved_out_at is null

        and h.ended_at is null

        and h.started_at <= now()

        and u.is_active = true

        and c.is_active = true

        and public.get_effective_residency_expiration(
            r.id
        ) > now()

    ) then

        raise exception 'The member must have verified residency.';

    end if;


    -- Promote or demote the selected member.

    update public.club_memberships

    set role = case

        when p_promote then 'co_creator'

        else 'member'

    end

    where club_id = p_club_id

    and user_id = p_user_id

    and status = 'active'

    and role = case

        when p_promote then 'member'

        else 'co_creator'

    end;


    -- Prevent changes to ineligible memberships.

    if not found then

        raise exception 'Member is unavailable for this leadership change.';

    end if;

end;

$$;


ALTER FUNCTION "public"."set_club_co_creator"("p_club_id" "uuid", "p_user_id" "uuid", "p_promote" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."set_club_post_reaction"("p_post_id" "uuid", "p_reaction_type" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

declare

    v_club_id uuid;

begin

    -- Require the resident to be signed in.

    if auth.uid() is null then

        raise exception 'You must be signed in.';

    end if;


    -- Validate the selected reaction.
    -- Null means remove the existing reaction.

    if p_reaction_type is not null

        and p_reaction_type not in ('like', 'dislike')

    then

        raise exception 'Invalid reaction.';

    end if;


    -- Identify the club associated with the post.

    select cp.club_id

    into v_club_id

    from public.club_posts cp

    where cp.id = p_post_id

    and cp.deleted_at is null;


    if not found then

        raise exception 'Post is unavailable.';

    end if;


    -- Lock the club before changing reactions.

    perform 1

    from public.clubs

    where id = v_club_id

    for update;


    -- Require active club membership.

    if not found

        or not public.has_club_access(v_club_id)

    then

        raise exception 'Club is unavailable.';

    end if;


    -- Confirm the post is still available.

    perform 1

    from public.club_posts

    where id = p_post_id

    and deleted_at is null

    for update;


    if not found then

        raise exception 'Post is unavailable.';

    end if;


    -- Remove the resident's reaction.

    if p_reaction_type is null then

        delete from public.club_post_reactions

        where post_id = p_post_id

        and user_id = auth.uid();

        return;

    end if;


    -- Create or replace the resident's reaction.

    insert into public.club_post_reactions (

        post_id,

        user_id,

        reaction_type

    )

    values (

        p_post_id,

        auth.uid(),

        p_reaction_type

    )

    on conflict (post_id, user_id)

    do update set

        reaction_type = excluded.reaction_type;


    -- Reactions do not reset the inactivity clock.

end;

$$;


ALTER FUNCTION "public"."set_club_post_reaction"("p_post_id" "uuid", "p_reaction_type" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."set_post_reaction"("p_post_id" "uuid", "p_reaction_type" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

declare

    v_user_id uuid;

    v_community_id uuid;

begin

    -- Identify the signed-in resident.

    v_user_id := auth.uid();

    if v_user_id is null then

        raise exception 'You must be signed in.';

    end if;


    -- Only accept a like, dislike, or null.
    -- Null means remove the existing reaction.

    if p_reaction_type is not null
        and p_reaction_type not in ('like', 'dislike')
    then

        raise exception 'Invalid reaction type.';

    end if;


    -- Find the active post and lock it while
    -- processing the reaction.

    select community_id

    into v_community_id

    from public.posts

    where id = p_post_id

    and deleted_at is null

    for update;


    -- Prevent reactions to unavailable posts.

    if not found then

        raise exception 'Post is unavailable.';

    end if;


    -- Confirm the resident belongs to this community.

    if not public.has_community_access(v_community_id)
    then

        raise exception 'You cannot access this post.';

    end if;


    -- Remove the resident's existing reaction.

    if p_reaction_type is null then

        delete from public.post_reactions

        where post_id = p_post_id

        and user_id = v_user_id;


    -- Otherwise, create or change their reaction.

    else

        insert into public.post_reactions (

            post_id,

            user_id,

            reaction_type

        )

        values (

            p_post_id,

            v_user_id,

            p_reaction_type

        )

        on conflict (post_id, user_id)

        do update set

            reaction_type = excluded.reaction_type;

    end if;

end;

$$;


ALTER FUNCTION "public"."set_post_reaction"("p_post_id" "uuid", "p_reaction_type" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."set_post_removal_vote"("p_post_id" "uuid", "p_vote" boolean) RETURNS boolean
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

declare

    v_user_id uuid;

    v_community_id uuid;

    v_author_id uuid;

    v_vote_count integer;

begin

    -- Identify the signed-in resident.

    v_user_id := auth.uid();

    if v_user_id is null then

        raise exception 'You must be signed in.';

    end if;


    -- Require a valid voting action.

    if p_vote is null then

        raise exception 'Invalid voting action.';

    end if;


    -- Find and lock the active post.
    -- This prevents simultaneous votes from
    -- interfering with the removal threshold.

    select community_id, author_id

    into v_community_id, v_author_id

    from public.posts

    where id = p_post_id

    and deleted_at is null

    for update;


    -- Prevent voting on unavailable posts.

    if not found then

        raise exception 'Post is unavailable.';

    end if;


    -- Confirm the resident belongs to this community.

    if not public.has_community_access(v_community_id)
    then

        raise exception 'You cannot access this post.';

    end if;


    -- Authors can delete their own posts directly
    -- instead of voting to remove them.

    if v_author_id = v_user_id then

        raise exception 'You cannot vote to remove your own post.';

    end if;


    -- Submit a removal vote.

    if p_vote = true then

        insert into public.post_removal_votes (

            post_id,

            user_id

        )

        values (

            p_post_id,

            v_user_id

        )

        on conflict (post_id, user_id)

        do nothing;

    else

        -- Withdraw an existing removal vote.

        delete from public.post_removal_votes

        where post_id = p_post_id

        and user_id = v_user_id;

        return false;

    end if;


    -- Count unique voters who still have
    -- verified access to this community.

    select count(distinct votes.user_id)

    into v_vote_count

    from public.post_removal_votes votes

    where votes.post_id = p_post_id

    and exists (

        select 1

        from public.residencies r

        join public.households h
            on h.id = r.household_id

        join public.units u
            on u.id = h.unit_id

        where r.user_id = votes.user_id

        and u.community_id = v_community_id

        and public.get_effective_residency_expiration(r.id)
            > now()

    );


    -- Automatically hide the post when
    -- it reaches 10 eligible removal votes.

    if v_vote_count >= 10 then

        update public.posts

        set

            deleted_at = now(),

            deletion_reason = 'community_vote'

        where id = p_post_id;

        return true;

    end if;


    -- The post remains visible.

    return false;

end;

$$;


ALTER FUNCTION "public"."set_post_removal_vote"("p_post_id" "uuid", "p_vote" boolean) OWNER TO "postgres";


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


CREATE OR REPLACE FUNCTION "public"."user_has_community_access"("p_user_id" "uuid", "p_community_id" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$

    select exists (

        select 1

        from public.residencies r

        join public.households h
            on h.id = r.household_id

        join public.units u
            on u.id = h.unit_id

        join public.communities c
            on c.id = u.community_id

        where r.user_id = p_user_id

        and c.id = p_community_id

        and r.verification_status = 'verified'

        and r.verified_at is not null

        and r.verified_at <= now()

        and r.moved_out_at is null

        and h.ended_at is null

        and h.started_at <= now()

        and u.is_active = true

        and c.is_active = true

        and public.get_effective_residency_expiration(
            r.id
        ) > now()

    );

$$;


ALTER FUNCTION "public"."user_has_community_access"("p_user_id" "uuid", "p_community_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."validate_comment_reply"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$

begin

    -- Direct comments do not need a parent comment.

    if new.parent_comment_id is null then

        return new;

    end if;


    -- Confirm the parent comment exists,
    -- belongs to the same post, and is not deleted.

    if not exists (

        select 1

        from public.post_comments c

        where c.id = new.parent_comment_id

        and c.post_id = new.post_id

        and c.deleted_at is null

    ) then

        raise exception 'This comment is unavailable.';

    end if;


    return new;

end;

$$;


ALTER FUNCTION "public"."validate_comment_reply"() OWNER TO "postgres";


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


CREATE TABLE IF NOT EXISTS "public"."club_events" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "club_id" "uuid" NOT NULL,
    "created_by" "uuid" NOT NULL,
    "title" "text" NOT NULL,
    "description" "text",
    "location" "text",
    "starts_at" timestamp with time zone NOT NULL,
    "ends_at" timestamp with time zone,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "cancelled_at" timestamp with time zone,
    CONSTRAINT "valid_club_event_dates" CHECK ((("ends_at" IS NULL) OR ("ends_at" > "starts_at"))),
    CONSTRAINT "valid_club_event_description" CHECK ((("description" IS NULL) OR ("char_length"("description") <= 5000))),
    CONSTRAINT "valid_club_event_location" CHECK ((("location" IS NULL) OR ("char_length"("location") <= 300))),
    CONSTRAINT "valid_club_event_title" CHECK ((("char_length"(TRIM(BOTH FROM "title")) >= 1) AND ("char_length"(TRIM(BOTH FROM "title")) <= 150)))
);


ALTER TABLE "public"."club_events" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."club_memberships" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "club_id" "uuid" NOT NULL,
    "user_id" "uuid" NOT NULL,
    "role" "text" DEFAULT 'member'::"text" NOT NULL,
    "status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "joined_at" timestamp with time zone,
    "left_at" timestamp with time zone,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "invited_by" "uuid",
    CONSTRAINT "active_club_membership_has_join_date" CHECK ((("status" <> 'active'::"text") OR (("joined_at" IS NOT NULL) AND ("left_at" IS NULL)))),
    CONSTRAINT "valid_club_member_role" CHECK (("role" = ANY (ARRAY['creator'::"text", 'co_creator'::"text", 'member'::"text"]))),
    CONSTRAINT "valid_club_membership_status" CHECK (("status" = ANY (ARRAY['pending'::"text", 'invited'::"text", 'active'::"text", 'declined'::"text", 'left'::"text", 'removed'::"text"])))
);


ALTER TABLE "public"."club_memberships" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."club_post_comments" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "post_id" "uuid" NOT NULL,
    "author_id" "uuid" DEFAULT "auth"."uid"() NOT NULL,
    "parent_comment_id" "uuid",
    "body" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "deleted_at" timestamp with time zone,
    CONSTRAINT "club_comment_not_own_parent" CHECK (("parent_comment_id" <> "id")),
    CONSTRAINT "valid_club_comment_body" CHECK ((("char_length"(TRIM(BOTH FROM "body")) >= 1) AND ("char_length"(TRIM(BOTH FROM "body")) <= 2000)))
);


ALTER TABLE "public"."club_post_comments" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."club_post_reactions" (
    "post_id" "uuid" NOT NULL,
    "user_id" "uuid" NOT NULL,
    "reaction_type" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "valid_club_post_reaction" CHECK (("reaction_type" = ANY (ARRAY['like'::"text", 'dislike'::"text"])))
);


ALTER TABLE "public"."club_post_reactions" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."club_posts" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "club_id" "uuid" NOT NULL,
    "author_id" "uuid" DEFAULT "auth"."uid"() NOT NULL,
    "title" "text",
    "body" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "deleted_at" timestamp with time zone,
    "deletion_reason" "text",
    CONSTRAINT "valid_club_post_body" CHECK ((("char_length"(TRIM(BOTH FROM "body")) >= 1) AND ("char_length"(TRIM(BOTH FROM "body")) <= 5000))),
    CONSTRAINT "valid_club_post_deletion" CHECK (((("deleted_at" IS NULL) AND ("deletion_reason" IS NULL)) OR (("deleted_at" IS NOT NULL) AND ("deletion_reason" IS NOT NULL) AND ("deletion_reason" = ANY (ARRAY['author_deleted'::"text", 'leader_removed'::"text", 'admin_removed'::"text"]))))),
    CONSTRAINT "valid_club_post_title" CHECK ((("title" IS NULL) OR (("char_length"(TRIM(BOTH FROM "title")) >= 1) AND ("char_length"(TRIM(BOTH FROM "title")) <= 150))))
);


ALTER TABLE "public"."club_posts" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."clubs" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "community_id" "uuid" NOT NULL,
    "created_by" "uuid" NOT NULL,
    "name" "text" NOT NULL,
    "description" "text",
    "cover_image_path" "text",
    "visibility" "text" DEFAULT 'public'::"text" NOT NULL,
    "status" "text" DEFAULT 'active'::"text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "last_activity_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "archived_at" timestamp with time zone,
    "abandoned_at" timestamp with time zone,
    CONSTRAINT "valid_club_description" CHECK ((("description" IS NULL) OR ("char_length"("description") <= 2000))),
    CONSTRAINT "valid_club_name" CHECK ((("char_length"(TRIM(BOTH FROM "name")) >= 1) AND ("char_length"(TRIM(BOTH FROM "name")) <= 100))),
    CONSTRAINT "valid_club_status" CHECK (("status" = ANY (ARRAY['active'::"text", 'archived'::"text", 'removed'::"text"]))),
    CONSTRAINT "valid_club_visibility" CHECK (("visibility" = ANY (ARRAY['public'::"text", 'private'::"text", 'hidden'::"text"])))
);


ALTER TABLE "public"."clubs" OWNER TO "postgres";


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


CREATE TABLE IF NOT EXISTS "public"."post_comments" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "post_id" "uuid" NOT NULL,
    "author_id" "uuid" DEFAULT "auth"."uid"() NOT NULL,
    "parent_comment_id" "uuid",
    "body" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "deleted_at" timestamp with time zone,
    CONSTRAINT "prevent_self_reply" CHECK ((("parent_comment_id" IS NULL) OR ("parent_comment_id" <> "id"))),
    CONSTRAINT "valid_comment_body" CHECK ((("char_length"(TRIM(BOTH FROM "body")) >= 1) AND ("char_length"(TRIM(BOTH FROM "body")) <= 2000)))
);


ALTER TABLE "public"."post_comments" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."post_images" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "post_id" "uuid" NOT NULL,
    "storage_path" "text" NOT NULL,
    "display_order" integer NOT NULL,
    "alt_text" "text",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "valid_image_alt_text" CHECK ((("alt_text" IS NULL) OR ("char_length"("alt_text") <= 500))),
    CONSTRAINT "valid_image_position" CHECK ((("display_order" >= 1) AND ("display_order" <= 5)))
);


ALTER TABLE "public"."post_images" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."post_reactions" (
    "post_id" "uuid" NOT NULL,
    "user_id" "uuid" DEFAULT "auth"."uid"() NOT NULL,
    "reaction_type" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "valid_post_reaction" CHECK (("reaction_type" = ANY (ARRAY['like'::"text", 'dislike'::"text"])))
);


ALTER TABLE "public"."post_reactions" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."post_removal_votes" (
    "post_id" "uuid" NOT NULL,
    "user_id" "uuid" DEFAULT "auth"."uid"() NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."post_removal_votes" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."posts" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "community_id" "uuid" NOT NULL,
    "author_id" "uuid" DEFAULT "auth"."uid"() NOT NULL,
    "category" "text" DEFAULT 'general'::"text" NOT NULL,
    "title" "text",
    "body" "text",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "deleted_at" timestamp with time zone,
    "deletion_reason" "text",
    CONSTRAINT "valid_post_body" CHECK ((("body" IS NULL) OR (("char_length"(TRIM(BOTH FROM "body")) >= 1) AND ("char_length"(TRIM(BOTH FROM "body")) <= 5000)))),
    CONSTRAINT "valid_post_category" CHECK (("category" = ANY (ARRAY['general'::"text", 'question'::"text", 'event'::"text", 'recommendation'::"text"]))),
    CONSTRAINT "valid_post_deletion" CHECK (((("deleted_at" IS NULL) AND ("deletion_reason" IS NULL)) OR (("deleted_at" IS NOT NULL) AND ("deletion_reason" IS NOT NULL) AND ("deletion_reason" = ANY (ARRAY['author_deleted'::"text", 'community_vote'::"text", 'admin_removed'::"text"]))))),
    CONSTRAINT "valid_post_title" CHECK ((("title" IS NULL) OR (("char_length"(TRIM(BOTH FROM "title")) >= 1) AND ("char_length"(TRIM(BOTH FROM "title")) <= 150))))
);


ALTER TABLE "public"."posts" OWNER TO "postgres";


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


ALTER TABLE ONLY "public"."club_events"
    ADD CONSTRAINT "club_events_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."club_memberships"
    ADD CONSTRAINT "club_memberships_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."club_post_comments"
    ADD CONSTRAINT "club_post_comments_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."club_post_reactions"
    ADD CONSTRAINT "club_post_reactions_pkey" PRIMARY KEY ("post_id", "user_id");



ALTER TABLE ONLY "public"."club_posts"
    ADD CONSTRAINT "club_posts_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."clubs"
    ADD CONSTRAINT "clubs_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."communities"
    ADD CONSTRAINT "communities_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."households"
    ADD CONSTRAINT "households_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."residency_upcoming_leases"
    ADD CONSTRAINT "one_upcoming_lease_per_residency" UNIQUE ("residency_id");



ALTER TABLE ONLY "public"."post_comments"
    ADD CONSTRAINT "post_comments_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."post_images"
    ADD CONSTRAINT "post_images_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."post_images"
    ADD CONSTRAINT "post_images_storage_path_key" UNIQUE ("storage_path");



ALTER TABLE ONLY "public"."post_reactions"
    ADD CONSTRAINT "post_reactions_pkey" PRIMARY KEY ("post_id", "user_id");



ALTER TABLE ONLY "public"."post_removal_votes"
    ADD CONSTRAINT "post_removal_votes_pkey" PRIMARY KEY ("post_id", "user_id");



ALTER TABLE ONLY "public"."posts"
    ADD CONSTRAINT "posts_pkey" PRIMARY KEY ("id");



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



ALTER TABLE ONLY "public"."club_memberships"
    ADD CONSTRAINT "unique_club_membership" UNIQUE ("club_id", "user_id");



ALTER TABLE ONLY "public"."club_post_comments"
    ADD CONSTRAINT "unique_club_post_comment" UNIQUE ("post_id", "id");



ALTER TABLE ONLY "public"."post_comments"
    ADD CONSTRAINT "unique_comment_per_post" UNIQUE ("post_id", "id");



ALTER TABLE ONLY "public"."post_images"
    ADD CONSTRAINT "unique_post_image_position" UNIQUE ("post_id", "display_order");



ALTER TABLE ONLY "public"."units"
    ADD CONSTRAINT "units_community_id_unit_number_key" UNIQUE ("community_id", "unit_number");



ALTER TABLE ONLY "public"."units"
    ADD CONSTRAINT "units_pkey" PRIMARY KEY ("id");



CREATE INDEX "club_events_date_idx" ON "public"."club_events" USING "btree" ("club_id", "starts_at");



CREATE INDEX "club_memberships_club_status_idx" ON "public"."club_memberships" USING "btree" ("club_id", "status");



CREATE INDEX "club_memberships_leadership_idx" ON "public"."club_memberships" USING "btree" ("club_id", "role") WHERE ("status" = 'active'::"text");



CREATE INDEX "club_memberships_user_status_idx" ON "public"."club_memberships" USING "btree" ("user_id", "status");



CREATE INDEX "club_post_comments_author_idx" ON "public"."club_post_comments" USING "btree" ("author_id");



CREATE INDEX "club_post_comments_idx" ON "public"."club_post_comments" USING "btree" ("post_id", "parent_comment_id", "created_at");



CREATE INDEX "club_post_reactions_count_idx" ON "public"."club_post_reactions" USING "btree" ("post_id", "reaction_type");



CREATE INDEX "club_posts_author_idx" ON "public"."club_posts" USING "btree" ("author_id");



CREATE INDEX "club_posts_feed_idx" ON "public"."club_posts" USING "btree" ("club_id", "created_at" DESC, "id" DESC) WHERE ("deleted_at" IS NULL);



CREATE INDEX "clubs_abandonment_idx" ON "public"."clubs" USING "btree" ("abandoned_at") WHERE ("abandoned_at" IS NOT NULL);



CREATE INDEX "clubs_community_status_idx" ON "public"."clubs" USING "btree" ("community_id", "status", "visibility");



CREATE INDEX "clubs_inactivity_idx" ON "public"."clubs" USING "btree" ("last_activity_at") WHERE ("status" = 'active'::"text");



CREATE UNIQUE INDEX "one_active_household_per_unit" ON "public"."households" USING "btree" ("unit_id") WHERE ("ended_at" IS NULL);



CREATE UNIQUE INDEX "one_open_residency_per_household" ON "public"."residencies" USING "btree" ("user_id", "household_id") WHERE (("moved_out_at" IS NULL) AND ("verification_status" = ANY (ARRAY['pending'::"text", 'verified'::"text"])));



CREATE UNIQUE INDEX "one_pending_request_per_user" ON "public"."residency_requests" USING "btree" ("user_id") WHERE ("status" = 'pending'::"text");



CREATE INDEX "post_comments_author_idx" ON "public"."post_comments" USING "btree" ("author_id");



CREATE INDEX "post_comments_thread_idx" ON "public"."post_comments" USING "btree" ("post_id", "parent_comment_id", "created_at");



CREATE INDEX "post_reactions_count_idx" ON "public"."post_reactions" USING "btree" ("post_id", "reaction_type");



CREATE INDEX "posts_author_idx" ON "public"."posts" USING "btree" ("author_id");



CREATE INDEX "posts_community_category_idx" ON "public"."posts" USING "btree" ("community_id", "category", "created_at" DESC) WHERE ("deleted_at" IS NULL);



CREATE INDEX "posts_community_feed_idx" ON "public"."posts" USING "btree" ("community_id", "created_at" DESC, "id" DESC) WHERE ("deleted_at" IS NULL);



CREATE INDEX "residency_renewals_history_idx" ON "public"."residency_renewals" USING "btree" ("residency_id", "confirmed_at" DESC);



CREATE UNIQUE INDEX "unique_normalized_unit_per_community" ON "public"."units" USING "btree" ("community_id", "lower"(TRIM(BOTH FROM "unit_number")));



CREATE INDEX "upcoming_lease_start_date_idx" ON "public"."residency_upcoming_leases" USING "btree" ("lease_start_date");



CREATE OR REPLACE TRIGGER "club_events_set_updated_at" BEFORE UPDATE ON "public"."club_events" FOR EACH ROW EXECUTE FUNCTION "public"."set_updated_at"();



CREATE OR REPLACE TRIGGER "club_memberships_set_updated_at" BEFORE UPDATE ON "public"."club_memberships" FOR EACH ROW EXECUTE FUNCTION "public"."set_updated_at"();



CREATE OR REPLACE TRIGGER "club_post_comments_set_updated_at" BEFORE UPDATE ON "public"."club_post_comments" FOR EACH ROW EXECUTE FUNCTION "public"."set_updated_at"();



CREATE OR REPLACE TRIGGER "club_post_reactions_set_updated_at" BEFORE UPDATE ON "public"."club_post_reactions" FOR EACH ROW EXECUTE FUNCTION "public"."set_updated_at"();



CREATE OR REPLACE TRIGGER "club_posts_set_updated_at" BEFORE UPDATE ON "public"."club_posts" FOR EACH ROW EXECUTE FUNCTION "public"."set_updated_at"();



CREATE OR REPLACE TRIGGER "clubs_set_updated_at" BEFORE UPDATE ON "public"."clubs" FOR EACH ROW EXECUTE FUNCTION "public"."set_updated_at"();



CREATE OR REPLACE TRIGGER "post_comments_set_updated_at" BEFORE UPDATE ON "public"."post_comments" FOR EACH ROW EXECUTE FUNCTION "public"."set_updated_at"();



CREATE OR REPLACE TRIGGER "post_reactions_set_updated_at" BEFORE UPDATE ON "public"."post_reactions" FOR EACH ROW EXECUTE FUNCTION "public"."set_updated_at"();



CREATE OR REPLACE TRIGGER "posts_set_updated_at" BEFORE UPDATE ON "public"."posts" FOR EACH ROW EXECUTE FUNCTION "public"."set_updated_at"();



CREATE OR REPLACE TRIGGER "profiles_set_updated_at" BEFORE UPDATE ON "public"."profiles" FOR EACH ROW EXECUTE FUNCTION "public"."set_updated_at"();



CREATE OR REPLACE TRIGGER "validate_post_comment_reply" BEFORE INSERT ON "public"."post_comments" FOR EACH ROW EXECUTE FUNCTION "public"."validate_comment_reply"();



ALTER TABLE ONLY "public"."club_events"
    ADD CONSTRAINT "club_events_club_id_fkey" FOREIGN KEY ("club_id") REFERENCES "public"."clubs"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."club_events"
    ADD CONSTRAINT "club_events_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."club_memberships"
    ADD CONSTRAINT "club_memberships_club_id_fkey" FOREIGN KEY ("club_id") REFERENCES "public"."clubs"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."club_memberships"
    ADD CONSTRAINT "club_memberships_invited_by_fkey" FOREIGN KEY ("invited_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."club_memberships"
    ADD CONSTRAINT "club_memberships_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."club_post_comments"
    ADD CONSTRAINT "club_post_comments_author_id_fkey" FOREIGN KEY ("author_id") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."club_post_comments"
    ADD CONSTRAINT "club_post_comments_post_id_fkey" FOREIGN KEY ("post_id") REFERENCES "public"."club_posts"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."club_post_reactions"
    ADD CONSTRAINT "club_post_reactions_post_id_fkey" FOREIGN KEY ("post_id") REFERENCES "public"."club_posts"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."club_post_reactions"
    ADD CONSTRAINT "club_post_reactions_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."club_posts"
    ADD CONSTRAINT "club_posts_author_id_fkey" FOREIGN KEY ("author_id") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."club_posts"
    ADD CONSTRAINT "club_posts_club_id_fkey" FOREIGN KEY ("club_id") REFERENCES "public"."clubs"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."clubs"
    ADD CONSTRAINT "clubs_community_id_fkey" FOREIGN KEY ("community_id") REFERENCES "public"."communities"("id");



ALTER TABLE ONLY "public"."clubs"
    ADD CONSTRAINT "clubs_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."households"
    ADD CONSTRAINT "households_unit_id_fkey" FOREIGN KEY ("unit_id") REFERENCES "public"."units"("id");



ALTER TABLE ONLY "public"."post_comments"
    ADD CONSTRAINT "post_comments_author_id_fkey" FOREIGN KEY ("author_id") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."post_comments"
    ADD CONSTRAINT "post_comments_post_id_fkey" FOREIGN KEY ("post_id") REFERENCES "public"."posts"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."post_images"
    ADD CONSTRAINT "post_images_post_id_fkey" FOREIGN KEY ("post_id") REFERENCES "public"."posts"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."post_reactions"
    ADD CONSTRAINT "post_reactions_post_id_fkey" FOREIGN KEY ("post_id") REFERENCES "public"."posts"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."post_reactions"
    ADD CONSTRAINT "post_reactions_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."post_removal_votes"
    ADD CONSTRAINT "post_removal_votes_post_id_fkey" FOREIGN KEY ("post_id") REFERENCES "public"."posts"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."post_removal_votes"
    ADD CONSTRAINT "post_removal_votes_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."posts"
    ADD CONSTRAINT "posts_author_id_fkey" FOREIGN KEY ("author_id") REFERENCES "public"."profiles"("id");



ALTER TABLE ONLY "public"."posts"
    ADD CONSTRAINT "posts_community_id_fkey" FOREIGN KEY ("community_id") REFERENCES "public"."communities"("id");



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



ALTER TABLE ONLY "public"."club_post_comments"
    ADD CONSTRAINT "valid_club_comment_parent" FOREIGN KEY ("post_id", "parent_comment_id") REFERENCES "public"."club_post_comments"("post_id", "id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."post_comments"
    ADD CONSTRAINT "valid_parent_comment" FOREIGN KEY ("post_id", "parent_comment_id") REFERENCES "public"."post_comments"("post_id", "id");



CREATE POLICY "Members can view club posts" ON "public"."club_posts" FOR SELECT TO "authenticated" USING ((("deleted_at" IS NULL) AND "public"."has_club_membership"("club_id")));



CREATE POLICY "Residents can create community comments" ON "public"."post_comments" FOR INSERT TO "authenticated" WITH CHECK ((("author_id" = ( SELECT "auth"."uid"() AS "uid")) AND ("deleted_at" IS NULL) AND (EXISTS ( SELECT 1
   FROM "public"."posts" "p"
  WHERE (("p"."id" = "post_comments"."post_id") AND ("p"."deleted_at" IS NULL) AND "public"."has_community_access"("p"."community_id"))))));



CREATE POLICY "Residents can create community posts" ON "public"."posts" FOR INSERT TO "authenticated" WITH CHECK ((("author_id" = ( SELECT "auth"."uid"() AS "uid")) AND ("deleted_at" IS NULL) AND ("deletion_reason" IS NULL) AND "public"."has_community_access"("community_id")));



CREATE POLICY "Residents can discover eligible clubs" ON "public"."clubs" FOR SELECT TO "authenticated" USING ("public"."can_discover_club"("id"));



CREATE POLICY "Residents can view community comments" ON "public"."post_comments" FOR SELECT TO "authenticated" USING ((("deleted_at" IS NULL) AND (EXISTS ( SELECT 1
   FROM "public"."posts" "p"
  WHERE (("p"."id" = "post_comments"."post_id") AND ("p"."deleted_at" IS NULL) AND "public"."has_community_access"("p"."community_id"))))));



CREATE POLICY "Residents can view community post images" ON "public"."post_images" FOR SELECT TO "authenticated" USING ((EXISTS ( SELECT 1
   FROM "public"."posts" "p"
  WHERE (("p"."id" = "post_images"."post_id") AND ("p"."deleted_at" IS NULL) AND "public"."has_community_access"("p"."community_id")))));



CREATE POLICY "Residents can view community posts" ON "public"."posts" FOR SELECT TO "authenticated" USING ((("deleted_at" IS NULL) AND "public"."has_community_access"("community_id")));



CREATE POLICY "Residents can view their own club memberships" ON "public"."club_memberships" FOR SELECT TO "authenticated" USING ((("user_id" = ( SELECT "auth"."uid"() AS "uid")) AND "public"."can_discover_club"("club_id")));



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



ALTER TABLE "public"."club_events" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."club_memberships" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."club_post_comments" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."club_post_reactions" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."club_posts" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."clubs" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."communities" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."households" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."post_comments" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."post_images" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."post_reactions" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."post_removal_votes" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."posts" ENABLE ROW LEVEL SECURITY;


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



REVOKE ALL ON FUNCTION "public"."can_discover_club"("p_club_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."can_discover_club"("p_club_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."cancel_club_event"("p_event_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."cancel_club_event"("p_event_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."claim_club_leadership"("p_club_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."claim_club_leadership"("p_club_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."create_club"("p_community_id" "uuid", "p_name" "text", "p_description" "text", "p_visibility" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."create_club"("p_community_id" "uuid", "p_name" "text", "p_description" "text", "p_visibility" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."create_club_comment"("p_post_id" "uuid", "p_body" "text", "p_parent_comment_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."create_club_comment"("p_post_id" "uuid", "p_body" "text", "p_parent_comment_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."create_club_event"("p_club_id" "uuid", "p_title" "text", "p_description" "text", "p_location" "text", "p_starts_at" timestamp with time zone, "p_ends_at" timestamp with time zone) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."create_club_event"("p_club_id" "uuid", "p_title" "text", "p_description" "text", "p_location" "text", "p_starts_at" timestamp with time zone, "p_ends_at" timestamp with time zone) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."delete_my_club_comment"("p_comment_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."delete_my_club_comment"("p_comment_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."delete_my_club_post"("p_post_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."delete_my_club_post"("p_post_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."delete_my_comment"("p_comment_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."delete_my_comment"("p_comment_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."delete_my_post"("p_post_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."delete_my_post"("p_post_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."edit_club"("p_club_id" "uuid", "p_name" "text", "p_description" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."edit_club"("p_club_id" "uuid", "p_name" "text", "p_description" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."edit_club_event"("p_event_id" "uuid", "p_title" "text", "p_description" "text", "p_location" "text", "p_starts_at" timestamp with time zone, "p_ends_at" timestamp with time zone) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."edit_club_event"("p_event_id" "uuid", "p_title" "text", "p_description" "text", "p_location" "text", "p_starts_at" timestamp with time zone, "p_ends_at" timestamp with time zone) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."edit_my_club_comment"("p_comment_id" "uuid", "p_body" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."edit_my_club_comment"("p_comment_id" "uuid", "p_body" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."edit_my_club_post"("p_post_id" "uuid", "p_title" "text", "p_body" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."edit_my_club_post"("p_post_id" "uuid", "p_title" "text", "p_body" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."edit_my_comment"("p_comment_id" "uuid", "p_body" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."edit_my_comment"("p_comment_id" "uuid", "p_body" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."edit_my_post"("p_post_id" "uuid", "p_category" "text", "p_title" "text", "p_body" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."edit_my_post"("p_post_id" "uuid", "p_category" "text", "p_title" "text", "p_body" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_club_events"("p_club_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_club_events"("p_club_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_club_feed"("p_club_id" "uuid", "p_limit" integer, "p_offset" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_club_feed"("p_club_id" "uuid", "p_limit" integer, "p_offset" integer) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_club_members"("p_club_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_club_members"("p_club_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_club_post_comments"("p_post_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_club_post_comments"("p_post_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_community_clubs"("p_community_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_community_clubs"("p_community_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_community_feed"("p_community_id" "uuid", "p_limit" integer, "p_offset" integer) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_community_feed"("p_community_id" "uuid", "p_limit" integer, "p_offset" integer) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_effective_residency_expiration"("p_residency_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."get_my_communities"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_my_communities"() TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_my_renewable_residencies"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_my_renewable_residencies"() TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_my_upcoming_leases"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_my_upcoming_leases"() TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_post_comments"("p_post_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_post_comments"("p_post_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."has_club_access"("p_club_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."has_club_access"("p_club_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."has_club_leadership"("p_club_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."has_club_leadership"("p_club_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."has_club_membership"("p_club_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."has_club_membership"("p_club_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."has_community_access"("p_community_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."has_community_access"("p_community_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."has_residential_access"("p_household_id" "uuid", "p_unit_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."has_residential_access"("p_household_id" "uuid", "p_unit_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."invite_to_club"("p_club_id" "uuid", "p_user_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."invite_to_club"("p_club_id" "uuid", "p_user_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."join_club"("p_club_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."join_club"("p_club_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."leave_club"("p_club_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."leave_club"("p_club_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."process_club_lifecycle"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."process_upcoming_leases"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."publish_club_post"("p_club_id" "uuid", "p_title" "text", "p_body" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."publish_club_post"("p_club_id" "uuid", "p_title" "text", "p_body" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."publish_post"("p_community_id" "uuid", "p_category" "text", "p_title" "text", "p_body" "text", "p_image_paths" "text"[]) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."publish_post"("p_community_id" "uuid", "p_category" "text", "p_title" "text", "p_body" "text", "p_image_paths" "text"[]) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."renew_my_residency"("p_residency_id" "uuid", "p_lease_type" "text", "p_lease_start_date" "date", "p_lease_end_date" "date", "p_confirm_occupancy" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."renew_my_residency"("p_residency_id" "uuid", "p_lease_type" "text", "p_lease_start_date" "date", "p_lease_end_date" "date", "p_confirm_occupancy" boolean) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."restore_club"("p_club_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."restore_club"("p_club_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."review_club_membership"("p_club_id" "uuid", "p_user_id" "uuid", "p_approve" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."review_club_membership"("p_club_id" "uuid", "p_user_id" "uuid", "p_approve" boolean) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."schedule_my_upcoming_lease"("p_residency_id" "uuid", "p_lease_type" "text", "p_lease_start_date" "date", "p_lease_end_date" "date", "p_confirm_occupancy" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."schedule_my_upcoming_lease"("p_residency_id" "uuid", "p_lease_type" "text", "p_lease_start_date" "date", "p_lease_end_date" "date", "p_confirm_occupancy" boolean) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."search_club_invite_candidates"("p_club_id" "uuid", "p_search" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."search_club_invite_candidates"("p_club_id" "uuid", "p_search" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."set_club_co_creator"("p_club_id" "uuid", "p_user_id" "uuid", "p_promote" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."set_club_co_creator"("p_club_id" "uuid", "p_user_id" "uuid", "p_promote" boolean) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."set_club_post_reaction"("p_post_id" "uuid", "p_reaction_type" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."set_club_post_reaction"("p_post_id" "uuid", "p_reaction_type" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."set_post_reaction"("p_post_id" "uuid", "p_reaction_type" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."set_post_reaction"("p_post_id" "uuid", "p_reaction_type" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."set_post_removal_vote"("p_post_id" "uuid", "p_vote" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."set_post_removal_vote"("p_post_id" "uuid", "p_vote" boolean) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."user_has_community_access"("p_user_id" "uuid", "p_community_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."validate_comment_reply"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."validate_upcoming_lease"("p_current_lease_type" "text", "p_current_lease_start_date" "date", "p_current_lease_end_date" "date", "p_current_verification_expires_at" timestamp with time zone, "p_new_lease_type" "text", "p_new_lease_start_date" "date", "p_new_lease_end_date" "date", "p_confirmed_at" timestamp with time zone) FROM PUBLIC;



GRANT SELECT("id") ON TABLE "public"."club_memberships" TO "authenticated";



GRANT SELECT("club_id") ON TABLE "public"."club_memberships" TO "authenticated";



GRANT SELECT("user_id") ON TABLE "public"."club_memberships" TO "authenticated";



GRANT SELECT("role") ON TABLE "public"."club_memberships" TO "authenticated";



GRANT SELECT("status") ON TABLE "public"."club_memberships" TO "authenticated";



GRANT SELECT("created_at") ON TABLE "public"."club_memberships" TO "authenticated";



GRANT SELECT("joined_at") ON TABLE "public"."club_memberships" TO "authenticated";



GRANT SELECT("left_at") ON TABLE "public"."club_memberships" TO "authenticated";



GRANT SELECT ON TABLE "public"."club_posts" TO "authenticated";



GRANT SELECT("id") ON TABLE "public"."clubs" TO "authenticated";



GRANT SELECT("community_id") ON TABLE "public"."clubs" TO "authenticated";



GRANT SELECT("created_by") ON TABLE "public"."clubs" TO "authenticated";



GRANT SELECT("name") ON TABLE "public"."clubs" TO "authenticated";



GRANT SELECT("description") ON TABLE "public"."clubs" TO "authenticated";



GRANT SELECT("cover_image_path") ON TABLE "public"."clubs" TO "authenticated";



GRANT SELECT("visibility") ON TABLE "public"."clubs" TO "authenticated";



GRANT SELECT("status") ON TABLE "public"."clubs" TO "authenticated";



GRANT SELECT("created_at") ON TABLE "public"."clubs" TO "authenticated";



GRANT SELECT("last_activity_at") ON TABLE "public"."clubs" TO "authenticated";



GRANT SELECT("archived_at") ON TABLE "public"."clubs" TO "authenticated";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."communities" TO "anon";
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."communities" TO "authenticated";
GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."communities" TO "service_role";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."households" TO "anon";
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."households" TO "authenticated";
GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."households" TO "service_role";



GRANT SELECT ON TABLE "public"."post_comments" TO "authenticated";



GRANT INSERT("post_id") ON TABLE "public"."post_comments" TO "authenticated";



GRANT INSERT("parent_comment_id") ON TABLE "public"."post_comments" TO "authenticated";



GRANT INSERT("body") ON TABLE "public"."post_comments" TO "authenticated";



GRANT SELECT ON TABLE "public"."post_images" TO "authenticated";



GRANT SELECT ON TABLE "public"."posts" TO "authenticated";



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







