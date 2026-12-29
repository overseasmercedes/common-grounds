
"use client";

// Tools for storing information and loading data.
import { useState, useEffect } from "react";

// Allows us to navigate between pages.
import { useRouter } from "next/navigation";

// Connects our application to Supabase.
import { createClient } from "@/lib/supabase/client";

// Imports our new residency status component.
import ResidencyStatus from "@/components/ResidencyStatus";

// Describes the profile information stored in Supabase.
type Profile = {
  first_name: string;
  last_name: string;
  display_name: string | null;
  avatar_url: string | null;
  bio: string | null;
};

export default function ProfilePage() {

  // Allows us to navigate to another page.
  const router = useRouter();

  // --------------------------------------------------
  // STORE PROFILE INFORMATION
  // --------------------------------------------------

  // Store the resident's profile.
  const [profile, setProfile] = useState<Profile | null>(null);

  // Track whether the profile is still loading.
  const [loading, setLoading] = useState(true);

  // Track whether the resident is signing out.
  const [signingOut, setSigningOut] = useState(false);

  // Store any error messages.
  const [error, setError] = useState("");

  // --------------------------------------------------
  // LOAD THE RESIDENT'S PROFILE
  // --------------------------------------------------

  useEffect(() => {

    async function loadProfile() {

      try {

        // Connect to Supabase.
        const supabase = createClient();

        // Identify the currently signed-in resident.
        const {
          data: { user },
          error: authError,
        } = await supabase.auth.getUser();

        // Return to login if the resident is not signed in.
        if (authError || !user) {
          router.replace("/login");
          return;
        }

        // Retrieve the resident's profile information.
        const { data, error: profileError } = await supabase
          .from("profiles")
          .select(
            "first_name, last_name, display_name, avatar_url, bio"
          )
          .eq("id", user.id)
          .maybeSingle();

        // Display an error if the profile cannot be loaded.
        if (profileError) {
          setError("Unable to load your profile.");
          return;
        }

        // Send new residents to profile setup.
        if (!data) {
          router.replace("/setup-profile");
          return;
        }

        // Store the profile information.
        setProfile(data);

      } catch {

        setError("Something went wrong loading your profile.");

      } finally {

        // Stop showing the loading message.
        setLoading(false);

      }
    }

    loadProfile();

  }, [router]);

  // --------------------------------------------------
  // SIGN OUT
  // --------------------------------------------------

  async function handleSignOut() {

    setSigningOut(true);
    setError("");

    try {

      const supabase = createClient();

      // End the resident's current login session.
      const { error: signOutError } =
        await supabase.auth.signOut({
          scope: "local",
        });

      // Display an error if signing out fails.
      if (signOutError) {
        setError("Unable to sign out. Please try again.");
        return;
      }

      // Return to the login page.
      router.replace("/login");
      router.refresh();

    } catch {

      setError("Something went wrong signing out.");

    } finally {

      setSigningOut(false);

    }
  }

  // --------------------------------------------------
  // LOADING SCREEN
  // --------------------------------------------------

  if (loading) {
    return (
      <main className="flex min-h-screen items-center justify-center bg-[#F5F7F5]">

        <p className="text-sm text-slate-500">
          Loading your profile...
        </p>

      </main>
    );
  }

  // --------------------------------------------------
  // HANDLE MISSING PROFILE INFORMATION
  // --------------------------------------------------

  if (!profile) {
    return (
      <main className="min-h-screen bg-[#F5F7F5] p-6">

        <p role="alert" className="text-sm text-red-600">
          {error || "Unable to load your profile."}
        </p>

        <button
          onClick={handleSignOut}
          disabled={signingOut}
          className="mt-4 rounded-lg border border-slate-300 px-4 py-2 text-sm"
        >
          {signingOut ? "Signing out..." : "Sign out"}
        </button>

      </main>
    );
  }

  // --------------------------------------------------
  // PREPARE DISPLAY INFORMATION
  // --------------------------------------------------

  // Use the chosen display name.
  // Otherwise, use the first name and last initial.
  const displayName =
    profile.display_name?.trim() ||
    `${profile.first_name} ${profile.last_name.charAt(0)}.`;

  // Create initials for the profile picture placeholder.
  const initials =
    `${profile.first_name.charAt(0)}${profile.last_name.charAt(0)}`
      .toUpperCase();

  // Settings that we will build in future steps.
  const settings = [
    "Edit profile",
    "Residency verification",
    "Notifications",
    "Privacy and safety",
    "Account settings",
  ];

  // --------------------------------------------------
  // DISPLAY THE PROFILE PAGE
  // --------------------------------------------------

  return (
    <main className="min-h-screen bg-[#F5F7F5] px-6 py-8">

      <div className="mx-auto max-w-2xl space-y-6">

        {/* Page heading */}
        <div>

          <h1 className="text-3xl font-bold text-slate-800">
            My Profile
          </h1>

          <p className="mt-1 text-sm text-slate-500">
            Manage your Common Grounds account.
          </p>

        </div>

        {/* ----------------------------------------- */}
        {/* PERSONAL PROFILE                          */}
        {/* ----------------------------------------- */}

        <section className="rounded-2xl border border-slate-200 bg-white p-6 shadow-sm">

          <div className="flex items-center gap-4">

            {/* Profile picture placeholder */}
            <div className="flex h-20 w-20 shrink-0 items-center justify-center rounded-full bg-teal-100 text-2xl font-semibold text-teal-800">
              {initials}
            </div>

            {/* Resident's name and bio */}
            <div className="min-w-0">

              <h2 className="break-words text-xl font-semibold text-slate-800">
                {displayName}
              </h2>

              <p className="mt-2 break-words text-sm text-slate-500">
                {profile.bio || "No bio added yet."}
              </p>

            </div>

          </div>

        </section>

        {/* ----------------------------------------- */}
        {/* COMMUNITY AND RESIDENCY                   */}
        {/* ----------------------------------------- */}

        <section className="rounded-2xl border border-slate-200 bg-white p-6 shadow-sm">

          <h2 className="mb-4 text-lg font-semibold text-slate-800">
            My Community
          </h2>

          {/* Load the resident's actual residency request. */}
          {/* This component retrieves its own information. */}
          <ResidencyStatus />

        </section>

        {/* ----------------------------------------- */}
        {/* ACCOUNT SETTINGS                          */}
        {/* ----------------------------------------- */}

        <section className="rounded-2xl border border-slate-200 bg-white p-6 shadow-sm">

          <h2 className="mb-4 text-lg font-semibold text-slate-800">
            Settings
          </h2>

          <div className="divide-y divide-slate-100">

            {/* Create a row for each future setting. */}
            {settings.map((setting) => (

              <button
                key={setting}
                type="button"
                disabled
                className="flex w-full items-center justify-between py-4 text-left"
              >

                <span className="text-sm font-medium text-slate-700">
                  {setting}
                </span>

                <span className="text-xs text-slate-400">
                  Coming soon
                </span>

              </button>

            ))}

          </div>

        </section>

        {/* ----------------------------------------- */}
        {/* ERROR MESSAGES                            */}
        {/* ----------------------------------------- */}

        {error && (
          <p
            role="alert"
            className="rounded-lg bg-red-50 p-4 text-sm text-red-600"
          >
            {error}
          </p>
        )}

        {/* ----------------------------------------- */}
        {/* SIGN OUT BUTTON                           */}
        {/* ----------------------------------------- */}

        <button
          type="button"
          onClick={handleSignOut}
          disabled={signingOut}
          className="w-full rounded-xl border border-red-200 bg-white py-3 text-sm font-medium text-red-600 hover:bg-red-50 disabled:opacity-50"
        >
          {signingOut ? "Signing out..." : "Sign out"}
        </button>

        {/* Common Grounds branding */}
        <p className="pb-4 text-center text-xs text-slate-400">
          Common Grounds · A little closer to home.
        </p>

      </div>

    </main>
  );
}
