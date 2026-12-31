
import { createClient } from "../supabase/client";


// ==========================================
// 1. DEFINE CLUB DATA TYPES
// ==========================================

// Available club privacy settings.

export type ClubVisibility =
  | "public"
  | "private"
  | "hidden";


// Available club statuses.

export type ClubStatus =
  | "active"
  | "archived"
  | "removed";


// Available leadership roles.

export type ClubRole =
  | "creator"
  | "co_creator"
  | "member";


// Available membership statuses.

export type ClubMembershipStatus =
  | "active"
  | "pending"
  | "invited"
  | "declined"
  | "left"
  | "removed";


// Information returned by the club directory.

export interface CommunityClub {
  club_id: string;
  name: string;
  description: string | null;
  cover_image_path: string | null;
  visibility: ClubVisibility;
  status: ClubStatus;
  founder_name: string;
  created_at: string;
  last_activity_at: string;
  archived_at: string | null;
  member_count: number;
  my_membership_status: ClubMembershipStatus | null;
  my_role: ClubRole | null;
  can_claim: boolean;
  can_restore: boolean;
}


// Information required to create a club.

export interface CreateClubInput {
  communityId: string;
  name: string;
  description: string;
  visibility: ClubVisibility;
}


// Information returned for club members.

export interface ClubMember {
  user_id: string;
  display_name: string;
  avatar_url: string | null;
  role: ClubRole;
  membership_status: ClubMembershipStatus;
  joined_at: string | null;
  requested_at: string | null;
}


// Information returned when searching
// for residents to invite.

export interface ClubInviteCandidate {
  user_id: string;
  display_name: string;
  avatar_url: string | null;
}


// ==========================================
// 2. RETRIEVE THE CLUB DIRECTORY
// ==========================================

export async function getCommunityClubs(
  communityId: string
): Promise<CommunityClub[]> {

  const supabase = createClient();

  const { data, error } = await supabase.rpc(
    "get_community_clubs",
    {
      p_community_id: communityId,
    }
  );

  if (error) throw error;

  return data ?? [];
}


// ==========================================
// 3. CREATE A NEW CLUB
// ==========================================

export async function createClub(
  input: CreateClubInput
): Promise<string> {

  const supabase = createClient();

  const { data, error } = await supabase.rpc(
    "create_club",
    {
      p_community_id: input.communityId,
      p_name: input.name,
      p_description: input.description,
      p_visibility: input.visibility,
    }
  );

  if (error) throw error;

  return data;
}


// ==========================================
// 4. JOIN A CLUB OR REQUEST MEMBERSHIP
// ==========================================

export async function joinClub(
  clubId: string
): Promise<ClubMembershipStatus> {

  const supabase = createClient();

  const { data, error } = await supabase.rpc(
    "join_club",
    {
      p_club_id: clubId,
    }
  );

  if (error) throw error;

  return data;
}


// ==========================================
// 5. LEAVE A CLUB
// ==========================================

// Also withdraws requests and declines invitations.

export async function leaveClub(
  clubId: string
): Promise<void> {

  const supabase = createClient();

  const { error } = await supabase.rpc(
    "leave_club",
    {
      p_club_id: clubId,
    }
  );

  if (error) throw error;
}


// ==========================================
// 6. EDIT CLUB DETAILS
// ==========================================

export async function editClub(
  clubId: string,
  name: string,
  description: string
): Promise<void> {

  const supabase = createClient();

  const { error } = await supabase.rpc(
    "edit_club",
    {
      p_club_id: clubId,
      p_name: name,
      p_description: description,
    }
  );

  if (error) throw error;
}


// ==========================================
// 7. RETRIEVE CLUB MEMBERS
// ==========================================

// Leaders also receive pending requests
// and outstanding invitations.

export async function getClubMembers(
  clubId: string
): Promise<ClubMember[]> {

  const supabase = createClient();

  const { data, error } = await supabase.rpc(
    "get_club_members",
    {
      p_club_id: clubId,
    }
  );

  if (error) throw error;

  return data ?? [];
}


// ==========================================
// 8. SEARCH FOR RESIDENTS TO INVITE
// ==========================================

export async function searchClubInviteCandidates(
  clubId: string,
  search: string
): Promise<ClubInviteCandidate[]> {

  const supabase = createClient();

  const { data, error } = await supabase.rpc(
    "search_club_invite_candidates",
    {
      p_club_id: clubId,
      p_search: search,
    }
  );

  if (error) throw error;

  return data ?? [];
}


// ==========================================
// 9. INVITE A RESIDENT
// ==========================================

export async function inviteToClub(
  clubId: string,
  userId: string
): Promise<void> {

  const supabase = createClient();

  const { error } = await supabase.rpc(
    "invite_to_club",
    {
      p_club_id: clubId,
      p_user_id: userId,
    }
  );

  if (error) throw error;
}


// ==========================================
// 10. APPROVE OR DECLINE A REQUEST
// ==========================================

export async function reviewClubMembership(
  clubId: string,
  userId: string,
  approve: boolean
): Promise<void> {

  const supabase = createClient();

  const { error } = await supabase.rpc(
    "review_club_membership",
    {
      p_club_id: clubId,
      p_user_id: userId,
      p_approve: approve,
    }
  );

  if (error) throw error;
}


// ==========================================
// 11. MANAGE CO-CREATORS
// ==========================================

export async function setClubCoCreator(
  clubId: string,
  userId: string,
  promote: boolean
): Promise<void> {

  const supabase = createClient();

  const { error } = await supabase.rpc(
    "set_club_co_creator",
    {
      p_club_id: clubId,
      p_user_id: userId,
      p_promote: promote,
    }
  );

  if (error) throw error;
}


// ==========================================
// 12. CLAIM CLUB LEADERSHIP
// ==========================================

export async function claimClubLeadership(
  clubId: string
): Promise<void> {

  const supabase = createClient();

  const { error } = await supabase.rpc(
    "claim_club_leadership",
    {
      p_club_id: clubId,
    }
  );

  if (error) throw error;
}


// ==========================================
// 13. RESTORE AN ARCHIVED CLUB
// ==========================================

export async function restoreClub(
  clubId: string
): Promise<void> {

  const supabase = createClient();

  const { error } = await supabase.rpc(
    "restore_club",
    {
      p_club_id: clubId,
    }
  );

  if (error) throw error;
}
