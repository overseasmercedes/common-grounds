
"use client";

// Allows us to store search terms, results, and errors.
import { useState } from "react";

// Connects our application to Supabase.
import { createClient } from "@/lib/supabase/client";

// Allows us to send the resident to another page.
import { useRouter } from "next/navigation";

// Allows us to create links between pages.
import Link from "next/link";

// Describes the community information we receive
// from our database.
type Community = {
  id: string;
  name: string;
  street_address: string;
  city: string;
  state: string;
  postal_code: string;
};

export default function FindCommunityPage() {

  // Allows us to navigate to another page.
  const router = useRouter();

  // --------------------------------------------------
  // STORE SEARCH INFORMATION
  // --------------------------------------------------

  // Store what the resident types into the search box.
  const [search, setSearch] = useState("");

  // Store the communities returned by Supabase.
  const [communities, setCommunities] = useState<Community[]>([]);

  // Track whether a search is currently running.
  const [loading, setLoading] = useState(false);

  // Track whether the resident has completed a search.
  const [searched, setSearched] = useState(false);

  // Store any error messages.
  const [error, setError] = useState("");

  // --------------------------------------------------
  // SEARCH FOR COMMUNITIES
  // --------------------------------------------------

  async function handleSearch(e: React.FormEvent) {

    // Prevent the form from refreshing the entire page.
    e.preventDefault();

    // Clear previous errors and search results.
    setError("");
    setCommunities([]);
    setSearched(false);

    // Remove extra spaces from the search term.
    const searchTerm = search.trim();

    // Require at least two characters before searching.
    if (searchTerm.length < 2) {
      setError("Please enter at least two characters.");
      return;
    }

    // Show that a search is running.
    setLoading(true);

    try {

      // Connect to our database.
      const supabase = createClient();

      // Treat special search characters as normal text.
      const safeTerm = searchTerm.replace(
        /[\\%_]/g,
        "\\$&"
      );

      // Search for communities by apartment name.
      // ilike ignores differences in capitalization.
      const nameSearch = supabase
        .from("communities")
        .select(
          "id, name, street_address, city, state, postal_code"
        )
        .eq("is_active", true)
        .ilike("name", `%${safeTerm}%`)
        .limit(20);

      // Also search for communities by street address.
      const addressSearch = supabase
        .from("communities")
        .select(
          "id, name, street_address, city, state, postal_code"
        )
        .eq("is_active", true)
        .ilike("street_address", `%${safeTerm}%`)
        .limit(20);

      // Run both searches at the same time.
      const [nameResult, addressResult] = await Promise.all([
        nameSearch,
        addressSearch,
      ]);

      // Stop if either search fails.
      if (nameResult.error || addressResult.error) {
        setError(
          "Unable to search for communities. Please try again."
        );
        return;
      }

      // Combine the name and address search results.
      const combined = [
        ...(nameResult.data || []),
        ...(addressResult.data || []),
      ];

      // Remove duplicate communities.
      // A community might match both searches.
      const unique = Array.from(
        new Map(
          combined.map((community) => [
            community.id,
            community,
          ])
        ).values()
      );

      // Sort the results alphabetically.
      unique.sort((a, b) =>
        a.name.localeCompare(b.name)
      );

      // Store the results so they appear on the page.
      setCommunities(unique);

      // Remember that a search has been completed.
      setSearched(true);

    } catch {

      // Display a message if something unexpected happens.
      setError("Something went wrong. Please try again.");

    } finally {

      // Stop showing the loading message.
      setLoading(false);

    }
  }

  // --------------------------------------------------
  // SELECT A COMMUNITY
  // --------------------------------------------------

  function handleSelectCommunity(community: Community) {

    // Send the resident to the apartment registration page.
    // Include the community's unique ID in the URL.
    // This tells the next page which community to load.
    router.push(
      `/join-community?community=${encodeURIComponent(community.id)}`
    );

  }

  // --------------------------------------------------
  // DISPLAY THE PAGE
  // --------------------------------------------------

  return (
    <main className="flex min-h-screen items-center justify-center bg-[#F5F7F5] px-6 py-10">

      <div className="w-full max-w-lg rounded-2xl border border-slate-200 bg-white p-8 shadow-sm">

        {/* Common Grounds branding */}
        <div className="mb-8 text-center">

          <h1 className="text-3xl font-bold text-teal-800">
            Common Grounds
          </h1>

          <p className="mt-2 text-sm text-slate-500">
            A little closer to home.
          </p>

        </div>

        {/* Page introduction */}
        <p className="mb-2 text-xs font-semibold uppercase tracking-wider text-teal-700">
          Getting started
        </p>

        <h2 className="text-2xl font-semibold text-slate-800">
          Find your community
        </h2>

        <p className="mb-6 mt-2 text-sm text-slate-500">
          Search for your apartment community by name
          or street address.
        </p>

        {/* Community search form */}
        <form
          onSubmit={handleSearch}
          className="flex gap-2"
        >

          {/* Search input */}
          <input
            type="search"
            aria-label="Search communities"
            value={search}
            maxLength={150}
            onChange={(e) => setSearch(e.target.value)}
            placeholder="Apartment name or address"
            className="min-w-0 flex-1 rounded-lg border border-slate-300 px-4 py-3 text-slate-800"
          />

          {/* Search button */}
          <button
            type="submit"
            disabled={loading}
            className="rounded-lg bg-teal-800 px-5 py-3 text-sm font-medium text-white hover:bg-teal-700 disabled:opacity-50"
          >
            {loading ? "Searching..." : "Search"}
          </button>

        </form>

        {/* Show errors when something goes wrong */}
        {error && (
          <p
            role="alert"
            className="mt-4 rounded-lg bg-red-50 p-3 text-sm text-red-600"
          >
            {error}
          </p>
        )}

        {/* Display the number of communities found */}
        {searched && (
          <p className="mb-3 mt-6 text-sm text-slate-500">
            {communities.length}{" "}
            {communities.length === 1
              ? "community"
              : "communities"}{" "}
            found
          </p>
        )}

        {/* Display the search results */}
        <div className="space-y-3">

          {/* Create one card for each matching community */}
          {communities.map((community) => (

            <div
              key={community.id}
              className="rounded-xl border border-slate-200 bg-white p-4"
            >

              {/* Community name */}
              <h3 className="font-semibold text-slate-800">
                {community.name}
              </h3>

              {/* Community street address */}
              <p className="mt-1 text-sm text-slate-500">
                {community.street_address}
              </p>

              {/* Community city, state, and ZIP code */}
              <p className="text-sm text-slate-500">
                {community.city}, {community.state}{" "}
                {community.postal_code}
              </p>

              {/* Send the resident to apartment registration */}
              <button
                type="button"
                onClick={() =>
                  handleSelectCommunity(community)
                }
                className="mt-4 w-full rounded-lg bg-teal-800 py-2.5 text-sm font-medium text-white hover:bg-teal-700"
              >
                Select community
              </button>

            </div>

          ))}

        </div>

        {/* Show a message when no communities match */}
        {searched && communities.length === 0 && (

          <div className="mt-4 rounded-lg bg-slate-50 p-5 text-center">

            <p className="font-medium text-slate-700">
              No communities found
            </p>

            <p className="mt-2 text-sm text-slate-500">
              Try another apartment name or street address.
            </p>

          </div>

        )}

        {/* Future community registration feature */}
        <div className="mt-8 border-t border-slate-200 pt-6 text-center">

          <p className="text-sm text-slate-500">
            Can't find your apartment community?
          </p>

          {/* This button will be connected later */}
          <button
            type="button"
            disabled
            className="mt-3 w-full rounded-lg border border-teal-800 py-3 text-sm font-medium text-teal-800 opacity-50"
          >
            Add a community — Coming soon
          </button>

        </div>

        {/* Allow the resident to return to their profile */}
        <Link
          href="/profile"
          className="mt-5 block text-center text-sm text-slate-500 hover:text-teal-800"
        >
          Back to profile
        </Link>

      </div>

    </main>
  );
}
