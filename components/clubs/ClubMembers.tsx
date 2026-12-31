
"use client";

import { useEffect, useState } from "react";

import {
  getClubMembers,
  searchClubInviteCandidates,
  inviteToClub,
  reviewClubMembership,
  setClubCoCreator,
  type ClubMember,
  type ClubInviteCandidate,
  type ClubRole,
} from "../../lib/clubs/clubs";


// ==========================================
// 1. DEFINE COMPONENT PROPERTIES
// ==========================================

interface ClubMembersProps {
  clubId: string;
  isArchived: boolean;
  myRole: ClubRole | null;
  onMembershipChanged: () => Promise<void>;
}


// Shared button styling.

const primaryButton =
  "rounded-xl bg-teal-700 px-4 py-2 text-sm font-medium text-white hover:bg-teal-800 disabled:opacity-50";

const secondaryButton =
  "rounded-xl border border-stone-300 px-4 py-2 text-sm text-stone-600 hover:bg-stone-50 disabled:opacity-50";


// ==========================================
// 2. HELPER FUNCTIONS
// ==========================================

// Convert database errors into readable messages.

function getErrorMessage(error: unknown): string {

  if (
    typeof error === "object" &&
    error !== null &&
    "message" in error
  ) {
    return String(error.message);
  }

  return "Something went wrong. Please try again.";

}


// Display readable membership roles.

function formatRole(role: ClubRole): string {

  if (role === "creator") return "Creator";

  if (role === "co_creator") return "Co-creator";

  return "Member";

}


// Generate initials for resident avatars.

function getInitials(name: string): string {

  return name
    .trim()
    .split(/\s+/)
    .slice(0, 2)
    .map((part) => part.charAt(0))
    .join("")
    .toUpperCase();

}


// ==========================================
// 3. MAIN MEMBERS COMPONENT
// ==========================================

export default function ClubMembers({
  clubId,
  isArchived,
  myRole,
  onMembershipChanged,
}: ClubMembersProps) {

  // Store club members and membership requests.

  const [members, setMembers] =
    useState<ClubMember[]>([]);


  // Track loading and actions.

  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");


  // Store the member search.

  const [memberSearch, setMemberSearch] =
    useState("");


  // Store invitation search information.

  const [showInvite, setShowInvite] =
    useState(false);

  const [inviteSearch, setInviteSearch] =
    useState("");

  const [candidates, setCandidates] =
    useState<ClubInviteCandidate[]>([]);

  const [hasSearched, setHasSearched] =
    useState(false);


  // ==========================================
  // 4. DETERMINE LEADERSHIP PERMISSIONS
  // ==========================================

  const isCreator = myRole === "creator";

  const isLeader =

    myRole === "creator" ||

    myRole === "co_creator";


  // Archived clubs cannot manage membership
  // through this component.

  const canManage = isLeader && !isArchived;


// ==========================================
// 5. LOAD CLUB MEMBERS
// ==========================================

  useEffect(() => {

    let cancelled = false;

    async function initialize() {

      setLoading(true);
      setError("");
      setMessage("");
      setMembers([]);
      setMemberSearch("");
      setShowInvite(false);
      setInviteSearch("");
      setCandidates([]);
      setHasSearched(false);

      try {

        const results =
          await getClubMembers(clubId);

        if (!cancelled) {

          setMembers(results);

        }

      } catch (err) {

        if (!cancelled) {

          setError(getErrorMessage(err));

        }

      } finally {

        if (!cancelled) {

          setLoading(false);

        }

      }

    }

    initialize();

    return () => {

      cancelled = true;

    };

  }, [clubId, myRole, isArchived]);


  // Refresh members and the main club header.

  async function refreshMembers() {

    try {

      const results =
        await getClubMembers(clubId);

      setMembers(results);

      await onMembershipChanged();

    } catch (err) {

      setMembers([]);
      setCandidates([]);

      throw err;

    }

  }


// ==========================================
// 6. HANDLE MEMBERSHIP ACTIONS
// ==========================================

  async function runAction(
    action: () => Promise<unknown>,
    successMessage: string
  ) {

    if (busy || !canManage) return;

    setBusy(true);
    setError("");
    setMessage("");

    try {

      await action();

      await refreshMembers();

      setMessage(successMessage);

    } catch (err) {

      setError(getErrorMessage(err));

    } finally {

      setBusy(false);

    }

  }


// ==========================================
// 7. SEARCH FOR RESIDENTS TO INVITE
// ==========================================

  async function handleInviteSearch(
    event: React.FormEvent
  ) {

    event.preventDefault();

    if (
      busy ||
      !canManage ||
      inviteSearch.trim().length < 2
    ) return;

    setBusy(true);
    setError("");
    setMessage("");
    setCandidates([]);
    setHasSearched(false);

    try {

      const results =
        await searchClubInviteCandidates(

          clubId,

          inviteSearch.trim()

        );

      setCandidates(results);

      setHasSearched(true);

    } catch (err) {

      setError(getErrorMessage(err));

    } finally {

      setBusy(false);

    }

  }


// ==========================================
// 8. SEND A CLUB INVITATION
// ==========================================

  async function handleInvite(
    candidate: ClubInviteCandidate
  ) {

    await runAction(async () => {

      await inviteToClub(

        clubId,

        candidate.user_id

      );


      // Remove the invited resident
      // from the search results.

      setCandidates((previous) =>

        previous.filter(
          (item) =>
            item.user_id !== candidate.user_id
        )

      );

    }, `Invitation sent to ${candidate.display_name}.`);

  }


// ==========================================
// 9. REVIEW MEMBERSHIP REQUESTS
// ==========================================

  async function handleReview(
    member: ClubMember,
    approve: boolean
  ) {

    await runAction(

      () => reviewClubMembership(

        clubId,

        member.user_id,

        approve

      ),

      approve

        ? `${member.display_name} is now a club member.`

        : "Membership request declined."

    );

  }


// ==========================================
// 10. MANAGE CO-CREATORS
// ==========================================

  async function handleCoCreator(
    member: ClubMember,
    promote: boolean
  ) {

    if (!isCreator || !canManage) return;

    const confirmed = window.confirm(

      promote

        ? `Make ${member.display_name} a co-creator? They will be able to manage club details, invitations, and membership requests.`

        : `Remove ${member.display_name}'s co-creator role? They will remain a club member.`

    );

    if (!confirmed) return;

    await runAction(

      () => setClubCoCreator(

        clubId,

        member.user_id,

        promote

      ),

      promote

        ? `${member.display_name} is now a co-creator.`

        : `${member.display_name} is now a regular member.`

    );

  }


// ==========================================
// 11. ORGANIZE MEMBERS BY STATUS
// ==========================================

  const activeMembers = members.filter(

    (member) =>
      member.membership_status === "active"

  );


  const pendingMembers = members.filter(

    (member) =>
      member.membership_status === "pending"

  );


  const invitedMembers = members.filter(

    (member) =>
      member.membership_status === "invited"

  );


  // Filter active members by their display name.

  const visibleMembers = activeMembers.filter(

    (member) =>

      member.display_name
        .toLowerCase()
        .includes(
          memberSearch.trim().toLowerCase()
        )

  );


// ==========================================
// 12. DISPLAY THE MEMBERS COMPONENT
// ==========================================

  return (

    <section className="space-y-5">


      {/* Members heading */}

      <div className="flex flex-wrap items-center justify-between gap-3">

        <h2 className="text-xl font-semibold text-stone-900">

          Club Members

        </h2>

        {canManage && (

          <button

            disabled={busy || loading}

            onClick={() => {

              setShowInvite(!showInvite);
              setInviteSearch("");
              setCandidates([]);
              setHasSearched(false);

            }}

            className={primaryButton}

          >

            {showInvite
              ? "Close Invitations"
              : "+ Invite Resident"}

          </button>

        )}

      </div>


      {/* Error and success messages */}

      {error && (

        <div className="rounded-xl border border-red-200 bg-red-50 p-4 text-sm text-red-700">

          {error}

        </div>

      )}

      {message && (

        <div className="rounded-xl border border-teal-200 bg-teal-50 p-4 text-sm text-teal-800">

          {message}

        </div>

      )}


      {/* Invite residents */}

      {showInvite && canManage && (

        <div className="space-y-4 rounded-2xl border border-stone-200 bg-white p-5">

          <h3 className="font-semibold text-stone-900">

            Invite a Neighbor

          </h3>

          <p className="text-sm text-stone-500">

            Search for verified residents in your
            community by their display name.

          </p>

          <form

            onSubmit={handleInviteSearch}

            className="flex flex-wrap gap-2"

          >

            <input

              value={inviteSearch}

              onChange={(e) => {

                setInviteSearch(e.target.value);
                setCandidates([]);
                setHasSearched(false);

              }}

              disabled={busy}

              maxLength={80}

              placeholder="Search resident names..."

              aria-label="Search resident names"

              className="min-w-0 flex-1 rounded-xl border border-stone-300 p-3 text-sm text-stone-900 outline-none focus:border-teal-600"

            />

            <button

              type="submit"

              disabled={
                busy ||
                inviteSearch.trim().length < 2
              }

              className={primaryButton}

            >

              Search

            </button>

          </form>


          {/* Invitation search results */}

          {hasSearched && candidates.length === 0 && (

            <p className="text-sm text-stone-500">

              No available residents found.

            </p>

          )}

          {candidates.map((candidate) => (

            <div

              key={candidate.user_id}

              className="flex items-center gap-3 rounded-xl border border-stone-100 p-3"

            >

              <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-teal-100 text-sm font-semibold text-teal-700">

                {getInitials(candidate.display_name)}

              </div>

              <p className="min-w-0 flex-1 break-words text-sm font-medium text-stone-800">

                {candidate.display_name}

              </p>

              <button

                disabled={busy}

                onClick={() =>
                  handleInvite(candidate)
                }

                className={primaryButton}

              >

                Invite

              </button>

            </div>

          ))}

        </div>

      )}


      {/* Pending membership requests */}

      {isLeader && pendingMembers.length > 0 && (

        <div className="space-y-4 rounded-2xl border border-stone-200 bg-white p-5">

          <h3 className="font-semibold text-stone-900">

            Membership Requests ({pendingMembers.length})

          </h3>

          {pendingMembers.map((member) => (

            <div

              key={member.user_id}

              className="flex flex-wrap items-center gap-3 rounded-xl border border-stone-100 p-3"

            >

              <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-teal-100 text-sm font-semibold text-teal-700">

                {getInitials(member.display_name)}

              </div>

              <div className="min-w-0 flex-1">

                <p className="break-words text-sm font-medium text-stone-800">

                  {member.display_name}

                </p>

                <p className="text-xs text-stone-500">

                  Requested membership

                </p>

              </div>

              {canManage && (

                <div className="flex gap-2">

                  <button

                    disabled={busy}

                    onClick={() =>
                      handleReview(member, true)
                    }

                    className={primaryButton}

                  >

                    Approve

                  </button>

                  <button

                    disabled={busy}

                    onClick={() =>
                      handleReview(member, false)
                    }

                    className={secondaryButton}

                  >

                    Decline

                  </button>

                </div>

              )}

            </div>

          ))}

        </div>

      )}


      {/* Outstanding invitations */}

      {isLeader && invitedMembers.length > 0 && (

        <div className="space-y-3 rounded-2xl border border-stone-200 bg-white p-5">

          <h3 className="font-semibold text-stone-900">

            Outstanding Invitations ({invitedMembers.length})

          </h3>

          {invitedMembers.map((member) => (

            <div

              key={member.user_id}

              className="flex items-center gap-3 border-b border-stone-100 pb-3 last:border-0 last:pb-0"

            >

              <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-stone-100 text-sm font-semibold text-stone-600">

                {getInitials(member.display_name)}

              </div>

              <p className="min-w-0 flex-1 break-words text-sm font-medium text-stone-800">

                {member.display_name}

              </p>

              <span className="text-xs text-stone-500">

                Awaiting response

              </span>

            </div>

          ))}

        </div>

      )}


      {/* Active club members */}

      <div className="rounded-2xl border border-stone-200 bg-white p-5">

        <h3 className="mb-4 font-semibold text-stone-900">

          Members ({activeMembers.length})

        </h3>


        {/* Search existing members */}

        <input

          value={memberSearch}

          onChange={(e) =>
            setMemberSearch(e.target.value)
          }

          placeholder="Search club members..."

          aria-label="Search club members"

          className="mb-4 w-full rounded-xl border border-stone-200 p-3 text-sm text-stone-900 outline-none focus:border-teal-600"

        />


        {/* Loading and empty states */}

        {loading ? (

          <p className="py-6 text-center text-sm text-stone-500">

            Loading members...

          </p>

        ) : visibleMembers.length === 0 ? (

          <p className="py-6 text-center text-sm text-stone-500">

            {memberSearch

              ? "No matching members."

              : "No members to display."}

          </p>

        ) : (

          <div className="divide-y divide-stone-100">

            {visibleMembers.map((member) => (

              <div

                key={member.user_id}

                className="flex flex-wrap items-center gap-3 py-4"

              >


                {/* Member avatar */}

                <div className="flex h-11 w-11 shrink-0 items-center justify-center rounded-full bg-teal-100 text-sm font-semibold text-teal-700">

                  {getInitials(member.display_name)}

                </div>


                {/* Member name and role */}

                <div className="min-w-0 flex-1">

                  <p className="break-words text-sm font-semibold text-stone-900">

                    {member.display_name}

                  </p>

                  <p className="mt-1 text-xs text-stone-500">

                    {formatRole(member.role)}

                  </p>

                  {member.joined_at && (

                    <p className="mt-1 text-xs text-stone-400">

                      Joined{" "}

                      {new Date(
                        member.joined_at
                      ).toLocaleDateString(

                        undefined,

                        {
                          month: "short",
                          year: "numeric",
                        }

                      )}

                    </p>

                  )}

                </div>


                {/* Leadership role label */}

                {member.role !== "member" && (

                  <span className="rounded-full bg-teal-50 px-3 py-1 text-xs font-medium text-teal-700">

                    {formatRole(member.role)}

                  </span>

                )}


                {/* Only creators can manage co-creators */}

                {isCreator &&
                  canManage &&
                  member.role !== "creator" && (

                  <button

                    disabled={busy}

                    onClick={() =>

                      handleCoCreator(

                        member,

                        member.role === "member"

                      )

                    }

                    className={secondaryButton}

                  >

                    {member.role === "member"

                      ? "Make Co-creator"

                      : "Remove Co-creator Role"}

                  </button>

                )}

              </div>

            ))}

          </div>

        )}

      </div>


      {/* Membership privacy notice */}

      <p className="px-1 text-xs leading-relaxed text-stone-400">

        Only currently verified club members are
        included in the active member list.
        Apartment numbers and contact information
        are not displayed.

      </p>

    </section>

  );

}
