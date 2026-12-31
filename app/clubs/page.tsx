
"use client";

import { useEffect, useState } from "react";
import Link from "next/link";

import {
  getMyPrimaryCommunity,
} from "../../lib/community/membership";

import {
  getCommunityClubs,
  createClub,
  joinClub,
  leaveClub,
  claimClubLeadership,
  restoreClub,
  type CommunityClub,
  type ClubVisibility,
} from "../../lib/clubs/clubs";


// ==========================================
// 1. DEFINE DIRECTORY FILTERS
// ==========================================

type ClubFilter =
  | "discover"
  | "mine"
  | "invitations"
  | "archived";


// ==========================================
// 2. MAIN CLUB DIRECTORY PAGE
// ==========================================

export default function ClubsPage() {

  // Store the resident's community.

  const [communityId, setCommunityId] = useState("");
  const [communityName, setCommunityName] = useState("");


  // Store the available clubs.

  const [clubs, setClubs] = useState<CommunityClub[]>([]);


  // Track loading, errors, and actions.

  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");


  // Track directory filters and search.

  const [filter, setFilter] =
    useState<ClubFilter>("discover");

  const [search, setSearch] = useState("");


  // Store the create-club form.

  const [showCreate, setShowCreate] = useState(false);
  const [name, setName] = useState("");
  const [description, setDescription] = useState("");

  const [visibility, setVisibility] =
    useState<ClubVisibility>("public");


  // ==========================================
  // 3. LOAD THE RESIDENT'S COMMUNITY
  // ==========================================

  useEffect(() => {

    let cancelled = false;

    async function initialize() {

      try {

        const community =
          await getMyPrimaryCommunity();

        if (cancelled) return;

        if (!community) {

          setError("Verified residency is required.");

          return;

        }

        setCommunityId(community.community_id);

        setCommunityName(community.community_name);

        const results = await getCommunityClubs(
          community.community_id
        );

        if (!cancelled) {

          setClubs(results);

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

  }, []);


  // ==========================================
  // 4. HANDLE ERRORS AND REFRESH CLUBS
  // ==========================================

  function getErrorMessage(err: unknown): string {

    if (
      typeof err === "object" &&
      err !== null &&
      "message" in err
    ) {

      return String(err.message);

    }

    return "Something went wrong. Please try again.";

  }


  async function refreshClubs() {

    if (!communityId) return;

    try {

      const results =
        await getCommunityClubs(communityId);

      setClubs(results);

    } catch (err) {

      // Clear old results if access cannot be confirmed.

      setClubs([]);

      throw err;

    }

  }


  // Run a club action and refresh the directory.

  async function runAction(
    action: () => Promise<unknown>,
    successMessage: string
  ) {

    setBusy(true);
    setError("");
    setMessage("");

    try {

      await action();

      await refreshClubs();

      setMessage(successMessage);

    } catch (err) {

      setError(getErrorMessage(err));

    } finally {

      setBusy(false);

    }

  }


  // ==========================================
  // 5. CREATE A NEW CLUB
  // ==========================================

  async function handleCreate(
    event: React.FormEvent
  ) {

    event.preventDefault();

    if (!name.trim() || !communityId || busy) return;

    await runAction(async () => {

      await createClub({

        communityId,

        name,

        description,

        visibility,

      });

      // Reset the form after creation.

      setName("");
      setDescription("");
      setVisibility("public");
      setShowCreate(false);

      // Display the newly created club
      // under My Clubs.

      setFilter("mine");
      setSearch("");

    }, "Your club has been created!");

  }


  // ==========================================
  // 6. JOIN OR LEAVE CLUBS
  // ==========================================

  async function handleJoin(club: CommunityClub) {

    await runAction(

      () => joinClub(club.club_id),

      club.visibility === "private" &&
      club.my_membership_status !== "invited"

        ? "Membership request submitted."

        : "You have joined the club."

    );

  }


  async function handleLeave(club: CommunityClub) {

    const isMember =
      club.my_membership_status === "active";

    if (isMember) {

      const confirmed = window.confirm(
        "Are you sure you want to leave this club? Any leadership role will also be relinquished."
      );

      if (!confirmed) return;

    }

    await runAction(

      () => leaveClub(club.club_id),

      isMember

        ? "You have left the club."

        : "Membership request or invitation withdrawn."

    );

  }


  // ==========================================
  // 7. CLAIM AND RESTORE CLUBS
  // ==========================================

  async function handleClaim(club: CommunityClub) {

    const confirmed = window.confirm(
      `Claim leadership of ${club.name}? You will become responsible for managing this club.`
    );

    if (!confirmed) return;

    await runAction(

      () => claimClubLeadership(club.club_id),

      "You are now the club creator."

    );

  }


  async function handleRestore(club: CommunityClub) {

    await runAction(

      () => restoreClub(club.club_id),

      "The club has been restored."

    );

  }


  // ==========================================
  // 8. FILTER THE DIRECTORY
  // ==========================================

  const visibleClubs = clubs.filter((club) => {

    // Apply the selected directory filter.

    if (
      filter === "discover" &&
      (
        club.status !== "active" ||
        club.visibility === "hidden"
      )
    ) {

      return false;

    }

    if (
      filter === "mine" &&
      club.my_membership_status !== "active"
    ) {

      return false;

    }

    if (
      filter === "invitations" &&
      club.my_membership_status !== "invited"
    ) {

      return false;

    }

    if (
      filter === "archived" &&
      club.status !== "archived"
    ) {

      return false;

    }


    // Search club names and descriptions.

    const query = search.trim().toLowerCase();

    return (

      club.name.toLowerCase().includes(query) ||

      (club.description ?? "")
        .toLowerCase()
        .includes(query)

    );

  });


  // Count outstanding invitations.

  const invitationCount = clubs.filter(

    (club) =>
      club.my_membership_status === "invited"

  ).length;


  // ==========================================
  // 9. DISPLAY THE CLUB DIRECTORY
  // ==========================================

  return (

    <main className="min-h-screen bg-stone-50 px-4 py-8 sm:px-8">

      <div className="mx-auto max-w-5xl">


        {/* Page heading */}

        <div className="mb-8 flex flex-wrap items-start justify-between gap-4">

          <div>

            <p className="mb-1 text-sm font-medium text-teal-700">

              {communityName}

            </p>

            <h1 className="text-3xl font-bold text-stone-900">

              Clubs

            </h1>

            <p className="mt-2 text-stone-500">

              Find your people. Share your interests.

            </p>

          </div>

          <button

            onClick={() => setShowCreate(!showCreate)}

            disabled={loading || busy || !communityId}

            className="rounded-xl bg-teal-700 px-5 py-3 text-sm font-semibold text-white hover:bg-teal-800 disabled:opacity-50"

          >

            {showCreate ? "Cancel" : "+ Create Club"}

          </button>

        </div>


        {/* Error and success messages */}

        {error && (

          <div className="mb-5 rounded-xl border border-red-200 bg-red-50 p-4 text-sm text-red-700">

            {error}

          </div>

        )}

        {message && (

          <div className="mb-5 rounded-xl border border-teal-200 bg-teal-50 p-4 text-sm text-teal-800">

            {message}

          </div>

        )}


        {/* Create-club form */}

        {showCreate && (

          <form

            onSubmit={handleCreate}

            className="mb-8 space-y-5 rounded-2xl border border-stone-200 bg-white p-6"

          >

            <h2 className="text-xl font-semibold text-stone-900">

              Start a club

            </h2>

            <div>

              <label className="mb-2 block text-sm font-medium text-stone-700">

                Club name

              </label>

              <input

                value={name}

                onChange={(e) => setName(e.target.value)}

                maxLength={100}

                required

                placeholder="e.g. Weekend Hiking Club"

                className="w-full rounded-xl border border-stone-300 px-4 py-3 text-stone-900 outline-none focus:border-teal-600"

              />

            </div>

            <div>

              <label className="mb-2 block text-sm font-medium text-stone-700">

                Description

              </label>

              <textarea

                value={description}

                onChange={(e) =>
                  setDescription(e.target.value)
                }

                maxLength={2000}

                rows={4}

                placeholder="What is your club all about?"

                className="w-full rounded-xl border border-stone-300 px-4 py-3 text-stone-900 outline-none focus:border-teal-600"

              />

            </div>


            {/* Club privacy options */}

            <div>

              <p className="mb-3 text-sm font-medium text-stone-700">

                Club privacy

              </p>

              <div className="space-y-2">

                {([

                  {
                    value: "public",
                    title: "Public",
                    description:
                      "Verified neighbors can discover and join.",
                  },

                  {
                    value: "private",
                    title: "Private",
                    description:
                      "Verified neighbors can discover the club but must request membership.",
                  },

                  {
                    value: "hidden",
                    title: "Hidden",
                    description:
                      "Only members and invited residents can discover the club.",
                  },

                ] as const).map((option) => (

                  <label

                    key={option.value}

                    className={`flex cursor-pointer items-start gap-3 rounded-xl border p-4 ${
                      visibility === option.value
                        ? "border-teal-600 bg-teal-50"
                        : "border-stone-200"
                    }`}

                  >

                    <input

                      type="radio"

                      name="visibility"

                      checked={visibility === option.value}

                      onChange={() =>
                        setVisibility(option.value)
                      }

                      className="mt-1 accent-teal-700"

                    />

                    <div>

                      <p className="font-medium text-stone-900">

                        {option.title}

                      </p>

                      <p className="mt-1 text-sm text-stone-500">

                        {option.description}

                      </p>

                    </div>

                  </label>

                ))}

              </div>

              <p className="mt-3 text-xs text-stone-500">

                Discussions and events are members-only
                for all club privacy settings.

              </p>

            </div>

            <button

              type="submit"

              disabled={busy || !name.trim()}

              className="rounded-xl bg-teal-700 px-5 py-3 text-sm font-semibold text-white disabled:opacity-50"

            >

              {busy ? "Please wait..." : "Create Club"}

            </button>

          </form>

        )}


        {/* Directory filters */}

        <div className="mb-5 flex flex-wrap gap-2">

          {([

            { value: "discover", label: "Discover" },

            { value: "mine", label: "My Clubs" },

            {
              value: "invitations",
              label: `Invitations${
                invitationCount > 0
                  ? ` (${invitationCount})`
                  : ""
              }`,
            },

            { value: "archived", label: "Archived" },

          ] as const).map((tab) => (

            <button

              key={tab.value}

              onClick={() => setFilter(tab.value)}

              className={`rounded-full px-4 py-2 text-sm font-medium ${
                filter === tab.value

                  ? "bg-teal-700 text-white"

                  : "border border-stone-200 bg-white text-stone-600 hover:bg-stone-100"
              }`}

            >

              {tab.label}

            </button>

          ))}

        </div>


        {/* Search bar */}

        <input

          value={search}

          onChange={(e) => setSearch(e.target.value)}

          placeholder="Search clubs..."

          aria-label="Search clubs"

          className="mb-6 w-full rounded-xl border border-stone-200 bg-white px-4 py-3 text-stone-900 outline-none focus:border-teal-600"

        />


        {/* Loading and empty states */}

        {loading ? (

          <p className="py-12 text-center text-stone-500">

            Loading clubs...

          </p>

        ) : visibleClubs.length === 0 ? (

          <div className="rounded-2xl border border-dashed border-stone-300 bg-white px-6 py-12 text-center">

            <h2 className="font-semibold text-stone-800">

              No clubs to display

            </h2>

            <p className="mt-2 text-sm text-stone-500">

              {search

                ? "Try a different search."

                : filter === "discover"

                ? "Start something new in your community."

                : filter === "mine"

                ? "Clubs you join will appear here."

                : filter === "invitations"

                ? "You have no outstanding invitations."

                : "There are no archived clubs to display."}

            </p>

          </div>

        ) : (


          /* Club directory cards */

          <div className="grid gap-5 sm:grid-cols-2 lg:grid-cols-3">

            {visibleClubs.map((club) => (

              <article

                key={club.club_id}

                className="flex flex-col overflow-hidden rounded-2xl border border-stone-200 bg-white"

              >


                {/* Temporary club cover */}

                <div className="flex h-28 items-center justify-center bg-teal-100">

                  <span className="text-3xl font-bold text-teal-700">

                    {club.name.slice(0, 2).toUpperCase()}

                  </span>

                </div>


                {/* Club information */}

                <div className="flex flex-1 flex-col p-5">

                  <div className="mb-3 flex flex-wrap gap-2">

                    <span className="rounded-full bg-stone-100 px-2.5 py-1 text-xs font-medium capitalize text-stone-600">

                      {club.visibility}

                    </span>

                    {club.status === "archived" && (

                      <span className="rounded-full bg-stone-200 px-2.5 py-1 text-xs text-stone-600">

                        Archived

                      </span>

                    )}

                    {club.my_role && (

                      <span className="rounded-full bg-teal-50 px-2.5 py-1 text-xs font-medium capitalize text-teal-700">

                        {club.my_role.replace("_", "-")}

                      </span>

                    )}

                  </div>

                  <h2 className="break-words text-lg font-semibold text-stone-900">

                    {club.name}

                  </h2>

                  <p className="mt-2 line-clamp-3 break-words text-sm text-stone-500">

                    {club.description || "No description yet."}

                  </p>

                  <p className="mt-4 text-sm text-stone-600">

                    {club.member_count}{" "}

                    {club.member_count === 1

                      ? "member"

                      : "members"}

                  </p>

                  <p className="mt-1 text-xs text-stone-400">

                    Founded by {club.founder_name}

                  </p>


                  {/* Club actions */}

                  <div className="mt-auto space-y-2 pt-5">


                    {/* Open a club the resident belongs to */}

                    {club.my_membership_status === "active" && (

                      <Link

                        href={`/clubs/${club.club_id}`}

                        className="block w-full rounded-xl bg-teal-700 px-4 py-2.5 text-center text-sm font-medium text-white hover:bg-teal-800"

                      >

                        {club.status === "archived"

                          ? "View History"

                          : "Open Club"}

                      </Link>

                    )}


                    {/* Join a public or private club */}

                    {club.status === "active" &&

                      club.visibility !== "hidden" &&

                      !["active", "pending", "invited", "removed"]
                        .includes(club.my_membership_status ?? "") && (

                      <button

                        disabled={busy}

                        onClick={() => handleJoin(club)}

                        className="w-full rounded-xl bg-teal-700 px-4 py-2.5 text-sm font-medium text-white disabled:opacity-50"

                      >

                        {club.visibility === "private"

                          ? "Request to Join"

                          : "Join Club"}

                      </button>

                    )}


                    {/* Pending membership request */}

                    {club.my_membership_status === "pending" && (

                      <>

                        <p className="rounded-xl bg-amber-50 p-3 text-center text-sm text-amber-800">

                          Membership pending

                        </p>

                        <button

                          disabled={busy}

                          onClick={() => handleLeave(club)}

                          className="w-full py-2 text-sm text-stone-500"

                        >

                          Withdraw Request

                        </button>

                      </>

                    )}


                    {/* Accept or decline invitations */}

                    {club.my_membership_status === "invited" && (

                      <>

                        {club.status === "active" && (

                          <button

                            disabled={busy}

                            onClick={() => handleJoin(club)}

                            className="w-full rounded-xl bg-teal-700 px-4 py-2.5 text-sm font-medium text-white disabled:opacity-50"

                          >

                            Accept Invitation

                          </button>

                        )}

                        <button

                          disabled={busy}

                          onClick={() => handleLeave(club)}

                          className="w-full py-2 text-sm text-stone-500"

                        >

                          Decline Invitation

                        </button>

                      </>

                    )}


                    {/* Claim abandoned leadership */}

                    {club.can_claim && (

                      <button

                        disabled={busy}

                        onClick={() => handleClaim(club)}

                        className="w-full rounded-xl border border-teal-600 px-4 py-2.5 text-sm font-medium text-teal-700 disabled:opacity-50"

                      >

                        Claim Leadership

                      </button>

                    )}


                    {/* Restore an archived club */}

                    {club.can_restore && (

                      <button

                        disabled={busy}

                        onClick={() => handleRestore(club)}

                        className="w-full rounded-xl border border-teal-600 px-4 py-2.5 text-sm font-medium text-teal-700 disabled:opacity-50"

                      >

                        Restore Club

                      </button>

                    )}


                    {/* Leave an existing club */}

                    {club.my_membership_status === "active" && (

                      <button

                        disabled={busy}

                        onClick={() => handleLeave(club)}

                        className="w-full py-2 text-sm text-stone-500 hover:text-red-600"

                      >

                        Leave Club

                      </button>

                    )}

                  </div>

                </div>

              </article>

            ))}

          </div>

        )}

      </div>

    </main>

  );

}
