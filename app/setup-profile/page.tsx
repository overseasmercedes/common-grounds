
"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { createClient } from "@/lib/supabase/client";

export default function SetupProfilePage() {
  const router = useRouter();

  const [firstName, setFirstName] = useState("");
  const [lastName, setLastName] = useState("");
  const [displayName, setDisplayName] = useState("");
  const [bio, setBio] = useState("");
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState("");

  async function handleSave(e: React.FormEvent) {
    e.preventDefault();
    setError("");

    if (!firstName.trim() || !lastName.trim()) {
      setError("Please enter your first and last name.");
      return;
    }

    setLoading(true);

    try {
      const supabase = createClient();

      const {
        data: { user },
        error: authError,
      } = await supabase.auth.getUser();

      if (authError || !user) {
        router.replace("/login");
        return;
      }

      const { error: profileError } = await supabase
        .from("profiles")
        .insert({
          id: user.id,
          first_name: firstName.trim(),
          last_name: lastName.trim(),
          display_name:
            displayName.trim() ||
            `${firstName.trim()} ${lastName.trim().charAt(0)}.`,
          bio: bio.trim() || null,
        });

      if (profileError) {
        if (profileError.code === "23505") {
          setError("You already have a profile.");
        } else {
          setError(profileError.message);
        }
        return;
      }

      router.replace("/profile");
      router.refresh();

    } catch {
      setError("Unable to save your profile. Please try again.");
    } finally {
      setLoading(false);
    }
  }

  return (
    <main className="flex min-h-screen items-center justify-center bg-[#F5F7F5] px-6 py-10">
      <div className="w-full max-w-lg rounded-2xl border border-slate-200 bg-white p-8 shadow-sm">

        <div className="mb-8 text-center">
          <h1 className="text-3xl font-bold text-teal-800">
            Common Grounds
          </h1>
          <p className="mt-2 text-sm text-slate-500">
            A little closer to home.
          </p>
        </div>

        <p className="mb-2 text-xs font-semibold uppercase tracking-wider text-teal-700">
          Getting started
        </p>

        <h2 className="text-2xl font-semibold text-slate-800">
          Let's get to know you
        </h2>

        <p className="mb-6 mt-2 text-sm text-slate-500">
          Create your profile before connecting with your neighbors.
        </p>

        <form onSubmit={handleSave} className="space-y-5">

          <div className="grid grid-cols-2 gap-4">
            <div>
              <label htmlFor="firstName" className="mb-2 block text-sm font-medium text-slate-700">
                First name
              </label>
              <input
                id="firstName"
                required
                maxLength={80}
                autoComplete="given-name"
                value={firstName}
                onChange={(e) => setFirstName(e.target.value)}
                className="w-full rounded-lg border border-slate-300 px-4 py-3 text-slate-800"
              />
            </div>

            <div>
              <label htmlFor="lastName" className="mb-2 block text-sm font-medium text-slate-700">
                Last name
              </label>
              <input
                id="lastName"
                required
                maxLength={80}
                autoComplete="family-name"
                value={lastName}
                onChange={(e) => setLastName(e.target.value)}
                className="w-full rounded-lg border border-slate-300 px-4 py-3 text-slate-800"
              />
            </div>
          </div>

          <div>
            <label htmlFor="displayName" className="mb-2 block text-sm font-medium text-slate-700">
              Display name (optional)
            </label>
            <input
              id="displayName"
              maxLength={80}
              value={displayName}
              onChange={(e) => setDisplayName(e.target.value)}
              placeholder="How neighbors will see your name"
              className="w-full rounded-lg border border-slate-300 px-4 py-3 text-slate-800"
            />
            <p className="mt-2 text-xs text-slate-500">
              If left blank, we will use your first name and last initial.
            </p>
          </div>

          <div>
            <label htmlFor="bio" className="mb-2 block text-sm font-medium text-slate-700">
              About you (optional)
            </label>
            <textarea
              id="bio"
              rows={4}
              maxLength={300}
              value={bio}
              onChange={(e) => setBio(e.target.value)}
              placeholder="Tell your neighbors a little about yourself."
              className="w-full resize-none rounded-lg border border-slate-300 px-4 py-3 text-slate-800"
            />
            <p className="mt-1 text-right text-xs text-slate-400">
              {bio.length}/300
            </p>
          </div>

          {error && (
            <p role="alert" className="rounded-lg bg-red-50 p-3 text-sm text-red-600">
              {error}
            </p>
          )}

          <button
            type="submit"
            disabled={loading}
            className="w-full rounded-lg bg-teal-800 py-3 font-medium text-white hover:bg-teal-700 disabled:opacity-50"
          >
            {loading ? "Saving profile..." : "Continue"}
          </button>

        </form>
      </div>
    </main>
  );
}
