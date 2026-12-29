
"use client";

import { createClient } from "@/lib/supabase/client";


// --------------------------------------------------
// DEFINE LEASE TYPES
// --------------------------------------------------

export type LeaseType =
  | "fixed_term"
  | "month_to_month";


// --------------------------------------------------
// DEFINE ACTIVE COMMUNITY MEMBERSHIPS
// --------------------------------------------------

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
// DEFINE RENEWABLE RESIDENCIES
// --------------------------------------------------

// Includes active and expired residencies that
// have not been terminated or revoked.

export type RenewableResidency =
  CommunityMembership & {

    renewal_opens_at: string;
    is_expired: boolean;
    can_renew: boolean;

  };


// --------------------------------------------------
// GET ACTIVE COMMUNITY MEMBERSHIPS
// --------------------------------------------------

export async function getMyCommunities():
  Promise<CommunityMembership[]> {

  const supabase = createClient();

  const { data, error } =
    await supabase.rpc("get_my_communities");

  if (error) {

    throw new Error(
      "Unable to retrieve community memberships."
    );

  }

  return (data ?? []) as CommunityMembership[];

}


// --------------------------------------------------
// GET THE PRIMARY ACTIVE COMMUNITY
// --------------------------------------------------

export async function getMyPrimaryCommunity():
  Promise<CommunityMembership | null> {

  const communities = await getMyCommunities();

  return communities[0] ?? null;

}


// --------------------------------------------------
// CHECK COMMUNITY ACCESS
// --------------------------------------------------

export async function hasCommunityAccess(
  communityId: string
): Promise<boolean> {

  const supabase = createClient();

  const { data, error } = await supabase.rpc(

    "has_community_access",

    {

      p_community_id: communityId,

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
// GET RENEWABLE RESIDENCIES
// --------------------------------------------------

// Unlike active memberships, this includes expired
// residencies that can still be renewed.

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
