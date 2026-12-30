
"use client";

import { createClient } from "@/lib/supabase/client";


// --------------------------------------------------
// LEASE TYPES
// --------------------------------------------------

// The two supported types of residential leases.

export type LeaseType =
    | "fixed_term"
    | "month_to_month";


// --------------------------------------------------
// COMMUNITY MEMBERSHIP
// --------------------------------------------------

// Information about a resident's verified community.

export type CommunityMembership = {
    residency_id: string;
    community_id: string;
    community_name: string;
    unit_number: string;
    verified_at: string;
    verification_expires_at: string;
    lease_type: LeaseType;
    lease_start_date: string;
    lease_end_date: string | null;
    last_confirmed_at: string | null;
};


// --------------------------------------------------
// RENEWABLE RESIDENCY
// --------------------------------------------------

// Additional information used for lease renewals.

export type RenewableResidency = CommunityMembership & {
    renewal_opens_at: string;
    is_expired: boolean;
    can_renew: boolean;
};


// --------------------------------------------------
// UPCOMING LEASE
// --------------------------------------------------

// Information about a scheduled future lease.

export type UpcomingLease = {
    residency_id: string;
    community_id: string;
    community_name: string;
    lease_type: LeaseType;
    lease_start_date: string;
    lease_end_date: string | null;
    confirmed_at: string;
};


// --------------------------------------------------
// GET MY COMMUNITIES
// --------------------------------------------------

// Retrieve all currently verified communities.

export async function getMyCommunities():
    Promise<CommunityMembership[]> {

    const supabase = createClient();

    const { data, error } = await supabase.rpc(
        "get_my_communities"
    );

    if (error) {
        throw new Error(
            "Unable to retrieve community memberships."
        );
    }

    return (data ?? []) as CommunityMembership[];
}


// --------------------------------------------------
// GET MY PRIMARY COMMUNITY
// --------------------------------------------------

// Retrieve the resident's primary community.

export async function getMyPrimaryCommunity():
    Promise<CommunityMembership | null> {

    const communities = await getMyCommunities();

    return communities[0] ?? null;
}


// --------------------------------------------------
// CHECK COMMUNITY ACCESS
// --------------------------------------------------

// Check whether the resident can access a community.

export async function hasCommunityAccess(
    communityId: string
): Promise<boolean> {

    const supabase = createClient();

    const { data, error } = await supabase.rpc(
        "has_community_access",
        {
            p_community_id: communityId
        }
    );

    if (error) {
        throw new Error(
            "Unable to check community access."
        );
    }

    return data === true;
}


// --------------------------------------------------
// GET MY RENEWABLE RESIDENCIES
// --------------------------------------------------

// Retrieve current and expired residencies
// that are eligible for the renewal process.

export async function getMyRenewableResidencies():
    Promise<RenewableResidency[]> {

    const supabase = createClient();

    const { data, error } = await supabase.rpc(
        "get_my_renewable_residencies"
    );

    if (error) {
        throw new Error(
            "Unable to retrieve residency renewal information."
        );
    }

    return (data ?? []) as RenewableResidency[];
}


// --------------------------------------------------
// GET MY UPCOMING LEASES
// --------------------------------------------------

// Retrieve leases that have been scheduled
// but have not yet been processed.

export async function getMyUpcomingLeases():
    Promise<UpcomingLease[]> {

    const supabase = createClient();

    const { data, error } = await supabase.rpc(
        "get_my_upcoming_leases"
    );

    if (error) {
        throw new Error(
            "Unable to retrieve upcoming lease information."
        );
    }

    return (data ?? []) as UpcomingLease[];
}
