
"use client";

import { useEffect, useState } from "react";
import { useParams } from "next/navigation";
import Link from "next/link";


import ClubDiscussion from "../../../components/clubs/ClubDiscussion";
import ClubEvents from "../../../components/clubs/ClubEvents";
import ClubMembers from "../../../components/clubs/ClubMembers";


import {
  getMyPrimaryCommunity,
} from "../../../lib/community/membership";

import {
  getCommunityClubs,
  editClub,
  claimClubLeadership,
  restoreClub,
  type CommunityClub,
} from "../../../lib/clubs/clubs";


// ==========================================
// 1. DEFINE CLUB TABS
// ==========================================

type ClubTab =
  | "discussion"
  | "events"
  | "members";


// ==========================================
// 2. INDIVIDUAL CLUB PAGE
// ==========================================

export default function ClubPage() {

  // Read the club ID from the website address.

  const params = useParams<{ clubId: string }>();

  const clubId = params.clubId;


  // Store the club and community information.

  const [club, setClub] =
    useState<CommunityClub | null>(null);

  const [communityId, setCommunityId] = useState("");


  // Track the selected tab.

  const [tab, setTab] =
    useState<ClubTab>("discussion");


  // Track loading and actions.

  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");


  // Store the club editing form.

  const [editing, setEditing] = useState(false);
  const [name, setName] = useState("");
  const [description, setDescription] = useState("");


  // ==========================================
  // 3. LOAD THE CLUB
  // ==========================================

  useEffect(() => {

    let cancelled = false;

    async function initialize() {

      setLoading(true);
      setClub(null);
      setError("");
      setMessage("");
      setEditing(false);

      try {

        const community =
          await getMyPrimaryCommunity();

        if (cancelled) return;

        if (!community) {

          throw new Error(
            "Verified residency is required."
          );

        }

        setCommunityId(community.community_id);

        const clubs = await getCommunityClubs(
          community.community_id
        );

        if (cancelled) return;

        const selectedClub = clubs.find(

          (item) => item.club_id === clubId

        );

        // Only active club members may open
        // the individual club page.

        if (
          !selectedClub ||
          selectedClub.my_membership_status !== "active"
        ) {

          throw new Error(
            "This club is unavailable or requires membership."
          );

        }

        setClub(selectedClub);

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

  }, [clubId]);


  // ==========================================
  // 4. HANDLE ERRORS AND REFRESH CLUB DETAILS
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


  async function refreshClub() {

    try {

      const clubs =
        await getCommunityClubs(communityId);

      const selectedClub = clubs.find(

        (item) => item.club_id === clubId

      );

      if (
        !selectedClub ||
        selectedClub.my_membership_status !== "active"
      ) {

        throw new Error(
          "You no longer have access to this club."
        );

      }

      setClub(selectedClub);

    } catch (err) {

      // Remove club information if access
      // cannot be confirmed.

      setClub(null);

      throw err;

    }

  }


  async function runAction(
    action: () => Promise<unknown>,
    successMessage: string
  ) {

    setBusy(true);
    setError("");
    setMessage("");

    try {

      await action();

      await refreshClub();

      setMessage(successMessage);

    } catch (err) {

      setError(getErrorMessage(err));

    } finally {

      setBusy(false);

    }

  }


  // ==========================================
  // 5. DETERMINE CLUB PERMISSIONS
  // ==========================================

  const isArchived = club?.status === "archived";

  const isLeader =

    club?.my_role === "creator" ||

    club?.my_role === "co_creator";


  // ==========================================
  // 6. EDIT CLUB DETAILS
  // ==========================================

  function startEditing() {

    if (!club) return;

    setName(club.name);

    setDescription(club.description ?? "");

    setEditing(true);

  }


  async function handleEdit(
    event: React.FormEvent
  ) {

    event.preventDefault();

    if (!name.trim() || busy) return;

    await runAction(async () => {

      await editClub(
        clubId,
        name,
        description
      );

      setEditing(false);

    }, "Club details updated.");

  }


  // ==========================================
  // 7. CLAIM LEADERSHIP OR RESTORE A CLUB
  // ==========================================

  async function handleClaim() {

    const confirmed = window.confirm(
      "Claim leadership of this club?"
    );

    if (!confirmed) return;

    await runAction(

      () => claimClubLeadership(clubId),

      "You are now the club creator."

    );

  }


  async function handleRestore() {

    await runAction(

      () => restoreClub(clubId),

      "The club has been restored."

    );

  }


  // ==========================================
  // 8. LOADING AND UNAVAILABLE STATES
  // ==========================================

  if (loading) {

    return (

      <main className="min-h-screen bg-stone-50 p-8">

        <p className="text-center text-stone-500">

          Loading club...

        </p>

      </main>

    );

  }


  if (!club) {

    return (

      <main className="min-h-screen bg-stone-50 p-8">

        <div className="mx-auto max-w-3xl">

          <Link

            href="/clubs"

            className="text-sm font-medium text-teal-700"

          >

            ← Back to Clubs

          </Link>

          <div className="mt-6 rounded-2xl border border-stone-200 bg-white p-8">

            <h1 className="text-xl font-semibold text-stone-900">

              Club unavailable

            </h1>

            <p className="mt-2 text-stone-500">

              {error || "This club is not available."}

            </p>

          </div>

        </div>

      </main>

    );

  }


  // ==========================================
  // 9. DISPLAY THE INDIVIDUAL CLUB
  // ==========================================

  return (

    <main className="min-h-screen bg-stone-50 px-4 py-8 sm:px-8">

      <div className="mx-auto max-w-4xl">


        {/* Return to the club directory */}

        <Link

          href="/clubs"

          className="mb-5 inline-block text-sm font-medium text-teal-700"

        >

          ← Back to Clubs

        </Link>


        {/* Club header */}

        <section className="mb-6 overflow-hidden rounded-2xl border border-stone-200 bg-white">

          <div className="flex h-40 items-center justify-center bg-teal-100">

            <span className="text-5xl font-bold text-teal-700">

              {club.name.slice(0, 2).toUpperCase()}

            </span>

          </div>

          <div className="p-6">

            <div className="mb-3 flex flex-wrap gap-2">

              <span className="rounded-full bg-stone-100 px-3 py-1 text-xs font-medium capitalize text-stone-600">

                {club.visibility}

              </span>

              <span className="rounded-full bg-teal-50 px-3 py-1 text-xs font-medium capitalize text-teal-700">

                {club.my_role?.replace("_", "-")}

              </span>

              {isArchived && (

                <span className="rounded-full bg-stone-200 px-3 py-1 text-xs text-stone-600">

                  Archived

                </span>

              )}

            </div>

            <h1 className="break-words text-3xl font-bold text-stone-900">

              {club.name}

            </h1>

            <p className="mt-3 whitespace-pre-wrap break-words text-stone-600">

              {club.description || "No description yet."}

            </p>

            <p className="mt-4 text-sm text-stone-500">

              {club.member_count}{" "}

              {club.member_count === 1
                ? "member"
                : "members"}

              {" · Founded by "}

              {club.founder_name}

            </p>


            {/* Leadership actions */}

            <div className="mt-5 flex flex-wrap gap-2">

              {isLeader && !isArchived && (

                <button

                  disabled={busy}

                  onClick={startEditing}

                  className="rounded-xl border border-stone-300 px-4 py-2 text-sm font-medium text-stone-700"

                >

                  Edit Club

                </button>

              )}

              {club.can_claim && (

                <button

                  disabled={busy}

                  onClick={handleClaim}

                  className="rounded-xl border border-teal-600 px-4 py-2 text-sm font-medium text-teal-700"

                >

                  Claim Leadership

                </button>

              )}

              {club.can_restore && (

                <button

                  disabled={busy}

                  onClick={handleRestore}

                  className="rounded-xl bg-teal-700 px-4 py-2 text-sm font-medium text-white"

                >

                  Restore Club

                </button>

              )}

            </div>

          </div>

        </section>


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


        {/* Archived club notice */}

        {isArchived && (

          <div className="mb-6 rounded-xl border border-stone-200 bg-stone-100 p-4 text-sm text-stone-600">

            This club is archived. Members can view
            its history, but new activity is disabled
            until the club is restored.

          </div>

        )}


        {/* Edit club form */}

        {editing && isLeader && !isArchived && (

          <form

            onSubmit={handleEdit}

            className="mb-6 space-y-4 rounded-2xl border border-stone-200 bg-white p-6"

          >

            <h2 className="text-lg font-semibold text-stone-900">

              Edit club details

            </h2>

            <label className="block text-sm font-medium text-stone-700">

              Club name

              <input

                value={name}

                onChange={(e) => setName(e.target.value)}

                maxLength={100}

                required

                className="mt-2 w-full rounded-xl border border-stone-300 p-3 text-stone-900"

              />

            </label>

            <label className="block text-sm font-medium text-stone-700">

              Description

              <textarea

                value={description}

                onChange={(e) =>
                  setDescription(e.target.value)
                }

                maxLength={2000}

                rows={4}

                className="mt-2 w-full rounded-xl border border-stone-300 p-3 text-stone-900"

              />

            </label>

            <div className="flex gap-3">

              <button

                type="submit"

                disabled={busy || !name.trim()}

                className="rounded-xl bg-teal-700 px-4 py-2 text-sm font-medium text-white disabled:opacity-50"

              >

                Save Changes

              </button>

              <button

                type="button"

                disabled={busy}

                onClick={() => setEditing(false)}

                className="rounded-xl border border-stone-300 px-4 py-2 text-sm text-stone-600"

              >

                Cancel

              </button>

            </div>

          </form>

        )}


        {/* Club navigation tabs */}

        <div className="mb-6 flex gap-2 border-b border-stone-200">

          {([

            { value: "discussion", label: "Discussion" },

            { value: "events", label: "Events" },

            { value: "members", label: "Members" },

          ] as const).map((item) => (

            <button

              key={item.value}

              onClick={() => setTab(item.value)}

              className={`border-b-2 px-4 py-3 text-sm font-medium ${
                tab === item.value

                  ? "border-teal-700 text-teal-700"

                  : "border-transparent text-stone-500"
              }`}

            >

              {item.label}

            </button>

          ))}

        </div>


        {/* Discussion tab */}

        {tab === "discussion" && (
          <ClubDiscussion
            key={clubId}
            clubId={clubId}
            isArchived={isArchived}
          />
        )}

        {/* Events tab */}

        {tab === "events" && (
          <ClubEvents
            key={clubId}
            clubId={clubId}
            isArchived={isArchived}
          />
        )}

        {/* Members tab */}

        {tab === "members" && (
          <ClubMembers
            key={clubId}
            clubId={clubId}
            isArchived={isArchived}
            myRole={club.my_role}
            onMembershipChanged={refreshClub}
          />
        )}

      </div>

    </main>

  );

}
